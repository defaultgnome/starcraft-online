//! Which Units an attack or a Charge may name.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const geometry = @import("../geometry.zig");
const targeting = @import("../attack/targeting.zig");
const characteristics = @import("../rules/characteristics.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const GameView = @import("../game_view.zig").GameView;
const scene = @import("scene.zig");

pub const TargetOption = targeting.TargetOption;

/// The highest face of the Charge Roll.
pub const charge_roll_max_inches = 6;
const units_per_inch = 100;
/// `unitWithin` takes a Base radius and the distance within `distance_query_max`.
const reach_max = geometry.limits.distance_query_max - geometry.limits.base_radius_max;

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

/// The Charge Roll Distance in 1/100 inch.
pub fn chargeDistance(speed_inches: u8, roll: u8) u32 {
    const inches = @as(u32, speed_inches) + roll;
    return @min(inches * units_per_inch, geometry.limits.distance_query_max);
}

/// The enemy Units `unit` may declare a Charge against (rules 8.7.7): ground against ground, from
/// an Unengaged Unit without BURROWED or the Disengage penalty, near enough for a roll of 6.
/// Terrain and other Models are not looked at, so `declare_charge` may still refuse one.
pub fn chargeTargets(
    arena: Allocator,
    view: *const GameView,
    unit_id: ids.UnitId,
) scene.Error![]const ids.UnitId {
    const board = try scene.load(arena, view);
    const unit = try scene.deployedUnit(view, unit_id);
    if (unit.disengage_penalty or unit.statuses.burrowed) return &.{};
    if (scene.isFlying(scene.profileOf(view.rules_version, unit))) return &.{};
    const reader: Reader = .{ .view = view, .arena = arena };
    const speed = characteristics.speed(&reader, unit_id) orelse return &.{};
    const furthest: i32 = @intCast(chargeDistance(speed, charge_roll_max_inches));
    const reach = @min(furthest + geometry.limits.engagement_range, reach_max);
    var found: std.ArrayList(ids.UnitId) = .empty;
    for (view.units) |*other| {
        if (!other.onBattlefield()) continue;
        if (other.owner == unit.owner) continue;
        if (geometry.engagement.unitsEngaged(board, unit.id, other.id)) return &.{};
        if (scene.isFlying(scene.profileOf(view.rules_version, other))) continue;
        if (!reader.unitWithin(unit.id, other.id, reach)) continue;
        try found.append(arena, other.id);
    }
    return found.items;
}
