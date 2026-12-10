//! Register, sign in and out, and the signed-in account.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const rooms = @import("../rooms/channel.zig");
const Exchange = @import("../http.zig").Exchange;
const account_store = @import("account_store.zig");
const account = @import("account.zig");
const password = @import("password.zig");
const rate_limit = @import("rate_limit.zig");
const Auth = @import("Auth.zig");
const verify = @import("verify_handlers.zig");
const sign_out = @import("sign_out.zig");
const guest = @import("guest.zig");

const wrong_login = "Wrong username or password.";
const guest_password_message = "Guests have no password. Create an account to set one.";

pub fn register(app: *App, ex: *Exchange) anyerror!void {
    const request = try ex.body(api.RegisterRequest);
    try require(ex, account.checkUsername(request.username));
    try require(ex, account.checkEmail(request.email));
    try require(ex, account.checkPassword(request.password, "password"));
    // Counts every try: an address makes accounts at a bounded rate.
    if (!app.rate_limit.allow(.register, ex.clientAddress(), ex.now_s)) return tooMany(ex);
    const new_user: account_store.NewUser = .{
        .username = request.username,
        .email = request.email,
        .password_hash = try app.hasher.hash(ex.arena, request.password),
    };
    const user_id = account_store.insert(&app.store, new_user, ex.now_s) catch |err| switch (err) {
        error.Constraint => return taken(app, ex, request),
        else => return err,
    };
    try verify.sendVerification(app, ex, user_id, request.email);
    try startSession(app, ex, user_id, null);
    try ex.created(try readMe(app, ex, user_id));
}

pub fn login(app: *App, ex: *Exchange) anyerror!void {
    const request = try ex.body(api.LoginRequest);
    // The attempt is counted before the password is checked, because the hash can queue and a
    // burst of guesses would all see an old count. A good sign-in gives it back, so only
    // failures stay counted. An address gets few; a name gets more, from all addresses
    // together, and its window ends, so a stranger cannot hold the owner out for long.
    const address = ex.clientAddress();
    const limiter = &app.rate_limit;
    if (!limiter.allow(.login, address, ex.now_s)) return tooMany(ex);
    if (!limiter.allow(.login_name, request.login, ex.now_s)) {
        limiter.refund(.login, address, ex.now_s);
        return tooMany(ex);
    }
    // A failure of ours (store, hasher, memory) is not a guess: it gives the attempts back.
    const checked = verifiedLogin(app, ex, request) catch |err| {
        limiter.refund(.login, address, ex.now_s);
        limiter.refund(.login_name, request.login, ex.now_s);
        return err;
    };
    const verified = checked orelse return ex.fail(.unauthorized, wrong_login, null);
    limiter.refund(.login, address, ex.now_s);
    limiter.refund(.login_name, request.login, ex.now_s);
    try startSession(app, ex, verified.user_id, verified.password_hash);
    try ex.ok(try readMe(app, ex, verified.user_id));
}

fn verifiedLogin(app: *App, ex: *Exchange, request: api.LoginRequest) !?Verified {
    if (request.password.len > account.password_len_max) return null;
    return try checkCredentials(app, ex, request);
}

pub fn logout(app: *App, ex: *Exchange) anyerror!void {
    if (try app.optionalUser(ex)) |session| {
        if (session.guest) {
            // A guest has no way back in, so signing out ends the account.
            try guest.end(app, ex.arena, session.user_id, ex.now_s);
        } else {
            try app.auth.endSessionByHash(&session.hash);
            try sign_out.session(app, ex.arena, session.user_id, &session.hash, ex.now_s);
        }
    }
    try ex.clearCookie(App.session_cookie);
    ex.noContent();
}

pub fn me(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    try ex.ok(try readMe(app, ex, user_id));
}

pub fn updateMe(app: *App, ex: *Exchange) anyerror!void {
    const session = try app.requireSession(ex);
    const user_id = session.user_id;
    // Lenient: a tab opened before an update may still send a setting removed since.
    const text = ex.request.body() orelse
        return ex.fail(.invalid_input, "The request has no body.", null);
    const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
    const update = std.json.parseFromSliceLeaky(api.MeUpdate, ex.arena, text, options) catch |err|
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return ex.fail(.invalid_input, "The request body is not valid.", null),
        };
    // Only a new name is checked: a name already held stays saveable.
    const row = try readRow(app, ex, user_id);
    if (!std.mem.eql(u8, row.username, update.username)) {
        if (session.guest) return ex.fail(.forbidden, "A guest keeps its name.", "username");
        try require(ex, account.checkUsername(update.username));
    }
    try require(ex, account.checkIcon(update.icon_id));
    try require(ex, account.checkSettings(update.settings));
    const settings_json = try std.json.Stringify.valueAlloc(ex.arena, update.settings, .{});
    const updated = account_store.updateProfile(
        &app.store,
        user_id,
        update.username,
        update.icon_id,
        settings_json,
    ) catch |err| switch (err) {
        error.Constraint => return ex.fail(.conflict, "That username is taken.", "username"),
        else => return err,
    };
    // Deleted since the session was checked.
    if (!updated) return ex.fail(.unauthorized, "Sign in first.", null);
    try ex.ok(try readMe(app, ex, user_id));
}

pub fn deleteMe(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const request = try ex.body(api.AccountDelete);
    const row = try readRow(app, ex, user_id);
    if (!std.ascii.eqlIgnoreCase(request.confirm_username, row.username)) {
        return ex.fail(.invalid_input, "Type your username to confirm.", "confirm_username");
    }
    try rooms.deleteAccount(app, ex.arena, user_id, ex.now_s);
    sign_out.everywhere(app, ex.arena, user_id);
    try ex.clearCookie(App.session_cookie);
    ex.noContent();
}

pub fn changePassword(app: *App, ex: *Exchange) anyerror!void {
    const session = try app.requireSession(ex);
    const user_id = session.user_id;
    // A guest has no password hash, so without this it could set a first one.
    if (session.guest) return ex.fail(.forbidden, guest_password_message, null);
    const request = try ex.body(api.PasswordChange);
    try require(ex, account.checkPassword(request.new_password, "new_password"));
    // It checks a password, so a stolen session must not get unlimited guesses.
    if (!app.rate_limit.allowPasswordChange(user_id, ex.now_s)) {
        return ex.fail(.rate_limited, rate_limit.refusal, null);
    }
    const row = try readRow(app, ex, user_id);
    if (row.password_hash) |stored| {
        const matches = request.current_password.len <= account.password_len_max and
            try app.hasher.verify(ex.arena, stored, request.current_password);
        if (!matches) {
            return ex.fail(.invalid_input, "Wrong current password.", "current_password");
        }
    }
    const hash = try app.hasher.hash(ex.arena, request.new_password);
    const changed = try account_store.changePassword(
        &app.store,
        user_id,
        row.password_hash,
        hash,
        &session.hash,
    );
    if (!changed) return ex.fail(.conflict, "The password just changed. Try again.", null);
    // The other sessions are gone; this browser's socket reconnects.
    sign_out.others(app, user_id);
    ex.noContent();
}

/// Signs this browser in: a new session and its cookie. `password_hash`, when given, must
/// still be the stored one.
pub fn startSession(
    app: *App,
    ex: *Exchange,
    user_id: api.UserId,
    password_hash: ?[]const u8,
) !void {
    const token = try app.auth.createSession(user_id, password_hash, ex.now_s) orelse
        return ex.fail(.unauthorized, wrong_login, null);
    try ex.setCookie(App.session_cookie, try ex.arena.dupe(u8, &token), Auth.lifetime_s);
}

pub fn readMe(app: *App, ex: *Exchange, user_id: api.UserId) !api.Me {
    const row = try readRow(app, ex, user_id);
    // Lenient: a row written by an older server stays readable.
    const settings = try std.json.parseFromSliceLeaky(
        api.Settings,
        ex.arena,
        row.settings_json,
        .{ .ignore_unknown_fields = true },
    );
    return .{
        .id = row.id,
        .username = row.username,
        .email = row.email,
        .email_verified = row.email_verified_at_s != null,
        .has_password = row.password_hash != null,
        .discord_linked = row.discord_id != null,
        .icon_id = row.icon_id,
        .settings = settings,
        .created_at_s = row.created_at_s,
        .guest = row.isGuest(),
    };
}

fn readRow(app: *App, ex: *Exchange, user_id: api.UserId) !account_store.UserRow {
    return try account_store.findById(&app.store, ex.arena, user_id) orelse error.UserNotFound;
}

const Verified = struct { user_id: api.UserId, password_hash: []const u8 };

/// Who these credentials belong to. Upgrades a weak stored hash on the way.
fn checkCredentials(app: *App, ex: *Exchange, request: api.LoginRequest) !?Verified {
    const found = try account_store.findByLogin(&app.store, ex.arena, request.login);
    const stored = if (found) |row| row.password_hash else null;
    const phc = stored orelse {
        // Costs what a real check costs, so timing does not tell which accounts exist.
        _ = try app.hasher.hash(ex.arena, request.password);
        return null;
    };
    if (!try app.hasher.verify(ex.arena, phc, request.password)) return null;
    const user_id = found.?.id;
    if (!password.needsRehash(phc)) return .{ .user_id = user_id, .password_hash = phc };
    const hash = try app.hasher.hash(ex.arena, request.password);
    if (!try account_store.replacePasswordHash(&app.store, user_id, phc, hash)) return null;
    return .{ .user_id = user_id, .password_hash = hash };
}

fn require(ex: *Exchange, problem: ?account.Problem) !void {
    const found = problem orelse return;
    return ex.fail(.invalid_input, found.message, found.field);
}

fn tooMany(ex: *Exchange) anyerror {
    return ex.fail(.rate_limited, rate_limit.refusal, null);
}

/// Which of a new account's two unique values is in use. Saying so is the decision: the form
/// tells a player their email has an account, and the per-address register limit bounds probing.
fn taken(app: *App, ex: *Exchange, request: api.RegisterRequest) !void {
    if (try account_store.findByLogin(&app.store, ex.arena, request.email) != null) {
        return ex.fail(.conflict, "That email already has an account.", "email");
    }
    return ex.fail(.conflict, "That username is taken.", "username");
}
