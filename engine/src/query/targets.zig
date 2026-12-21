//! Which Units an attack or a Charge may name.

const std = @import("std");
const Allocator = std.mem.Allocator;
const abilities = @import("../abilities.zig");
const ids = @import("../ids.zig");
const data = @import("data");
const geometry = @import("../geometry.zig");
const loadout = @import("../rules/loadout.zig");
const close_combat = @import("../actions/close_combat.zig");
const targeting = @import("../attack/targeting.zig");
const characteristics = @import("../rules/characteristics.zig");
const questions = @import("../rules/question.zig");
const asking = @import("../rules/ask.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");
const disengagePenalty = @import("../rules/penalty.zig").disengagePenalty;
const chargeRefusal = @import("../rules/charge_eligibility.zig").chargeRefusal;
const GameView = @import("../game_view.zig").GameView;
const Unit = @import("../unit.zig").Unit;
const Obstacles = geometry.obstacles.Obstacles;
const scene = @import("scene.zig");

pub const TargetOption = targeting.TargetOption;

/// The highest face of the Charge Roll.
pub const charge_roll_max_inches = 6;
/// Soft limit: dice one Charge Roll rolls (2D6 "use the higher", and one more, R-103). More
/// asked for are not rolled, and that is reported.
pub const charge_dice_count_max = 4;
const units_per_inch = geometry.limits.units_per_inch;
/// `unitWithin` takes a Base radius and the distance within `distance_query_max`.
const reach_max = geometry.limits.distance_query_max - geometry.limits.base_radius_max;

pub const Error = scene.Error || error{UnknownWeapon};

/// One weapon slot of a Unit's loadout.
pub const UnitWeapon = struct {
    weapon: data.WeaponId,
    /// The Upgrade that brings it; null for a weapon on the card.
    upgrade: ?data.UpgradeId,
    /// How many Models carry it: 0 for a weapon an Upgrade replaced.
    models: u8,
    /// How many of those Models may attack with a Flamer Template (R-207).
    flamer_models: u8 = 0,
};

/// The Unit's weapons by slot index, which is what `Command.Attack.weapon` names.
pub fn unitWeapons(
    arena: Allocator,
    view: *const GameView,
    unit_id: ids.UnitId,
) Error![]const UnitWeapon {
    const unit = view.findUnit(unit_id) orelse return error.UnknownUnit;
    const carried = loadout.ofUnit(view.rules_version, unit);
    const found = try arena.alloc(UnitWeapon, carried.count);
    var scratch: Scratch = .{ .arena = arena };
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    for (carried.slots(), found) |*slot, *listed| {
        const stats = try characteristics.weaponCarrying(&reader, unit_id, slot, null, &.{});
        listed.* = .{
            .weapon = slot.weapon.id,
            .upgrade = slot.upgrade,
            .models = @popCount(slot.carriers),
            .flamer_models = stats.flamer_models,
        };
    }
    try scratch.check();
    return found;
}

/// What `unit`'s weapon may be aimed at, with the dice it would roll. `weapon` is a slot of the
/// Unit's loadout: the card's weapons, then those upgrades bring. A Combat weapon lists the
/// Engaged enemy Units, with the dice each would take as the primary target.
pub fn validTargets(
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
    weapon: u8,
) Error![]const TargetOption {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const attacker = try scene.deployedUnit(view, unit);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    if (weapon >= reader.loadout(attacker.id).count) return error.UnknownWeapon;
    const carried = reader.loadout(unit);
    const found = if (carried.weapons[weapon].weapon.phase == .combat)
        try close_combat.strikeOptions(&reader, unit, weapon)
    else
        try targeting.validTargets(&reader, unit, weapon);
    try scratch.check();
    return found;
}

/// The Charge Roll Distance in 1/100 inch.
pub fn chargeDistance(speed_inches: u8, roll: u8) u32 {
    const inches = @as(u32, speed_inches) + roll;
    return @min(inches * units_per_inch, geometry.limits.distance_query_max);
}

/// What the Unit's passives and Effects make of its Charge Roll: the dice, of which the highest
/// counts, and the inches added to it. The roll itself keeps to `charge_dice_count_max`.
pub fn chargeRollOf(
    reader: *const Reader,
    unit: ids.UnitId,
) questions.ChargeRoll {
    var question: questions.Question = .{ .charge_roll = .{ .unit = unit } };
    asking.ask(reader, unit, &question);
    return question.charge_roll;
}

/// The enemy Units `unit` may declare a Charge against (rules 8.7.7): ground against ground, from
/// an Unengaged Unit without BURROWED or the Disengage penalty, that the best roll takes some
/// Leading Model into Engagement with, round terrain and Models. A search too complex to finish
/// keeps the Unit in, so `declare_charge` may still refuse it.
pub fn chargeTargets(
    arena: Allocator,
    view: *const GameView,
    unit_id: ids.UnitId,
) scene.Error![]const ids.UnitId {
    var scratch: Scratch = .{ .arena = arena };
    const board = try scratch.boardOf(view);
    const unit = try scene.deployedUnit(view, unit_id);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    if (disengagePenalty(&reader, unit_id) or chargeRefusal(&reader, unit_id) != null) return &.{};
    const speed = characteristics.speed(&reader, unit_id) orelse return &.{};
    const bonus = chargeRollOf(&reader, unit_id).bonus;
    const furthest = chargeDistance(speed, charge_roll_max_inches +| bonus);
    const reach = @min(@as(i32, @intCast(furthest)) + geometry.limits.engagement_range, reach_max);
    var found: std.ArrayList(ids.UnitId) = .empty;
    for (view.units) |*other| {
        if (!other.onBattlefield()) continue;
        if (other.owner == unit.owner) continue;
        if (scene.isFlying(scene.profileOf(view.rules_version, other))) continue;
        if (!reader.unitWithin(unit.id, other.id, reach)) continue;
        if (!try chargeable(&reader, board, unit, other.id, furthest)) continue;
        try found.append(arena, other.id);
    }
    try scratch.check();
    return found.items;
}

/// Whether some Model of `unit` leading a Charge of `distance` ends Engaged with `target`.
fn chargeable(
    reader: *const Reader,
    board: *const geometry.Board,
    unit: *const Unit,
    target: ids.UnitId,
    distance: u32,
) Allocator.Error!bool {
    const arena = reader.arena;
    const version = reader.view.rules_version;
    const rules = scene.moveRulesOf(reader, unit.id);
    const crushing = try scene.crushingBoard(arena, board, rules);
    const aimed = reader.view.findUnit(target).?.models;
    for (0..unit.models.len) |leader| {
        const body = scene.bodyOf(version, unit, @intCast(leader));
        const mover = scene.moverOf(body, rules);
        const obstacles: Obstacles = try .build(arena, crushing.board, mover, &.{});
        const start = body.circle.centre;
        var prefer = aimed[0].position;
        for (aimed[1..]) |model| {
            const squared = geometry.int_math.distanceSquared(start, model.position);
            if (squared < geometry.int_math.distanceSquared(start, prefer)) prefer = model.position;
        }
        const targets: []const ids.UnitId = &.{target};
        const found = geometry.charge_end.findChargeEnd(
            arena,
            &obstacles,
            start,
            distance,
            targets,
            prefer,
        ) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.TooComplex => return true,
        };
        if (found != null) return true;
    }
    return false;
}
