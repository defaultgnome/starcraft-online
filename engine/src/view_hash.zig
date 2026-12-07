//! The State hash a browser compares to find a desync.

const GameView = @import("game_view.zig").GameView;

pub fn hashView(view: GameView) u64 {
    _ = view;
    return 0;
}
