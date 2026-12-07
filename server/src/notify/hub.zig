//! What happens on `/ws`: `http.zig` calls these for each socket. Owned by task S5; until then
//! sockets connect and are ignored.

const api = @import("api");
const App = @import("../App.zig");
const http = @import("../http.zig");

pub fn opened(app: *App, socket: http.Socket, user_id: api.UserId) void {
    _ = .{ app, socket, user_id };
}

pub fn received(app: *App, socket: http.Socket, text: []const u8) void {
    _ = .{ app, socket, text };
}

/// Also called for a socket `opened` never saw: the upgrade can fail in between.
pub fn closed(app: *App, socket: http.Socket) void {
    _ = .{ app, socket };
}
