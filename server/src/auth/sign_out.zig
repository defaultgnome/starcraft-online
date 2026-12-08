//! Where a session's end reaches the rest of the server: its sockets close and, once nobody is
//! signed in as that user, their seat goes. Every handler that ends sessions calls here, so none
//! forgets one of the two.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const channel = @import("../lobby/channel.zig");
const sessions = @import("../store/sessions.zig");
const Allocator = std.mem.Allocator;

/// One session ended (logout): its sockets close; the seat stays while another session lives.
pub fn session(
    app: *App,
    arena: Allocator,
    user_id: api.UserId,
    ended: *const sessions.Hash,
    now_s: u32,
) !void {
    try channel.sessionEnded(app, arena, user_id, ended, now_s);
}

/// Every session of the user ended (reset, deletion): all their sockets close and the seat goes.
pub fn everywhere(app: *App, arena: Allocator, user_id: api.UserId) void {
    channel.signedOut(app, arena, user_id);
}

/// The other sessions ended and this browser's stays (password change): the user's sockets
/// close, this browser's reconnects, and the seat stays.
pub fn others(app: *App, user_id: api.UserId) void {
    app.sockets.closeUser(user_id);
}

test "others keeps the session and the seat; everywhere gives up the seat" {
    const users = @import("../store/users.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    const id = try users.insert(&app.store, .{ .username = "Mira" }, 0);
    const token = (try app.auth.createSession(id, null, 0)).?;
    const host = try users.publicUser(&app.store, a, id);
    const request: api.TableCreate = .{ .name = "Ashfall", .settings = .{
        .limits = .{ .scale = .skirmish },
        .clock_minutes = null,
        .ranked = false,
        .map = .hollowmere_divide,
        .private = false,
    } };
    _ = try app.lobby.create(a, host, request, @splat(0), 0, true);

    // Which sockets close is the registry's own test (a `Socket` needs a real descriptor); here,
    // what stays.
    others(app, id);
    try std.testing.expect(try app.auth.verify(&token, 1) != null);
    try std.testing.expectEqual(1, (try app.lobby.listVisible(a, id)).len);

    everywhere(app, a, id);
    try std.testing.expectEqual(0, (try app.lobby.listVisible(a, id)).len);
}
