//! How ability code looks at a game. It wraps only a view, so the same checks run in the browser.
//! It has no methods yet.

const std = @import("std");
const GameView = @import("../game_view.zig").GameView;

pub const Reader = struct {
    view: *const GameView,
    /// Scratch memory for geometry.
    arena: std.mem.Allocator,
};
