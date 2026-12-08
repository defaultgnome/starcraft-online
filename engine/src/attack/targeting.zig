//! What a weapon may be aimed at (rules 8.7.3). Runs in the browser too: no State, no dice.
//! The attacker id names a Unit of the view; target and spotter come from a player and are
//! checked here.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const data = @import("data");
const abilities = @import("../abilities.zig");
const casualties = @import("casualties.zig");
const effect = @import("../effect.zig");
const grants = @import("targeting_grants.zig");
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
const Command = @import("../command.zig").Command;
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("../query/Scratch.zig");
const Rejection = @import("../rejection.zig").Rejection;
const Unit = @import("../unit.zig").Unit;

/// The view measures in 1/100 inch.
const hundredths_per_inch = 100;

pub const TargetOption = struct {
    unit: ids.UnitId,
    /// Attack dice the Batch would roll.
    dice: u16,
    /// The spotter Model the command must name; null needs none.
    spotter: ?Event.ModelRef = null,
    /// The Reaction the command must name, which makes the target legal; null needs none.
    uses: ?data.AbilityId = null,
};

/// Who contributes dice to a legal Batch.
pub const Aim = struct {
    acting_models: []const Event.ModelRef,
    /// One bit per acting Model's index: at Long Range.
    long_range_models: u32,
    /// Aimed by a token, with no Line of Sight (Bombard): any Model may die.
    unseen: bool = false,
    /// The Reaction the Batch uses as it is declared, and what it gives the weapon.
    granted_by: ?data.AbilityId = null,
    keywords: []const effect.WeaponKeyword = &.{},

    pub fn casualtyRule(held: Aim) casualties.Rule {
        // The attack sequence widens this to every Model of the attacker (FAQ).
        return if (held.unseen) .any else .{ .visible_to = held.acting_models };
    }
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
    return aimAs(abilities.ability, reader, attacker, weapon, target, spotter, .{});
}

/// The Batch a command asks for, with the Reaction it names (R-129). The abilities' code comes
/// from `lookup`, so tests can supply their own.
pub fn aimUsing(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attack: Command.Attack,
) Allocator.Error!Result {
    const attacker = attack.unit;
    const weapon = attack.weapon;
    const target = attack.target;
    const spotter = attack.spotter;
    const ability = attack.uses orelse
        return aimAs(lookup, reader, attacker, weapon, target, spotter, .{});
    // ADR-0012: a Unit in Reserves answers like a missing one, before any ability is asked.
    const aimed_at = reader.view.findUnit(target) orelse return .{ .refused = .target_illegal };
    if (!aimed_at.onBattlefield()) return .{ .refused = .target_illegal };
    for (try grants.available(lookup, reader, attacker, weapon, target)) |grant| {
        if (grant.ability != ability) continue;
        const kept: characteristics.Kept = .{ .keywords = grant.keywords };
        var found = try aimAs(lookup, reader, attacker, weapon, target, spotter, kept);
        if (found == .aimed) {
            found.aimed.granted_by = ability;
            found.aimed.keywords = grant.keywords;
        }
        return found;
    }
    return .{ .refused = .not_eligible_now };
}

/// The weapon as it is, with what `kept` already gave this attack.
pub fn aimAs(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
    spotter: ?Event.ModelRef,
    kept: characteristics.Kept,
) Allocator.Error!Result {
    const carried = loadoutOf(reader, attacker);
    if (weapon >= carried.count) return .{ .refused = .not_eligible_now };
    const slot = &carried.weapons[weapon];
    if (weaponRefusal(reader, attacker, slot)) |why| return .{ .refused = why };
    const models = unfiredModels(reader.unit(attacker), &carried, slot);
    if (models == 0) return .{ .refused = .weapon_already_fired };
    if (!targetable(reader, attacker, slot, target)) return .{ .refused = .target_illegal };
    const changes = kept.changes;
    var stats = try characteristics.weaponCarrying(lookup, reader, attacker, slot, target, changes);
    stats.keywords = try std.mem.concat(reader.arena, effect.WeaponKeyword, &.{
        stats.keywords,
        kept.keywords,
    });
    if (engagementRefusal(lookup, reader, attacker, slot, stats, target)) |why| {
        return .{ .refused = why };
    }
    if (spotter) |ref| return spot(lookup, reader, attacker, slot, models, target, ref);
    const inches = stats.range orelse return .{ .refused = switch (slot.weapon.range) {
        .flamer_template => .template_not_supported,
        .engagement, .inches => .weapon_wrong_phase,
    } };
    const range = @as(i32, inches) * hundredths_per_inch;
    const measured = try measure(reader, attacker, models, target, .{
        .range = range,
        .range_long = @max(range, longRange(stats)),
        .indirect = keywords.has(stats.keywords, .indirect_fire),
    });
    const token = try spotByToken(lookup, reader, attacker, slot, models, target) orelse
        return measured;
    if (measured != .aimed) return token;
    // The token also frees the casualties of a target the weapon reaches by itself.
    const fewer = token.aimed.acting_models.len < measured.aimed.acting_models.len;
    return if (fewer) measured else token;
}

/// LONG RANGE (X) in 1/100 inch, the highest of those held; 0 where it is denied or absent.
fn longRange(stats: characteristics.WeaponStats) i32 {
    if (stats.long_range_denied) return 0;
    var inches: i32 = 0;
    for (stats.keywords) |keyword| {
        if (keyword == .long_range_inches) inches = @max(inches, keyword.long_range_inches);
    }
    return inches * hundredths_per_inch;
}

/// The Units `unit`'s weapon may be aimed at, through a spotter where nothing else reaches; none
/// for a template weapon. The view must load as a board and hold `unit`.
pub fn validTargets(
    reader: *const Reader,
    unit: ids.UnitId,
    weapon: u8,
) Allocator.Error![]const TargetOption {
    return validTargetsOf(abilities.ability, reader, unit, weapon);
}

/// `validTargets` with the abilities' code from `lookup`, so tests can supply their own, and the
/// Board built in `arena`.
pub fn validTargetsWith(
    comptime lookup: abilities.Lookup,
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
    weapon: u8,
) Allocator.Error![]const TargetOption {
    var scratch: Scratch = .{ .arena = arena };
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = try validTargetsOf(lookup, &reader, unit, weapon);
    try scratch.check();
    return found;
}

fn validTargetsOf(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    unit: ids.UnitId,
    weapon: u8,
) Allocator.Error![]const TargetOption {
    const view = reader.view;
    const carried = loadoutOf(reader, unit);
    if (weapon >= carried.count) return &.{};
    if (isTemplate(&carried.weapons[weapon])) return &.{};
    var found: std.ArrayList(TargetOption) = .empty;
    for (view.units) |other| {
        const route = try routeTo(lookup, reader, unit, weapon, other.id) orelse continue;
        const aimed = route.aimed;
        const spotter = route.spotter;
        const dice = try sequence.attackDice(reader, .{
            .attacker = unit,
            .weapon = carried.weapons[weapon].weapon.name,
            .target = other.id,
            .phase = .assault,
            .acting_models = aimed.acting_models,
            .long_range_models = aimed.long_range_models,
            .keywords = aimed.keywords,
            .casualty_rule = .any,
        });
        try found.append(reader.arena, .{
            .unit = other.id,
            .dice = dice,
            .spotter = spotter,
            .uses = aimed.granted_by,
        });
    }
    return found.items;
}

const Route = struct {
    aimed: Aim,
    spotter: ?Event.ModelRef = null,
};

/// How `target` may be shot, free ways first: as the weapon is, through a spotter, and only
/// then with a Reaction.
fn routeTo(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
) Allocator.Error!?Route {
    const plain = try aimAs(lookup, reader, attacker, weapon, target, null, .{});
    if (plain == .aimed) return .{ .aimed = plain.aimed };
    if (try spotterFor(lookup, reader, attacker, weapon, target)) |ref| {
        const spotted = try aimAs(lookup, reader, attacker, weapon, target, ref, .{});
        return .{ .aimed = spotted.aimed, .spotter = ref };
    }
    for (try grants.available(lookup, reader, attacker, weapon, target)) |grant| {
        const used = try aimUsing(lookup, reader, .{
            .unit = attacker,
            .weapon = weapon,
            .target = target,
            .uses = grant.ability,
        });
        if (used == .aimed) return .{ .aimed = used.aimed };
    }
    return null;
}

/// The first spotter Model that reaches `target`, by the order abilities allow them.
fn spotterFor(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
) Allocator.Error!?Event.ModelRef {
    const slot = &loadoutOf(reader, attacker).weapons[weapon];
    const origin = originOf(lookup, reader, attacker, slot);
    for (origin.spotters()) |allowed| {
        const spotting = reader.view.findUnit(allowed.unit) orelse continue;
        for (0..spotting.models.len) |model| {
            const ref: Event.ModelRef = .{ .unit = allowed.unit, .model = @intCast(model) };
            const result = try aimAs(lookup, reader, attacker, weapon, target, ref, .{});
            if (result == .aimed) return ref;
        }
    }
    return null;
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
    comptime lookup: abilities.Lookup,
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
    var question: characteristics.Question = .{ .may_target = .{
        .attacker = attacker,
        .target = target,
        .weapon_name = slot.weapon.name,
    } };
    characteristics.askWith(lookup, reader, attacker, &question);
    characteristics.askWith(lookup, reader, target, &question);
    // A restriction wins over every permission (Point Blank).
    if (question.may_target.forbidden) return .target_illegal;
    return if (allowed or question.may_target.allowed) null else .target_illegal;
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

fn originOf(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
) characteristics.RangeOrigin {
    var question: characteristics.Question = .{ .range_origin = .{
        .attacker = attacker,
        .weapon_name = slot.weapon.name,
    } };
    characteristics.askWith(lookup, reader, attacker, &question);
    return question.range_origin;
}

/// The weapon's Range ignored for a target close to an allowed token: every unfired Model acts.
fn spotByToken(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    models: u32,
    target: ids.UnitId,
) Allocator.Error!?Result {
    const origin = originOf(lookup, reader, attacker, slot);
    const near = for (origin.tokenSpotters()) |allowed| {
        if (reader.tokenWithin(target, allowed.token, allowed.distance)) break true;
    } else false;
    if (!near) return null;
    const board = reader.loadBoard();
    var acting: std.ArrayList(Event.ModelRef) = .empty;
    for (board.bodies) |eye| {
        if (eye.unit != attacker or models >> @intCast(eye.model) & 1 == 0) continue;
        if (!origin.ignores_hidden and !reader.revealed(board, eye, target)) continue;
        const ref: Event.ModelRef = .{ .unit = attacker, .model = eye.model };
        if (!origin.line_of_sight_waived and !reader.modelVisible(ref, target)) continue;
        try acting.append(reader.arena, ref);
    }
    if (acting.items.len == 0) return null;
    return .{ .aimed = .{
        .acting_models = acting.items,
        .long_range_models = 0,
        .unseen = origin.line_of_sight_waived,
    } };
}

/// R-058: with a spotter, its Model alone is the one Range and sight are measured from.
fn spot(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    models: u32,
    target: ids.UnitId,
    spotter: Event.ModelRef,
) Allocator.Error!Result {
    const origin = originOf(lookup, reader, attacker, slot);
    const distance = for (origin.spotters()) |allowed| {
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

test {
    _ = @import("targeting_test.zig");
}
