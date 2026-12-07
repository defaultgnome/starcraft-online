//! Which abilities may be used now.
//! Not written yet: using abilities and reacting are refused by `step`, so none is listed.

const std = @import("std");
const data = @import("data");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const AbilityOwner = @import("../command.zig").AbilityOwner;
const GameView = @import("../game_view.zig").GameView;
const Trigger = @import("../trigger.zig").Trigger;
const scene = @import("scene.zig");

/// An ability and the Unit or card that prints it.
pub const AbilityOption = struct {
    owner: AbilityOwner,
    ability: data.AbilityId,
};

pub const Error = scene.Error || error{PlayerOutOfRange};

/// The Active Abilities `unit`, on the battlefield or in Reserves, may use.
pub fn usableAbilities(
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
) Error![]const AbilityOption {
    _ = try scene.load(arena, view);
    if (view.findUnit(unit) == null) return error.UnknownUnit;
    return &.{};
}

/// The Reactions `player` could answer `trigger` with.
pub fn eligibleReactions(
    arena: Allocator,
    view: *const GameView,
    player: ids.PlayerId,
    trigger: Trigger,
) Error![]const AbilityOption {
    _ = try scene.load(arena, view);
    if (player >= ids.player_count) return error.PlayerOutOfRange;
    _ = trigger;
    return &.{};
}
