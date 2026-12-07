//! Which Units an attack or a Charge may name.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const geometry = @import("../geometry.zig");
const targeting = @import("../attack/targeting.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const scene = @import("scene.zig");

pub const TargetOption = targeting.TargetOption;

pub const Error = scene.Error || error{ UnknownWeapon, PlayerOutOfRange };

/// What `unit`'s weapon may be aimed at, with the dice it would roll. `weapon` is a slot of the
/// Unit's loadout: the card's weapons, then those upgrades bring.
pub fn validTargets(
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
    weapon: u8,
) Error![]const TargetOption {
    _ = try scene.load(arena, view);
    const attacker = try scene.deployedUnit(view, unit);
    for (view.units) |other| {
        if (other.owner >= ids.player_count) return error.PlayerOutOfRange;
    }
    const reader: Reader = .{ .view = view, .arena = arena };
    if (weapon >= targeting.loadoutOf(&reader, attacker.id).count) return error.UnknownWeapon;
    return targeting.validTargets(arena, view, unit, weapon);
}

/// The enemy Units `unit` may declare a Charge against (rules 8.6): ground against ground, from
/// an Unengaged Unit without the Disengage penalty. How far away they are is not considered.
pub fn chargeTargets(
    arena: Allocator,
    view: *const GameView,
    unit_id: ids.UnitId,
) scene.Error![]const ids.UnitId {
    const board = try scene.load(arena, view);
    const unit = try scene.deployedUnit(view, unit_id);
    if (unit.disengage_penalty) return &.{};
    if (scene.isFlying(scene.profileOf(view.rules_version, unit))) return &.{};
    var found: std.ArrayList(ids.UnitId) = .empty;
    for (view.units) |*other| {
        if (!other.onBattlefield()) continue;
        if (other.owner == unit.owner) continue;
        if (geometry.engagement.unitsEngaged(board, unit.id, other.id)) return &.{};
        if (scene.isFlying(scene.profileOf(view.rules_version, other))) continue;
        try found.append(arena, other.id);
    }
    return found.items;
}
