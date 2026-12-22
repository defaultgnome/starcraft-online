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
const questions = @import("../rules/question.zig");
const asking = @import("../rules/ask.zig");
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
const template = @import("template.zig");
const Rejection = @import("../rejection.zig").Rejection;
const Unit = @import("../unit.zig").Unit;

const log = std.log.scoped(.attack);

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
    /// The attacker's Models that act against it: the only ones a Flamer Template may name.
    acting: []const ids.ModelIndex = &.{},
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
    /// What a target Model is judged against; null for a token that waives sight (Bombard).
    reach: ?WeaponRange = null,

    pub fn casualtyRule(held: Aim) casualties.Rule {
        // The attack sequence widens this to every Model of the attacker (FAQ).
        return if (held.unseen) .any else .{ .visible_to = held.acting_models };
    }
};

pub const Result = union(enum) {
    refused: Rejection,
    aimed: Aim,
};

/// `weapon` is a slot of the attacker's loadout. A Blast Template weapon is judged by its target
/// Unit; `aimModel` judges the Model the template is centred on.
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
    return aimAs(reader, attacker, weapon, target, spotter, .{});
}

/// The Batch a command asks for, with the Reaction it names (R-129).
pub fn aimUsing(
    reader: *const Reader,
    attack: Command.Attack,
) Allocator.Error!Result {
    const attacker = attack.unit;
    const weapon = attack.weapon;
    const target = attack.target;
    const spotter = attack.spotter;
    const ability = attack.uses orelse
        return aimAs(reader, attacker, weapon, target, spotter, .{});
    // ADR-0012: a Unit in Reserves answers like a missing one, before any ability is asked.
    const aimed_at = reader.view.findUnit(target) orelse return .{ .refused = .target_illegal };
    if (!aimed_at.onBattlefield()) return .{ .refused = .target_illegal };
    for (try grants.available(reader, attacker, weapon, target)) |grant| {
        if (grant.ability != ability) continue;
        const kept: questions.Kept = .{ .keywords = grant.keywords };
        var found = try aimAs(reader, attacker, weapon, target, spotter, kept);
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
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
    spotter: ?Event.ModelRef,
    kept: questions.Kept,
) Allocator.Error!Result {
    const carried = reader.loadout(attacker);
    if (weapon >= carried.count) return .{ .refused = .not_eligible_now };
    const slot = &carried.weapons[weapon];
    if (weaponRefusal(reader, attacker, &carried, slot)) |why| return .{ .refused = why };
    const models = unfiredModels(reader.unit(attacker), &carried, slot);
    if (models == 0) return .{ .refused = .weapon_already_fired };
    if (!targetable(reader, attacker, slot, target)) return .{ .refused = .target_illegal };
    const changes = kept.changes;
    var stats = try characteristics.weaponCarrying(reader, attacker, slot, target, changes);
    stats.keywords = try std.mem.concat(reader.arena, effect.WeaponKeyword, &.{
        stats.keywords,
        kept.keywords,
    });
    if (engagementRefusal(reader, attacker, slot, stats, target)) |why| {
        return .{ .refused = why };
    }
    if (spotter) |ref| return spot(reader, attacker, slot, models, target, ref);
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
    const token = try spotByToken(reader, attacker, slot, models, target) orelse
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
/// for a Flamer Template weapon. The view must load as a board and hold `unit`.
pub fn validTargets(
    reader: *const Reader,
    unit: ids.UnitId,
    weapon: u8,
) Allocator.Error![]const TargetOption {
    return validTargetsOf(reader, unit, weapon);
}

fn validTargetsOf(
    reader: *const Reader,
    unit: ids.UnitId,
    weapon: u8,
) Allocator.Error![]const TargetOption {
    const view = reader.view;
    const carried = reader.loadout(unit);
    if (weapon >= carried.count) return &.{};
    if (isFlamer(&carried.weapons[weapon])) return &.{};
    var found: std.ArrayList(TargetOption) = .empty;
    for (view.units) |other| {
        const route = try routeTo(reader, unit, weapon, other.id) orelse continue;
        const aimed = route.aimed;
        const spotter = route.spotter;
        var spec: sequence.AttackSpec = .{
            .attacker = unit,
            .weapon = carried.weapons[weapon].weapon.id,
            .target = other.id,
            .phase = .assault,
            .acting_models = aimed.acting_models,
            .long_range_models = aimed.long_range_models,
            .keywords = aimed.keywords,
            .casualty_rule = .any,
        };
        if (isBlast(&carried.weapons[weapon])) {
            spec = switch (try blastSpec(reader, spec, aimed, null, null, false)) {
                .refused => continue,
                .spec => |blast| blast,
            };
        }
        const dice = try sequence.attackDice(reader, spec);
        try found.append(reader.arena, .{
            .unit = other.id,
            .dice = dice,
            .spotter = spotter,
            .uses = aimed.granted_by,
            .acting = try modelsOfRefs(reader.arena, aimed.acting_models),
        });
    }
    return found.items;
}

pub fn modelsOfRefs(
    arena: Allocator,
    refs: []const Event.ModelRef,
) Allocator.Error![]const ids.ModelIndex {
    const models = try arena.alloc(ids.ModelIndex, refs.len);
    for (refs, models) |ref, *model| model.* = ref.model;
    return models;
}

const Route = struct {
    aimed: Aim,
    spotter: ?Event.ModelRef = null,
};

/// How `target` may be shot, free ways first: as the weapon is, through a spotter, and only
/// then with a Reaction.
fn routeTo(
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
) Allocator.Error!?Route {
    const plain = try aimAs(reader, attacker, weapon, target, null, .{});
    if (plain == .aimed) return .{ .aimed = plain.aimed };
    if (try spotterFor(reader, attacker, weapon, target)) |ref| {
        const spotted = try aimAs(reader, attacker, weapon, target, ref, .{});
        return .{ .aimed = spotted.aimed, .spotter = ref };
    }
    for (try grants.available(reader, attacker, weapon, target)) |grant| {
        const used = try aimUsing(reader, .{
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
    reader: *const Reader,
    attacker: ids.UnitId,
    weapon: u8,
    target: ids.UnitId,
) Allocator.Error!?Event.ModelRef {
    const slot = &reader.loadout(attacker).weapons[weapon];
    const origin = originOf(reader, attacker, slot);
    for (origin.spotters()) |allowed| {
        const spotting = reader.view.findUnit(allowed.unit) orelse continue;
        for (0..spotting.models.len) |model| {
            const ref: Event.ModelRef = .{ .unit = allowed.unit, .model = @intCast(model) };
            const result = try aimAs(reader, attacker, weapon, target, ref, .{});
            if (result == .aimed) return ref;
        }
    }
    return null;
}

pub fn isFlamer(slot: *const loadout.WeaponSlot) bool {
    return slot.weapon.range == .flamer_template;
}

pub fn isBlast(slot: *const loadout.WeaponSlot) bool {
    return slot.weapon.rate_of_attack == .blast_template_plus;
}

pub const WeaponRange = struct {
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
    carried: *const loadout.Loadout,
    slot: *const loadout.WeaponSlot,
) ?Rejection {
    if (slot.weapon.phase != .assault) return .weapon_wrong_phase;
    const unit = reader.unit(attacker);
    // 8.5.4 and Part 11, BURROWED.
    const barred = disengagePenalty(reader, attacker) or unit.statuses.burrowed;
    if (!unit.onBattlefield() or barred) return .not_eligible_now;
    if (slot.carriers == 0) return .not_eligible_now;
    if (carried.usableNow(slot)) return null;
    return if (carried.siege_mode) .not_eligible_now else .weapon_needs_siege_mode;
}

/// The Models that may still fire `slot`: a profile fires one Batch, and a Model fires one
/// weapon without SIDEARM (R-082).
pub fn unfiredModels(
    unit: *const Unit,
    carried: *const loadout.Loadout,
    slot: *const loadout.WeaponSlot,
) u32 {
    var models = slot.carriers;
    for (unit.weapons_fired) |id| {
        // A Unit's Combat weapon may share its id; it is not fired in this Action.
        if (id == slot.weapon.id) return 0;
        if (slot.sidearm) continue;
        for (carried.slots()) |other| {
            if (other.sidearm or other.weapon.phase != .assault) continue;
            if (id == other.weapon.id) models &= ~other.carriers;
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
    var question: questions.Question = .{ .may_target = .{
        .attacker = attacker,
        .target = target,
        .weapon = slot.weapon.id,
    } };
    asking.ask(reader, attacker, &question);
    asking.ask(reader, target, &question);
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
        const sight = look(reader, board, eye, target, reach, null);
        if (sight.seen) seen = true;
        const nearest = sight.nearest orelse continue;
        try acting.append(reader.arena, .{ .unit = attacker, .model = eye.model });
        if (nearest == .long) long_range |= @as(u32, 1) << @intCast(eye.model);
    }
    if (acting.items.len == 0) {
        return .{ .refused = if (seen) .target_out_of_range else .target_not_visible };
    }
    return .{ .aimed = .{
        .acting_models = acting.items,
        .long_range_models = long_range,
        .reach = reach,
    } };
}

/// With `only`, just that Model of `target` is looked at.
fn look(
    reader: *const Reader,
    board: *const geometry.Board,
    eye: geometry.Body,
    target: ids.UnitId,
    reach: WeaponRange,
    only: ?ids.ModelIndex,
) Sight {
    var sight: Sight = .{};
    // Part 11, HIDDEN, holds for INDIRECT FIRE too.
    if (!reader.revealed(board, eye, target)) return sight;
    for (board.bodies) |body| {
        if (body.unit != target) continue;
        if (only) |model| {
            if (body.model != model) continue;
        }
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
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
) questions.RangeOrigin {
    var question: questions.Question = .{ .range_origin = .{
        .attacker = attacker,
        .weapon = slot.weapon.id,
    } };
    asking.ask(reader, attacker, &question);
    return question.range_origin;
}

/// The weapon's Range ignored for a target close to an allowed token: every unfired Model acts.
fn spotByToken(
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    models: u32,
    target: ids.UnitId,
) Allocator.Error!?Result {
    const origin = originOf(reader, attacker, slot);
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
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    models: u32,
    target: ids.UnitId,
    spotter: Event.ModelRef,
) Allocator.Error!Result {
    const origin = originOf(reader, attacker, slot);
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
    const sight = look(reader, board, eye, target, reach, null);
    if (!sight.seen) return .{ .refused = .target_not_visible };
    if (sight.nearest == null) return .{ .refused = .target_out_of_range };
    // One entry for each Model firing, so that each rolls its dice.
    const acting = try reader.arena.alloc(Event.ModelRef, @popCount(models));
    @memset(acting, spotter);
    return .{ .aimed = .{
        .acting_models = acting,
        .long_range_models = 0,
        .reach = reach,
    } };
}

pub const BlastSpec = union(enum) {
    refused: Rejection,
    spec: sequence.AttackSpec,
};

/// `spec` with the Blast Template centred on a Model of its target (`aimModel`): the Units
/// under it besides the target are Spillover, one pool each. A Batch past the pools the sequence
/// holds drops the rest.
pub fn blastSpec(
    reader: *const Reader,
    spec: sequence.AttackSpec,
    found: Aim,
    wanted: ?ids.ModelIndex,
    /// Where the template is slid to on that Model's base (R-178); null centres it.
    slid: ?geometry.Point,
    /// The attack is being declared, not previewed: say when Units are dropped.
    declaring: bool,
) Allocator.Error!BlastSpec {
    const model = switch (aimModel(reader, found, spec.target, wanted)) {
        .refused => |why| return .{ .refused = why },
        .model => |model| model,
    };
    const carried = reader.loadout(spec.attacker.?);
    const slot = &carried.weapons[carried.slotOf(spec.weapon.?).?];
    const primary: Event.ModelRef = .{ .unit = spec.target, .model = model };
    const centre = template.placement(reader, primary, slid) orelse
        return .{ .refused = .template_misplaced };
    const under = try template.cover(reader, centre, .{ .weapon = .{
        .primary = primary,
        .target = slot.weapon.target,
    } });
    if (under.len == 0 or under[0].unit != spec.target) return .{ .refused = .target_illegal };
    var blast = spec;
    blast.template = .{};
    var split: std.ArrayList(sequence.AttackSpec.Split) = .empty;
    for (under, 0..) |covered, index| {
        if (index >= sequence.pool_count_max) {
            if (declaring) log.warn("{d} Units under a template, {d} resolved", .{
                under.len,
                sequence.pool_count_max,
            });
            break;
        }
        blast.template.?.covered[index] = covered.count;
        if (index == 0) continue;
        try split.append(reader.arena, .{
            .target = covered.unit,
            .acting_models = found.acting_models,
            .casualty_rule = found.casualtyRule(),
        });
    }
    blast.pools_for = split.items;
    return .{ .spec = blast };
}

/// `spec` with a Flamer Template for each of `flamers` (Models of the attacker): it starts at the
/// Model's base and points at the nearest Model of the Unit its pool strikes, which it must
/// reach (R-209). Dice are the Models under it: a Unit already a pool takes them, any other
/// Unit under it is Spillover, one pool each. A Batch past the pools the sequence holds drops
/// the rest.
pub fn flamerSpec(
    reader: *const Reader,
    spec: sequence.AttackSpec,
    flamers: []const ids.ModelIndex,
    /// The Model of the target the player aims at; null: the nearest to the flamer.
    wanted: ?ids.ModelIndex,
    /// One bit per Model of the attacker: at Long Range.
    long_range_models: u32,
    /// What each Spillover pool is given.
    spill_acting: []const Event.ModelRef,
    spill_rule: casualties.Rule,
    declaring: bool,
) Allocator.Error!BlastSpec {
    const carried = reader.loadout(spec.attacker.?);
    const slot = &carried.weapons[carried.slotOf(spec.weapon.?).?];
    const attacker = spec.attacker.?;
    const stats = try characteristics.weaponCarrying(reader, attacker, slot, spec.target, &.{});
    if (flamers.len > stats.flamer_models) return .{ .refused = .not_eligible_now };
    var flaming = spec;
    flaming.template = .{ .spill_from = @intCast(spec.pools_for.len + 1) };
    const held = &flaming.template.?;
    var split: std.ArrayList(sequence.AttackSpec.Split) = .empty;
    try split.appendSlice(reader.arena, spec.pools_for);
    for (flamers, 0..) |model, index| {
        if (std.mem.findScalar(ids.ModelIndex, flamers[0..index], model) != null) {
            return .{ .refused = .not_eligible_now };
        }
        const target = poolTargetOf(spec, model) orelse return .{ .refused = .target_illegal };
        held.flamer_models |= @as(u32, 1) << @intCast(model);
        const ref: Event.ModelRef = .{ .unit = spec.attacker.?, .model = model };
        const aimed = if (target == spec.target) wanted else null;
        const under = try flamerCover(reader, ref, target, aimed, slot.weapon.target) orelse
            return .{ .refused = .target_illegal };
        const far = model < limits.unit_model_count_max and
            long_range_models >> @intCast(model) & 1 == 1;
        for (under) |covered| {
            const pool = poolOf(spec, split.items, covered.unit) orelse blk: {
                if (split.items.len + 1 >= sequence.pool_count_max) {
                    if (declaring) log.warn("{d} Units under a template, {d} resolved", .{
                        under.len,
                        sequence.pool_count_max,
                    });
                    continue;
                }
                try split.append(reader.arena, .{
                    .target = covered.unit,
                    .acting_models = spill_acting,
                    .casualty_rule = spill_rule,
                });
                break :blk split.items.len;
            };
            held.covered[pool] +|= covered.count;
            if (far) held.covered_far[pool] +|= covered.count;
        }
    }
    flaming.pools_for = split.items;
    return .{ .spec = flaming };
}

/// The Unit the pool `model` acts in strikes; null when it is in none.
pub fn poolTargetOf(spec: sequence.AttackSpec, model: ids.ModelIndex) ?ids.UnitId {
    if (actsIn(spec.acting_models, model)) return spec.target;
    for (spec.pools_for) |pool| {
        if (actsIn(pool.acting_models, model)) return pool.target;
    }
    return null;
}

fn actsIn(acting: []const Event.ModelRef, model: ids.ModelIndex) bool {
    for (acting) |ref| if (ref.model == model) return true;
    return false;
}

/// The pool striking `unit`: 0 is the target, then `split`'s in order; null for none.
fn poolOf(
    spec: sequence.AttackSpec,
    split: []const sequence.AttackSpec.Split,
    unit: ids.UnitId,
) ?usize {
    if (unit == spec.target) return 0;
    for (split, 1..) |pool, index| if (pool.target == unit) return index;
    return null;
}

/// What the Flamer Template of `model` lies over, aimed at the nearest Model of `target`; null
/// when it does not reach that Model.
fn flamerCover(
    reader: *const Reader,
    model: Event.ModelRef,
    target: ids.UnitId,
    wanted: ?ids.ModelIndex,
    reaches: @TypeOf(@as(loadout.WeaponSlot, undefined).weapon.target),
) Allocator.Error!?[]const template.Covered {
    const board = reader.loadBoard();
    const own = for (board.bodies) |body| {
        if (body.unit == model.unit and body.model == model.model) break body.circle;
    } else return null;
    var at: ?geometry.Point = null;
    var nearest: i64 = std.math.maxInt(i64);
    for (board.bodies) |body| {
        if (body.unit != target) continue;
        if (wanted) |chosen| {
            if (body.model != chosen) continue;
        }
        const dx: i64 = @as(i64, body.circle.centre.x) - own.centre.x;
        const dy: i64 = @as(i64, body.circle.centre.y) - own.centre.y;
        if (dx * dx + dy * dy >= nearest) continue;
        nearest = dx * dx + dy * dy;
        at = body.circle.centre;
    }
    if (!reader.modelVisible(model, target)) return null;
    const quad = template.flamer(own, at orelse return null) orelse return null;
    const aimed = nearestModel(board, target, at.?);
    const under = try template.coverShape(reader, .{ .flamer = quad }, .{ .weapon = .{
        .primary = .{ .unit = target, .model = aimed },
        .target = reaches,
        .from = model,
    } });
    // The aimed Model itself must be under it, seen and not blocked.
    if (under.len == 0 or under[0].unit != target) return null;
    if (under[0].models >> @intCast(aimed) & 1 == 0) return null;
    return under;
}

fn nearestModel(board: *const geometry.Board, unit: ids.UnitId, at: geometry.Point) ids.ModelIndex {
    for (board.bodies) |body| {
        if (body.unit == unit and body.circle.centre.x == at.x and body.circle.centre.y == at.y) {
            return body.model;
        }
    }
    unreachable;
}

pub const ModelAim = union(enum) {
    refused: Rejection,
    model: ids.ModelIndex,
};

/// The Model of `target` a Blast Template is centred on: `wanted` if an acting Model sees it in
/// Range, else (null) the first that one does. A token's aim has no Range to judge by.
pub fn aimModel(
    reader: *const Reader,
    found: Aim,
    target: ids.UnitId,
    wanted: ?ids.ModelIndex,
) ModelAim {
    const count: ids.ModelIndex = @intCast(reader.unit(target).models.len);
    if (wanted) |model| {
        if (model >= count) return .{ .refused = .target_illegal };
        return switch (modelSight(reader, found, target, model)) {
            .seen_in_range => .{ .model = model },
            .seen => .{ .refused = .target_out_of_range },
            .unseen => .{ .refused = .target_not_visible },
        };
    }
    for (0..count) |model| {
        const index: ids.ModelIndex = @intCast(model);
        if (modelSight(reader, found, target, index) == .seen_in_range) return .{ .model = index };
    }
    return .{ .refused = .target_not_visible };
}

fn modelSight(
    reader: *const Reader,
    found: Aim,
    target: ids.UnitId,
    model: ids.ModelIndex,
) enum { seen_in_range, seen, unseen } {
    const reach = found.reach orelse return .seen_in_range;
    const board = reader.loadBoard();
    var seen = false;
    for (found.acting_models) |actor| {
        for (board.bodies) |eye| {
            if (eye.unit != actor.unit or eye.model != actor.model) continue;
            const sight = look(reader, board, eye, target, reach, model);
            if (sight.nearest != null) return .seen_in_range;
            seen = seen or sight.seen;
        }
    }
    return if (seen) .seen else .unseen;
}

test {
    _ = @import("targeting_test.zig");
}
