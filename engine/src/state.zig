//! The full game state, held only by the server.

const std = @import("std");
const Event = @import("event.zig").Event;
const GameView = @import("game_view.zig").GameView;
const Resolution = @import("resolution.zig").Resolution;

pub const State = struct {
    /// Never leaves the server (ADR-0007): a browser holding it could predict rolls.
    seed: u64,
    prng: std.Random.Xoshiro256,
    /// Everything not secret. `view()` returns it, redacted per player.
    public: GameView,
    /// Half-done core sequences and abilities, bottom first; no deeper than the decision stack.
    resolving: []const Resolution = &.{},
    /// Tests only: faces the next rolls come up with, before the PRNG is asked again.
    forced_dice: []const Event.DieFace = &.{},
};
