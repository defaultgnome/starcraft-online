//! What a weapon may be aimed at (rules 8.7.3). Runs in the browser too: no State, no dice.
//! The attacker id names a Unit of the view; target and spotter come from a player and are
//! checked here.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const characteristics = @import("../rules/characteristics.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const keywords = @import("keywords.zig");
const limits = geometry.limits;
const loadout = @import("../rules/loadout.zig");
const sequence = @import("sequence.zig");
const disengagePenalty = @import("../rules/penalty.zig").disengagePenalty;
const Event = @import("../event.zig").Event;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Unit = @import("../unit.zig").Unit;

/// The view measures in 1/100 inch.
const hundredths_per_inch = 100;

pub const TargetOption = struct {
    unit: ids.UnitId,
    /// Attack dice the Batch would roll.
    dice: u16,
};

/// Who contributes dice to a legal Batch.
pub const Aim = struct {
    acting_models: []const Event.ModelRef,
    /// One bit per acting Model's index: at Long Range.
    long_range_models: u32,
};

pub const Result = union(enum) {
    refused: Rejection,
    aimed: Aim,
};

/// `weapon` is a slot of the attacker's loadout. A template weapon is judged like any other;
/// the Batch refuses to resolve it.
pub fn checkTarget(
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
    spotter: ?Event.ModelRef,
) Allocator.Error!?Rejection {
    return switch (try aim(reader, attacker, weapon, target, spotter)) {
        .refused => |why| why,
        .aimed => null,
    };
}

/// `checkTarget` with the Models that would act. They live in the Reader's arena.
pub fn aim(
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
    spotter: ?Event.ModelRef,
) Allocator.Error!Result {
    const carried = loadoutOf(reader, attacker);
    if (weapon >= carried.count) return .{ .refused = .not_eligible_now };
    const slot = &carried.weapons[weapon];
    if (weaponRefusal(reader, attacker, slot)) |why| return .{ .refused = why };
    const models = unfiredModels(reader.unit(attacker), &carried, slot);
    if (models == 0) return .{ .refused = .weapon_already_fired };
    if (!targetable(reader, attacker, slot, target)) return .{ .refused = .target_illegal };
    const stats = try characteristics.weapon(reader, attacker, slot, target);
    if (engagementRefusal(reader, attacker, slot, stats, target)) |why| {
        return .{ .refused = why };
    }
    if (spotter) |ref| return spot(reader, attacker, slot, models, target, ref);
    const range: i32 = switch (slot.weapon.range) {
        .inches => |inches| @as(i32, inches) * hundredths_per_inch,
        .flamer_template => return .{ .refused = .template_not_supported },
        .engagement => return .{ .refused = .weapon_wrong_phase },
    };
    const long = keywords.value(stats.keywords, .long_range_inches) orelse 0;
    return measure(reader, attacker, models, target, .{
        .range = range,
        .range_long = @max(range, @as(i32, long) * hundredths_per_inch),
        .indirect = keywords.has(stats.keywords, .indirect_fire),
    });
}

/// The Units `unit`'s weapon may be aimed at without a spotter; none for a template weapon.
/// The view must load as a board and hold `unit`.
pub fn validTargets(
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
    weapon: u8,
) Allocator.Error![]const TargetOption {
    const reader: Reader = .{ .view = view, .arena = arena };
    const carried = loadoutOf(&reader, unit);
    if (weapon >= carried.count) return &.{};
    if (isTemplate(&carried.weapons[weapon])) return &.{};
    var found: std.ArrayList(TargetOption) = .empty;
    for (view.units) |other| {
        const aimed = switch (try aim(&reader, unit, weapon, other.id, null)) {
            .refused => continue,
            .aimed => |aimed| aimed,
        };
        const dice = try sequence.attackDice(&reader, .{
            .attacker = unit,
            .weapon = carried.weapons[weapon].weapon.name,
            .target = other.id,
            .phase = .assault,
            .acting_models = aimed.acting_models,
            .long_range_models = aimed.long_range_models,
            .casualty_rule = .any,
        });
        try found.append(arena, .{ .unit = other.id, .dice = dice });
    }
    return found.items;
}

pub fn isTemplate(slot: *const loadout.WeaponSlot) bool {
    return slot.weapon.range == .flamer_template or
        slot.weapon.rate_of_attack == .blast_template_plus;
}

pub fn loadoutOf(reader: *const Reader, id: ids.UnitId) loadout.Loadout {
    const unit = reader.unit(id);
    const model_count: u8 = @intCast(@min(unit.models.len, std.math.maxInt(u8)));
    return loadout.loadout(reader.profile(id), unit.upgrades, model_count);
}

const WeaponRange = struct {
    range: i32,
    range_long: i32,
    indirect: bool,
};

const Sight = struct {
    seen: bool = false,
    /// The nearer of the Ranges some seen target Model is within.
    nearest: ?enum { normal, long } = null,
};

/// What forbids the weapon whatever it is aimed at.
fn weaponRefusal(
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
) ?Rejection {
    if (slot.weapon.phase != .assault) return .weapon_wrong_phase;
    const unit = reader.unit(attacker);
    // 8.5.4 and Part 11, BURROWED.
    const barred = disengagePenalty(reader, attacker) or unit.statuses.burrowed;
    if (!unit.onBattlefield() or barred) return .not_eligible_now;
    if (slot.carriers == 0) return .not_eligible_now;
    var siege_weapon = false;
    for (slot.weapon.keywords) |keyword| {
        if (keyword == .siege_mode) siege_weapon = true;
    }
    if (siege_weapon and !unit.statuses.siege_mode) return .weapon_needs_siege_mode;
    if (!siege_weapon and unit.statuses.siege_mode) return .not_eligible_now;
    return null;
}

/// The Models that may still fire `slot`: a profile fires one Batch, and a Model fires one
/// weapon without SIDEARM (R-082).
fn unfiredModels(
    unit: *const Unit,
    carried: *const loadout.Loadout,
    slot: *const loadout.WeaponSlot,
) u32 {
    var models = slot.carriers;
    for (unit.weapons_fired) |name| {
        // A Unit's Combat weapon may share its name; it is not fired in this Action.
        if (std.mem.eql(u8, name, slot.weapon.name)) return 0;
        if (slot.sidearm) continue;
        for (carried.slots()) |other| {
            if (other.sidearm or other.weapon.phase != .assault) continue;
            if (std.mem.eql(u8, name, other.weapon.name)) models &= ~other.carriers;
        }
    }
    return models;
}

/// An enemy on the battlefield with a Combat Tag the weapon can hit. A missing Unit answers
/// like any other, so Reserves cannot be probed (ADR-0012).
fn targetable(
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    target: ids.UnitId,
) bool {
    const unit = reader.view.findUnit(target) orelse return false;
    if (!unit.onBattlefield() or unit.owner == reader.owner(attacker)) return false;
    return switch (slot.weapon.target) {
        .ground => reader.hasTag(target, .ground),
        .flying => reader.hasTag(target, .flying),
        .all => true,
    };
}

/// R-084: PINPOINT shoots into combat, never out of it. A passive of either side may allow both.
fn engagementRefusal(
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    stats: characteristics.WeaponStats,
    target: ids.UnitId,
) ?Rejection {
    const engaged = reader.engaged(attacker);
    if (engaged and keywords.has(stats.keywords, .bulky)) return .unit_engaged;
    const allowed = if (engaged)
        geometry.engagement.unitsEngaged(reader.loadBoard(), attacker, target)
    else
        !reader.engaged(target) or keywords.has(stats.keywords, .pinpoint);
    if (allowed) return null;
    var question: characteristics.Question = .{ .may_target = .{
        .attacker = attacker,
        .target = target,
        .weapon_name = slot.weapon.name,
    } };
    characteristics.ask(reader, attacker, &question);
    characteristics.ask(reader, target, &question);
    return if (question.may_target.allowed) null else .target_illegal;
}

/// The Models in Range of a target Model they see; INDIRECT FIRE needs no Line of Sight.
fn measure(
    reader: *const Reader,
    attacker: ids.UnitId,
    models: u32,
    target: ids.UnitId,
    reach: WeaponRange,
) Allocator.Error!Result {
    // `models` and the Long Range mask hold one bit per Model.
    assert(reader.unit(attacker).models.len <= limits.unit_model_count_max);
    const board = reader.loadBoard();
    var acting: std.ArrayList(Event.ModelRef) = .empty;
    var long_range: u32 = 0;
    var seen = false;
    for (board.bodies) |eye| {
        if (eye.unit != attacker or models >> @intCast(eye.model) & 1 == 0) continue;
        const sight = look(reader, board, eye, target, reach);
        if (sight.seen) seen = true;
        const nearest = sight.nearest orelse continue;
        try acting.append(reader.arena, .{ .unit = attacker, .model = eye.model });
        if (nearest == .long) long_range |= @as(u32, 1) << @intCast(eye.model);
    }
    if (acting.items.len == 0) {
        return .{ .refused = if (seen) .target_out_of_range else .target_not_visible };
    }
    return .{ .aimed = .{ .acting_models = acting.items, .long_range_models = long_range } };
}

fn look(
    reader: *const Reader,
    board: *const geometry.Board,
    eye: geometry.Body,
    target: ids.UnitId,
    reach: WeaponRange,
) Sight {
    var sight: Sight = .{};
    // Part 11, HIDDEN, holds for INDIRECT FIRE too.
    if (!reader.revealed(board, eye, target)) return sight;
    for (board.bodies) |body| {
        if (body.unit != target) continue;
        const visible = reach.indirect or
            geometry.line_of_sight.visible(board, eye.viewpoint(), body.viewpoint());
        if (!visible) continue;
        sight.seen = true;
        if (geometry.circlesWithin(eye.circle, body.circle, reach.range)) {
            sight.nearest = .normal;
            return sight;
        }
        if (geometry.circlesWithin(eye.circle, body.circle, reach.range_long)) {
            sight.nearest = .long;
        }
    }
    return sight;
}

/// R-058: with a spotter, its Model alone is the one Range and sight are measured from.
fn spot(
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    models: u32,
    target: ids.UnitId,
    spotter: Event.ModelRef,
) Allocator.Error!Result {
    var question: characteristics.Question = .{ .range_origin = .{
        .attacker = attacker,
        .weapon_name = slot.weapon.name,
    } };
    characteristics.ask(reader, attacker, &question);
    const distance = for (question.range_origin.spotters()) |allowed| {
        if (allowed.unit == spotter.unit) break allowed.distance;
    } else return .{ .refused = .target_illegal };
    // `models` holds one bit per Model, so its count fits the acting list.
    assert(reader.unit(attacker).models.len <= limits.unit_model_count_max);
    const board = reader.loadBoard();
    const eye = for (board.bodies) |body| {
        if (body.unit == spotter.unit and body.model == spotter.model) break body;
    } else return .{ .refused = .target_illegal };
    const reach: WeaponRange = .{ .range = distance, .range_long = distance, .indirect = false };
    const sight = look(reader, board, eye, target, reach);
    if (!sight.seen) return .{ .refused = .target_not_visible };
    if (sight.nearest == null) return .{ .refused = .target_out_of_range };
    // One entry for each Model firing, so that each rolls its dice.
    const acting = try reader.arena.alloc(Event.ModelRef, @popCount(models));
    @memset(acting, spotter);
    return .{ .aimed = .{ .acting_models = acting, .long_range_models = 0 } };
}
