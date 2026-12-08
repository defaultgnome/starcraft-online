//! The emailed link that resets a password.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const account = @import("account.zig");
const account_handlers = @import("account_handlers.zig");
const Auth = @import("Auth.zig");
const email_out = @import("email.zig");
const password = @import("password.zig");
const rate_limit = @import("rate_limit.zig");
const channel = @import("../lobby/channel.zig");
const email_tokens = @import("../store/email_tokens.zig");
const users = @import("../store/users.zig");
const Allocator = std.mem.Allocator;

/// Answers 204 whether or not the address has an account.
pub fn requestReset(app: *App, ex: *Exchange) anyerror!void {
    const request = try ex.body(api.ResetRequest);
    if (account.checkEmail(request.email)) |problem| {
        return ex.fail(.invalid_input, problem.message, problem.field);
    }
    // `.password` keys are otherwise user ids, which hold no `@`. Not `.login`: asking for
    // resets must not lock the owner out of signing in.
    const address = ex.clientAddress();
    if (!app.rate_limit.allowFrom(address, .password, request.email, ex.now_s)) {
        return ex.fail(.rate_limited, rate_limit.refusal, null);
    }
    if (try users.findByLogin(&app.store, ex.arena, request.email)) |row| {
        if (row.email) |email| {
            const link = try email_out.issueLink(app, ex.arena, .reset, row.id, email, ex.now_s);
            email_out.sendEmail(app, email, "Reset your password", link);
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
        return ex.fail(.invalid_input, email_out.bad_link, "token");
    channel.signedOut(app, ex.arena, reset.user_id);
    try account_handlers.startSession(app, ex, reset.user_id, reset.password_hash);
    try ex.ok(try account_handlers.readMe(app, ex, reset.user_id));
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

test "a reset link sets the password once and ends every session" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var app_state: App = undefined;
    try app_state.initForTest();
    defer app_state.deinit();
    const app = &app_state;
    const a = arena.allocator();
    const id = try users.insert(&app.store, .{ .username = "Mira", .email = "a@b.co" }, 0);
    const session = (try app.auth.createSession(id, null, 0)).?;
    const link = try email_out.issueLink(app, a, .reset, id, "a@b.co", 0);
    try std.testing.expect(std.mem.startsWith(u8, link, "http://localhost/reset?token="));
    const token = email_out.tokenOf(link);
    const request: api.ResetConfirm = .{ .token = token, .password = "new password" };
    try std.testing.expectEqual(id, (try resetPassword(app, a, request, 1)).?.user_id);
    try std.testing.expectEqual(null, try app.auth.verify(&session, 2));
    try std.testing.expectEqual(null, try resetPassword(app, a, request, 2));
    const row = (try users.findById(&app.store, a, id)).?;
    try std.testing.expect(try password.verify(a, app.io, row.password_hash.?, "new password"));
    try std.testing.expect(row.email_verified_at_s != null);
}
