//! What a weapon may be aimed at (rules 8.7.3). Runs in the browser too: no State, no dice.
//! Not written yet: every target is refused and none is listed.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const Event = @import("../event.zig").Event;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;

pub const TargetOption = struct {
    unit: ids.UnitId,
    /// Attack dice the Batch would roll.
    dice: u16,
};

pub fn checkTarget(
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
    spotter: ?Event.ModelRef,
) ?Rejection {
    _ = reader;
    _ = attacker;
    _ = weapon;
    _ = target;
    _ = spotter;
    return .not_implemented;
}

pub fn validTargets(
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
    weapon: u8,
) Allocator.Error![]const TargetOption {
    _ = arena;
    _ = view;
    _ = unit;
    _ = weapon;
    return &.{};
}
