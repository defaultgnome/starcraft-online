//! What a player or a spectator (null) may not see of a view (Closed Lists).
//! Today the view is returned unchanged.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const GameView = @import("game_view.zig").GameView;

pub fn redact(arena: Allocator, view: GameView, player: ?ids.PlayerId) Allocator.Error!GameView {
    _ = arena;
    _ = player;
    return view;
}
