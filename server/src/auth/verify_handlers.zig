//! The emailed link that verifies an address.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const account_handlers = @import("account_handlers.zig");
const Auth = @import("Auth.zig");
const email_out = @import("email.zig");
const email_tokens = @import("../store/email_tokens.zig");
const users = @import("../store/users.zig");
const Allocator = std.mem.Allocator;

pub fn verifyEmail(app: *App, ex: *Exchange) anyerror!void {
    const request = try ex.body(api.EmailToken);
    const user_id = try redeemVerification(app, ex.arena, request.token, ex.now_s) orelse
        return ex.fail(.invalid_input, email_out.bad_link, "token");
    try ex.ok(try account_handlers.readMe(app, ex, user_id));
}

/// Emails a verification link to a new address.
pub fn sendVerification(
    app: *App,
    ex: *Exchange,
    user_id: api.UserId,
    email: []const u8,
) !void {
    const link = try email_out.issueLink(app, ex.arena, .verify, user_id, email, ex.now_s);
    email_out.sendEmail(app, email, "Verify your email", link);
}

fn redeemVerification(app: *App, arena: Allocator, token: []const u8, now_s: u32) !?api.UserId {
    const hash = Auth.tokenHash(token) orelse return null;
    const used = try email_tokens.consume(&app.store, arena, &hash, .verify, now_s) orelse
        return null;
    if (!try users.markEmailVerified(&app.store, used.user_id, used.email, now_s)) return null;
    return used.user_id;
}

test "a verification link works once" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var app_state: App = undefined;
    try app_state.initForTest();
    defer app_state.deinit();
    const app = &app_state;
    const a = arena.allocator();
    const id = try users.insert(&app.store, .{ .username = "Mira", .email = "a@b.co" }, 0);
    const link = try email_out.issueLink(app, a, .verify, id, "a@b.co", 0);
    try std.testing.expect(std.mem.startsWith(u8, link, "http://localhost/verify?token="));
    try std.testing.expectEqual(id, (try redeemVerification(app, a, email_out.tokenOf(link), 1)).?);
    try std.testing.expectEqual(null, try redeemVerification(app, a, email_out.tokenOf(link), 2));
    try std.testing.expectEqual(null, try redeemVerification(app, a, "nonsense", 2));
}
