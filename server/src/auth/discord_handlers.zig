//! Discord sign-in, linking and unlinking.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const account_store = @import("account_store.zig");
const account = @import("account.zig");
const account_handlers = @import("account_handlers.zig");
const Auth = @import("Auth.zig");
const discord = @import("discord.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.discord);

const state_cookie = "sc_oauth_state";
const state_lifetime_s = 10 * 60;
const callback_path = "/api/auth/discord/callback";
/// Soft limit: the highest `name-N` tried for a new Discord account.
const name_suffix_max = 100;

const Intent = enum { login, link };

pub fn unlinkDiscord(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    if (!try account_store.unlinkDiscord(&app.store, user_id)) {
        return ex.fail(.conflict, "Set a password before unlinking Discord.", null);
    }
    try ex.ok(try account_handlers.readMe(app, ex, user_id));
}

pub fn discordStart(app: *App, ex: *Exchange) anyerror!void {
    const config = app.config.discord orelse return redirectUnavailable(app, ex);
    const intent = std.meta.stringToEnum(Intent, ex.query("intent") orelse "") orelse
        return ex.fail(.invalid_input, "Unknown intent.", "intent");
    if (intent == .link) {
        // A browser navigation: the refusal is a redirect.
        if ((try app.requireSession(ex)).guest) return redirectFailure(ex, true, .forbidden);
    }
    const state = try Auth.newToken(app.io);
    const cookie = try std.fmt.allocPrint(ex.arena, "{t}.{s}", .{ intent, &state });
    try ex.setCookie(state_cookie, cookie, state_lifetime_s);
    const redirect_uri = try redirectUri(app, ex.arena);
    ex.redirect(try discord.authorizeUrl(ex.arena, config.client_id, redirect_uri, &state));
}

/// A browser navigation, so every outcome is a redirect.
pub fn discordCallback(app: *App, ex: *Exchange) anyerror!void {
    const config = app.config.discord orelse return redirectUnavailable(app, ex);
    const cookie = ex.cookie(state_cookie);
    // One try per state.
    try ex.clearCookie(state_cookie);
    const session = try app.optionalUser(ex);
    const session_user = if (session) |found| found.user_id else null;
    const signed_in = session_user != null;
    const intent = checkState(cookie, ex.query("state")) orelse
        return redirectFailure(ex, signed_in, .forbidden);
    // Absent when the player pressed Cancel on Discord.
    const code = ex.query("code") orelse return redirectFailure(ex, signed_in, .forbidden);
    if (!allowExchange(app, ex.clientAddress(), ex.now_s)) {
        return redirectFailure(ex, signed_in, .rate_limited);
    }
    const redirect_uri = try redirectUri(app, ex.arena);
    const identity = discord.identify(
        &app.discord_gate,
        ex.arena,
        app.io,
        config,
        redirect_uri,
        code,
    ) catch |err| {
        log.warn("Discord exchange failed: {t}", .{err});
        return redirectFailure(ex, signed_in, .unavailable);
    };
    switch (try resolveIdentity(app, ex.arena, intent, identity, session_user, ex.now_s)) {
        .failure => |failure| try redirectFailure(ex, signed_in, failure),
        .linked => ex.redirect("/settings/account?discord=linked"),
        .signed_in => |user_id| {
            try account_handlers.startSession(app, ex, user_id, null);
            ex.redirect("/");
        },
    }
}

/// Both Discord routes are browser navigations: a JSON failure would be all the player sees.
fn redirectUnavailable(app: *App, ex: *Exchange) !void {
    try redirectFailure(ex, try app.optionalUser(ex) != null, .unavailable);
}

/// The CSRF check: the state Discord sent back is the one this browser was given.
fn checkState(cookie: ?[]const u8, returned: ?[]const u8) ?Intent {
    var parts = std.mem.splitScalar(u8, cookie orelse return null, '.');
    const intent = std.meta.stringToEnum(Intent, parts.first()) orelse return null;
    const expected = parts.rest();
    const got = returned orelse return null;
    const len = @typeInfo(Auth.Token).array.len;
    if (expected.len != len or got.len != len) return null;
    if (!std.crypto.timing_safe.eql(Auth.Token, expected[0..len].*, got[0..len].*)) return null;
    return intent;
}

const Outcome = union(enum) { signed_in: api.UserId, linked, failure: api.FailureCode };

/// What a proven Discord identity does.
fn resolveIdentity(
    app: *App,
    arena: Allocator,
    intent: Intent,
    identity: discord.Identity,
    session_user: ?api.UserId,
    now_s: u32,
) !Outcome {
    switch (intent) {
        .link => {
            const user_id = session_user orelse return .{ .failure = .unauthorized };
            const row = try account_store.findById(&app.store, arena, user_id) orelse
                return .{ .failure = .unauthorized };
            if (row.isGuest()) return .{ .failure = .forbidden };
            const linked = account_store.linkDiscord(&app.store, user_id, identity.id) catch |err|
                switch (err) {
                    error.Constraint => return .{ .failure = .conflict },
                    else => return err,
                };
            return if (linked) .linked else .{ .failure = .unauthorized };
        },
        .login => {
            if (try account_store.findIdByDiscord(&app.store, identity.id)) |id| {
                return .{ .signed_in = id };
            }
            const id = try createFromDiscord(app, arena, identity, now_s) orelse
                return .{ .failure = .conflict };
            return .{ .signed_in = id };
        },
    }
}

/// Null when every `name`, `name-2`, ... up to the limit is taken.
fn createFromDiscord(
    app: *App,
    arena: Allocator,
    identity: discord.Identity,
    now_s: u32,
) !?api.UserId {
    const base = try usernameFrom(arena, identity.username);
    for (1..name_suffix_max + 1) |number| {
        const name = try numbered(arena, base, @intCast(number));
        const new: account_store.NewUser = .{ .username = name, .discord_id = identity.id };
        return account_store.insert(&app.store, new, now_s) catch |err| switch (err) {
            // The name is taken, or a parallel callback just made this account.
            error.Constraint => {
                if (try account_store.findIdByDiscord(&app.store, identity.id)) |id| return id;
                continue;
            },
            else => return err,
        };
    }
    log.warn("no free username after {d} tries", .{name_suffix_max});
    return null;
}

/// A Discord name made to pass `account.checkUsername`.
fn usernameFrom(arena: Allocator, name: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (name) |char| {
        if (out.items.len == account.username_len_max) break;
        const allowed = std.ascii.isAlphanumeric(char) or char == '-' or char == ' ';
        const kept: u8 = if (allowed) char else '_';
        const last: u8 = if (out.items.len == 0) ' ' else out.items[out.items.len - 1];
        if (kept == ' ' and last == ' ') continue;
        try out.append(arena, kept);
    }
    const trimmed = std.mem.trimEnd(u8, out.items, " ");
    if (account.checkUsername(trimmed) != null) return "Player";
    // A suffixed name must pass too: "Guest-2" is a guest's.
    if (account.checkUsername(try numbered(arena, trimmed, 2)) != null) return "Player";
    return trimmed;
}

fn numbered(arena: Allocator, base: []const u8, number: u32) ![]const u8 {
    if (number == 1) return base;
    const suffix = try std.fmt.allocPrint(arena, "-{d}", .{number});
    const room = @min(base.len, account.username_len_max - suffix.len);
    return std.mem.concat(arena, u8, &.{ std.mem.trimEnd(u8, base[0..room], " "), suffix });
}

fn redirectUri(app: *App, arena: Allocator) ![]const u8 {
    return std.mem.concat(arena, u8, &.{ app.config.public_url, callback_path });
}

fn redirectFailure(ex: *Exchange, signed_in: bool, code: api.FailureCode) !void {
    ex.redirect(try failurePath(ex.arena, signed_in, code));
}

/// The web app bounces a signed-in player off `/sign-in`, so they hear of it in settings.
fn failurePath(arena: Allocator, signed_in: bool, code: api.FailureCode) ![]const u8 {
    const page = if (signed_in) "/settings/account" else "/sign-in";
    return std.fmt.allocPrint(arena, "{s}?failure={t}", .{ page, code });
}

/// Each callback past the state check calls Discord, so one address gets only so many.
fn allowExchange(app: *App, address: []const u8, now_s: u32) bool {
    return app.rate_limit.allow(.address, address, now_s);
}

test "only this browser's state passes" {
    const state = try Auth.newToken(std.testing.io);
    const other = try Auth.newToken(std.testing.io);
    var buffer: [64]u8 = undefined;
    const cookie = try std.fmt.bufPrint(&buffer, "link.{s}", .{&state});
    try std.testing.expectEqual(Intent.link, checkState(cookie, &state).?);
    try std.testing.expectEqual(null, checkState(cookie, &other));
    try std.testing.expectEqual(null, checkState(cookie, null));
    try std.testing.expectEqual(null, checkState(null, &state));
    try std.testing.expectEqual(null, checkState("login.", ""));
}

test "a Discord identity signs in its account, creating it once" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const app_state = try App.createForTest();
    defer app_state.destroyForTest();
    const app = app_state;
    const a = arena.allocator();
    const taken = try account_store.insert(&app.store, .{ .username = "mi_ra" }, 0);
    const identity: discord.Identity = .{ .id = "7", .username = "mi.ra" };
    const id = (try resolveIdentity(app, a, .login, identity, null, 0)).signed_in;
    try std.testing.expect(id != taken);
    const row = (try account_store.findById(&app.store, a, id)).?;
    try std.testing.expectEqualStrings("mi_ra-2", row.username);
    const again = try resolveIdentity(app, a, .login, identity, null, 1);
    try std.testing.expectEqual(id, again.signed_in);
    const refused = try resolveIdentity(app, a, .link, identity, taken, 1);
    try std.testing.expectEqual(api.FailureCode.conflict, refused.failure);
    const anonymous = try resolveIdentity(app, a, .link, identity, null, 1);
    try std.testing.expectEqual(api.FailureCode.unauthorized, anonymous.failure);
    const fresh: discord.Identity = .{ .id = "8", .username = "x" };
    const linked = try resolveIdentity(app, a, .link, fresh, taken, 1);
    try std.testing.expect(linked == .linked);
}

test "Discord names become valid usernames, up to the last suffix" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const app_state = try App.createForTest();
    defer app_state.destroyForTest();
    const a = arena.allocator();
    for ([_][]const u8{ "", "ab", "  é  ", "a   b c", "abcdefghijklmnopqrstuvw xyz" }) |name| {
        const username = try usernameFrom(a, name);
        try std.testing.expectEqual(null, account.checkUsername(username));
        const last = try numbered(a, username, name_suffix_max);
        try std.testing.expectEqual(null, account.checkUsername(last));
    }
    for (0..name_suffix_max) |index| {
        const identity: discord.Identity = .{
            .id = try std.fmt.allocPrint(a, "{d}", .{index}),
            .username = "Mira",
        };
        try std.testing.expect(try createFromDiscord(app_state, a, identity, 0) != null);
    }
    // Quiet: the limit's warning is expected here.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    const extra: discord.Identity = .{ .id = "last", .username = "Mira" };
    try std.testing.expectEqual(null, try createFromDiscord(app_state, a, extra, 0));
}

test "a signed-in player's failure lands in settings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const inside = try failurePath(a, true, .conflict);
    try std.testing.expectEqualStrings("/settings/account?failure=conflict", inside);
    const outside = try failurePath(a, false, .forbidden);
    try std.testing.expectEqualStrings("/sign-in?failure=forbidden", outside);
}

test "an address runs out of Discord exchanges" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const app_state = try App.createForTest();
    defer app_state.destroyForTest();
    var allowed: u32 = 0;
    for (0..100) |_| allowed += @intFromBool(allowExchange(app_state, "1.2.3.4", 0));
    try std.testing.expectEqual(@as(u32, 10), allowed);
}

test "a Discord name never becomes a guest's, and a guest cannot link" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const app = try App.createForTest();
    defer app.destroyForTest();
    const a = arena.allocator();
    for ([_][]const u8{ "Guest", "guest 5" }) |name| {
        try std.testing.expectEqualStrings("Player", try usernameFrom(a, name));
    }
    const new: account_store.NewUser = .{ .username = "Guest 100001", .guest = true };
    const id = try account_store.insert(&app.store, new, 0);
    const identity: discord.Identity = .{ .id = "7", .username = "mira" };
    const refused = try resolveIdentity(app, a, .link, identity, id, 1);
    try std.testing.expectEqual(api.FailureCode.forbidden, refused.failure);
    try std.testing.expectEqual(null, try account_store.findIdByDiscord(&app.store, "7"));
}
