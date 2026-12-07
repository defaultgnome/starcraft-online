//! Register, sign in and out, and the signed-in account.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const account = @import("account.zig");
const password = @import("password.zig");
const sessions = @import("../store/sessions.zig");
const users = @import("../store/users.zig");
const link = @import("link_handlers.zig");

const wrong_login = "Wrong username or password.";

pub fn register(app: *App, ex: *Exchange) anyerror!void {
    const request = try ex.body(api.RegisterRequest);
    try require(ex, account.checkUsername(request.username));
    try require(ex, account.checkEmail(request.email));
    try require(ex, account.checkPassword(request.password, "password"));
    try limit(app, ex, request.username);
    const new_user: users.NewUser = .{
        .username = request.username,
        .email = request.email,
        .password_hash = try password.hash(ex.arena, app.io, request.password),
    };
    const user_id = users.insert(&app.store, new_user, ex.now_s) catch |err| switch (err) {
        error.Constraint => return taken(app, ex, request.email),
        else => return err,
    };
    try link.sendVerification(app, ex, user_id, request.email);
    try startSession(app, ex, user_id);
    try ex.created(try readMe(app, ex, user_id));
}

pub fn login(app: *App, ex: *Exchange) anyerror!void {
    const request = try ex.body(api.LoginRequest);
    try limit(app, ex, request.login);
    if (request.password.len > account.password_len_max) {
        return ex.fail(.unauthorized, wrong_login, null);
    }
    const user_id = try checkCredentials(app, ex, request) orelse
        return ex.fail(.unauthorized, wrong_login, null);
    try startSession(app, ex, user_id);
    try ex.ok(try readMe(app, ex, user_id));
}

pub fn logout(app: *App, ex: *Exchange) anyerror!void {
    if (ex.cookie(App.session_cookie)) |token| try app.auth.endSession(token);
    try ex.clearCookie(App.session_cookie);
    ex.noContent();
}

pub fn me(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    try ex.ok(try readMe(app, ex, user_id));
}

pub fn updateMe(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const update = try ex.body(api.MeUpdate);
    try require(ex, account.checkUsername(update.username));
    try require(ex, account.checkSettings(update.settings));
    const settings_json = try std.json.Stringify.valueAlloc(ex.arena, update.settings, .{});
    users.updateProfile(
        &app.store,
        user_id,
        update.username,
        update.icon_id,
        settings_json,
    ) catch |err| switch (err) {
        error.Constraint => return ex.fail(.conflict, "That username is taken.", "username"),
        else => return err,
    };
    try ex.ok(try readMe(app, ex, user_id));
}

pub fn deleteMe(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const request = try ex.body(api.AccountDelete);
    const row = try readRow(app, ex, user_id);
    if (!std.ascii.eqlIgnoreCase(request.confirm_username, row.username)) {
        return ex.fail(.invalid_input, "Type your username to confirm.", "confirm_username");
    }
    try users.deleteAccount(&app.store, user_id, ex.now_s);
    try ex.clearCookie(App.session_cookie);
    ex.noContent();
}

pub fn changePassword(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const request = try ex.body(api.PasswordChange);
    try require(ex, account.checkPassword(request.new_password, "new_password"));
    const row = try readRow(app, ex, user_id);
    if (row.password_hash) |stored| {
        const matches = request.current_password.len <= account.password_len_max and
            try password.verify(ex.arena, app.io, stored, request.current_password);
        if (!matches) {
            return ex.fail(.invalid_input, "Wrong current password.", "current_password");
        }
    }
    const hash = try password.hash(ex.arena, app.io, request.new_password);
    // Sessions first: a failure in between never leaves a stranger signed in.
    try app.auth.endOtherSessions(user_id, ex.cookie(App.session_cookie));
    try users.setPasswordHash(&app.store, user_id, hash);
    ex.noContent();
}

/// Signs this browser in: a new session and its cookie.
pub fn startSession(app: *App, ex: *Exchange, user_id: api.UserId) !void {
    const token = try app.auth.createSession(user_id, ex.now_s);
    try ex.setCookie(App.session_cookie, try ex.arena.dupe(u8, &token), sessions.lifetime_s);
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
    };
}

fn readRow(app: *App, ex: *Exchange, user_id: api.UserId) !users.UserRow {
    return try users.findById(&app.store, ex.arena, user_id) orelse error.UserNotFound;
}

/// The user these credentials belong to. Upgrades a weak stored hash on the way.
fn checkCredentials(app: *App, ex: *Exchange, request: api.LoginRequest) !?api.UserId {
    const found = try users.findByLogin(&app.store, ex.arena, request.login);
    const stored = if (found) |row| row.password_hash else null;
    const phc = stored orelse {
        // Costs what a real check costs, so timing does not tell which accounts exist.
        _ = try password.hash(ex.arena, app.io, request.password);
        return null;
    };
    if (!try password.verify(ex.arena, app.io, phc, request.password)) return null;
    const user_id = found.?.id;
    if (password.needsRehash(phc)) {
        const hash = try password.hash(ex.arena, app.io, request.password);
        try users.setPasswordHash(&app.store, user_id, hash);
    }
    return user_id;
}

fn require(ex: *Exchange, problem: ?account.Problem) !void {
    const found = problem orelse return;
    return ex.fail(.invalid_input, found.message, found.field);
}

/// Counts one attempt against the client's address and against the name.
fn limit(app: *App, ex: *Exchange, name: []const u8) !void {
    const by_address = app.rate_limit.allow(.address, ex.clientAddress(), ex.now_s);
    if (by_address and app.rate_limit.allow(.login, name, ex.now_s)) return;
    return ex.fail(.rate_limited, "Too many attempts. Try again in a few minutes.", null);
}

/// Which of a new account's two unique values is in use.
fn taken(app: *App, ex: *Exchange, email: []const u8) anyerror {
    if (try users.findByLogin(&app.store, ex.arena, email) != null) {
        return ex.fail(.conflict, "That email already has an account.", "email");
    }
    return ex.fail(.conflict, "That username is taken.", "username");
}
