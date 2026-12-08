//! The State hash of a view, as text.

const std = @import("std");
const Allocator = std.mem.Allocator;
const view_hash = @import("../view_hash.zig");
const GameView = @import("../game_view.zig").GameView;

/// The State hash as 16 hex digits: a JavaScript number cannot hold it.
pub fn hashView(arena: Allocator, view: *const GameView) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{x:0>16}", .{view_hash.hashView(view.*)});
}
