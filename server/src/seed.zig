//! `server seed`: development users, lists and finished games. Owned by task S4.

const std = @import("std");
const App = @import("App.zig");

pub fn run(app: *App) !void {
    _ = app;
    std.log.warn("seed is not built yet", .{});
}
