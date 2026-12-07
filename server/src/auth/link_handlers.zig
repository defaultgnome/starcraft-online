//! Discord sign-in and linking, and the emailed links: verify an address, reset a password.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const account = @import("account.zig");
const account_handlers = @import("account_handlers.zig");
const Auth = @import("Auth.zig");
const discord = @import("discord.zig");
const email_out = @import("email.zig");
const hub = @import("../notify/hub.zig");
const password = @import("password.zig");
const email_tokens = @import("../store/email_tokens.zig");
const users = @import("../store/users.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.link);

const state_cookie = "sc_oauth_state";
const state_lifetime_s = 10 * 60;
const callback_path = "/api/auth/discord/callback";
const bad_link = "This link is invalid or has expired.";
const too_many = "Too many attempts. Try again in a few minutes.";
/// Soft limit: the highest `name-N` tried for a new Discord account.
const name_suffix_max = 100;
/// `account.checkUsername`'s longest.
const username_len_max = 24;

const Intent = enum { login, link };

pub fn unlinkDiscord(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    if (!try users.unlinkDiscord(&app.store, user_id)) {
        return ex.fail(.conflict, "Set a password before unlinking Discord.", null);
    }
    try ex.ok(try account_handlers.readMe(app, ex, user_id));
}

pub fn verifyEmail(app: *App, ex: *Exchange) anyerror!void {
    const request = try ex.body(api.EmailToken);
    const user_id = try redeemVerification(app, ex.arena, request.token, ex.now_s) orelse
        return ex.fail(.invalid_input, bad_link, "token");
    try ex.ok(try account_handlers.readMe(app, ex, user_id));
}

/// Answers 204 whether or not the address has an account.
pub fn requestReset(app: *App, ex: *Exchange) anyerror!void {
    const request = try ex.body(api.ResetRequest);
    if (account.checkEmail(request.email)) |problem| {
        return ex.fail(.invalid_input, problem.message, problem.field);
    }
    const by_address = app.rate_limit.allow(.address, ex.clientAddress(), ex.now_s);
    // `.password` keys are otherwise user ids, which hold no `@`. Not `.login`: asking for
    // resets must not lock the owner out of signing in.
    if (!by_address or !app.rate_limit.allow(.password, request.email, ex.now_s)) {
        return ex.fail(.rate_limited, too_many, null);
    }
    if (try users.findByLogin(&app.store, ex.arena, request.email)) |row| {
        if (row.email) |email| {
            const link = try issueLink(app, ex.arena, .reset, row.id, email, ex.now_s);
            email_out.sendEmail(email, "Reset your password", link);
        }
    }
    ex.noContent();
}

pub fn confirmReset(app: *App, ex: *Exchange) anyerror!void {
    const request = try ex.body(api.ResetConfirm);
    // Before the token is spent: a short password must not use up the link.
    if (account.checkPassword(request.password, "password")) |problem| {
        return ex.fail(.invalid_input, problem.message, problem.field);
    }
    const reset = try resetPassword(app, ex.arena, request, ex.now_s) orelse
        return ex.fail(.invalid_input, bad_link, "token");
    hub.signedOut(app, ex.arena, reset.user_id);
    try account_handlers.startSession(app, ex, reset.user_id, reset.password_hash);
    try ex.ok(try account_handlers.readMe(app, ex, reset.user_id));
}

pub fn discordStart(app: *App, ex: *Exchange) anyerror!void {
    const config = app.config.discord orelse return redirectUnavailable(app, ex);
    const intent = std.meta.stringToEnum(Intent, ex.query("intent") orelse "") orelse
        return ex.fail(.invalid_input, "Unknown intent.", "intent");
    if (intent == .link) _ = try app.requireUser(ex);
    const state = try newToken(app.io);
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
    const session_user = try sessionUser(app, ex);
    const signed_in = session_user != null;
    const intent = checkState(cookie, ex.query("state")) orelse
        return redirectFailure(ex, signed_in, .forbidden);
    // Absent when the player pressed Cancel on Discord.
    const code = ex.query("code") orelse return redirectFailure(ex, signed_in, .forbidden);
    if (!allowExchange(app, ex.clientAddress(), ex.now_s)) {
        return redirectFailure(ex, signed_in, .rate_limited);
    }
    const redirect_uri = try redirectUri(app, ex.arena);
    const identity = discord.identify(ex.arena, app.io, config, redirect_uri, code) catch |err| {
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

/// Emails a verification link to a new address.
pub fn sendVerification(
    app: *App,
    ex: *Exchange,
    user_id: api.UserId,
    email: []const u8,
) !void {
    const link = try issueLink(app, ex.arena, .verify, user_id, email, ex.now_s);
    email_out.sendEmail(email, "Verify your email", link);
}

/// Both Discord routes are browser navigations: a JSON failure would be all the player sees.
fn redirectUnavailable(app: *App, ex: *Exchange) !void {
    try redirectFailure(ex, try sessionUser(app, ex) != null, .unavailable);
}

/// A new single-use token, stored hashed, as the link to email.
fn issueLink(
    app: *App,
    arena: Allocator,
    kind: email_tokens.Kind,
    user_id: api.UserId,
    email: []const u8,
    now_s: u32,
) ![]const u8 {
    const token = try newToken(app.io);
    const hash = Auth.tokenHash(&token).?;
    const new: email_tokens.NewToken = .{ .user_id = user_id, .kind = kind, .email = email };
    try email_tokens.create(&app.store, &hash, new, now_s);
    const origin = app.config.public_url;
    return std.fmt.allocPrint(arena, "{s}/{t}?token={s}", .{ origin, kind, &token });
}

/// 32 random bytes in the shape of a session token, so `Auth.tokenHash` reads it.
fn newToken(io: std.Io) !Auth.Token {
    var secret: [32]u8 = undefined;
    try io.randomSecure(&secret);
    var token: Auth.Token = undefined;
    _ = std.base64.url_safe_no_pad.Encoder.encode(&token, &secret);
    return token;
}

fn redeemVerification(app: *App, arena: Allocator, token: []const u8, now_s: u32) !?api.UserId {
    const hash = Auth.tokenHash(token) orelse return null;
    const used = try email_tokens.consume(&app.store, arena, &hash, .verify, now_s) orelse
        return null;
    if (!try users.markEmailVerified(&app.store, used.user_id, used.email, now_s)) return null;
    return used.user_id;
}

const Reset = struct { user_id: api.UserId, password_hash: []const u8 };

/// Sets the new password and signs the account out everywhere. Null: the link is no good.
fn resetPassword(app: *App, arena: Allocator, request: api.ResetConfirm, now_s: u32) !?Reset {
    const token_hash = Auth.tokenHash(request.token) orelse return null;
    const used = try email_tokens.consume(&app.store, arena, &token_hash, .reset, now_s) orelse
        return null;
    const hash = try password.hash(arena, app.io, request.password);
    const changed = try users.resetPassword(&app.store, used.user_id, used.email, hash, now_s);
    if (!changed) return null;
    return .{ .user_id = used.user_id, .password_hash = hash };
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
            const linked = users.linkDiscord(&app.store, user_id, identity.id) catch |err|
                switch (err) {
                    error.Constraint => return .{ .failure = .conflict },
                    else => return err,
                };
            return if (linked) .linked else .{ .failure = .unauthorized };
        },
        .login => {
            if (try users.findIdByDiscord(&app.store, identity.id)) |id| {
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
        const new: users.NewUser = .{ .username = name, .discord_id = identity.id };
        return users.insert(&app.store, new, now_s) catch |err| switch (err) {
            // The name is taken, or a parallel callback just made this account.
            error.Constraint => {
                if (try users.findIdByDiscord(&app.store, identity.id)) |id| return id;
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
        if (out.items.len == username_len_max) break;
        const allowed = std.ascii.isAlphanumeric(char) or char == '-' or char == ' ';
        const kept: u8 = if (allowed) char else '_';
        const last: u8 = if (out.items.len == 0) ' ' else out.items[out.items.len - 1];
        if (kept == ' ' and last == ' ') continue;
        try out.append(arena, kept);
    }
    const trimmed = std.mem.trimEnd(u8, out.items, " ");
    return if (account.checkUsername(trimmed) == null) trimmed else "Player";
}

fn numbered(arena: Allocator, base: []const u8, number: u32) ![]const u8 {
    if (number == 1) return base;
    const suffix = try std.fmt.allocPrint(arena, "-{d}", .{number});
    const room = @min(base.len, username_len_max - suffix.len);
    return std.mem.concat(arena, u8, &.{ std.mem.trimEnd(u8, base[0..room], " "), suffix });
}

fn sessionUser(app: *App, ex: *Exchange) !?api.UserId {
    const token = ex.cookie(App.session_cookie) orelse return null;
    const session = try app.auth.verify(token, ex.now_s) orelse return null;
    return session.user_id;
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

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    app: App,

    fn init(fixture: *Fixture) !void {
        fixture.arena = .init(std.testing.allocator);
        try fixture.app.init(std.testing.io, std.testing.allocator, .{
            .port = 0,
            .database_path = ":memory:",
            .static_dir = "web/dist",
            .public_url = "http://localhost",
            .cookie_secure = false,
            .discord = null,
        });
    }

    fn deinit(fixture: *Fixture) void {
        fixture.app.deinit();
        fixture.arena.deinit();
    }
};

fn tokenOf(link: []const u8) []const u8 {
    return link[std.mem.findScalarLast(u8, link, '=').? + 1 ..];
}

test "a reset link sets the password once and ends every session" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const app = &fixture.app;
    const a = fixture.arena.allocator();
    const id = try users.insert(&app.store, .{ .username = "Mira", .email = "a@b.co" }, 0);
    const session = (try app.auth.createSession(id, null, 0)).?;
    const link = try issueLink(app, a, .reset, id, "a@b.co", 0);
    try std.testing.expect(std.mem.startsWith(u8, link, "http://localhost/reset?token="));
    const request: api.ResetConfirm = .{ .token = tokenOf(link), .password = "new password" };
    try std.testing.expectEqual(id, (try resetPassword(app, a, request, 1)).?.user_id);
    try std.testing.expectEqual(null, try app.auth.verify(&session, 2));
    try std.testing.expectEqual(null, try resetPassword(app, a, request, 2));
    const row = (try users.findById(&app.store, a, id)).?;
    try std.testing.expect(try password.verify(a, app.io, row.password_hash.?, "new password"));
    try std.testing.expect(row.email_verified_at_s != null);
}

test "a verification link works once" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const app = &fixture.app;
    const a = fixture.arena.allocator();
    const id = try users.insert(&app.store, .{ .username = "Mira", .email = "a@b.co" }, 0);
    const link = try issueLink(app, a, .verify, id, "a@b.co", 0);
    try std.testing.expect(std.mem.startsWith(u8, link, "http://localhost/verify?token="));
    try std.testing.expectEqual(id, (try redeemVerification(app, a, tokenOf(link), 1)).?);
    try std.testing.expectEqual(null, try redeemVerification(app, a, tokenOf(link), 2));
    try std.testing.expectEqual(null, try redeemVerification(app, a, "nonsense", 2));
}

test "only this browser's state passes" {
    const state = try newToken(std.testing.io);
    const other = try newToken(std.testing.io);
    var buffer: [64]u8 = undefined;
    const cookie = try std.fmt.bufPrint(&buffer, "link.{s}", .{&state});
    try std.testing.expectEqual(Intent.link, checkState(cookie, &state).?);
    try std.testing.expectEqual(null, checkState(cookie, &other));
    try std.testing.expectEqual(null, checkState(cookie, null));
    try std.testing.expectEqual(null, checkState(null, &state));
    try std.testing.expectEqual(null, checkState("login.", ""));
}

test "a Discord identity signs in its account, creating it once" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const app = &fixture.app;
    const a = fixture.arena.allocator();
    const taken = try users.insert(&app.store, .{ .username = "mi_ra" }, 0);
    const identity: discord.Identity = .{ .id = "7", .username = "mi.ra" };
    const id = (try resolveIdentity(app, a, .login, identity, null, 0)).signed_in;
    try std.testing.expect(id != taken);
    const row = (try users.findById(&app.store, a, id)).?;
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
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const a = fixture.arena.allocator();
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
        try std.testing.expect(try createFromDiscord(&fixture.app, a, identity, 0) != null);
    }
    // Quiet: the limit's warning is expected here.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    const extra: discord.Identity = .{ .id = "last", .username = "Mira" };
    try std.testing.expectEqual(null, try createFromDiscord(&fixture.app, a, extra, 0));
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
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    var allowed: u32 = 0;
    for (0..100) |_| allowed += @intFromBool(allowExchange(&fixture.app, "1.2.3.4", 0));
    try std.testing.expectEqual(@as(u32, 10), allowed);
}
