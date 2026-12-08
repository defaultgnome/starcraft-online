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
