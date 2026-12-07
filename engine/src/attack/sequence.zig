//! The attack sequence from Attack Pool to Total Damage (rules 8.7.4), one Batch at a time.
//!
//! `start` only puts the attack on the Resolution stack, so a caller may offer `attack_declared`
//! Reactions (unless `isInstant`) on top of it. Every roll to hit comes first; then each pool in
//! turn: `armour_roll` Reactions, Armour and Evade, `damage_total` Reactions, casualties.

const std = @import("std");
const assert = std.debug.assert;
const characteristics = @import("../rules/characteristics.zig");
const content = @import("../content.zig");
const dice = @import("../dice.zig");
const limits = @import("../geometry.zig").limits;
const evade = @import("evade.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const keywords = @import("keywords.zig");
const loadout = @import("../rules/loadout.zig");
const reactions = @import("../reactions.zig");
const casualties = @import("casualties.zig");
const reader_file = @import("../abilities/reader.zig");
const Event = @import("../event.zig").Event;
const DicePurpose = @import("../event.zig").DicePurpose;
const Exec = @import("../exec.zig").Exec;
const Reader = reader_file.Reader;
const Resolution = @import("../resolution.zig").Resolution;

const log = std.log.scoped(.attack);
const Weapon = content.Weapon;
const WeaponPhase = @FieldType(Weapon, "phase");

/// Hard limit: pools of one Batch, as many as a command names targets.
pub const pool_count_max = 8;
/// Soft limit: dice of one pool's roll to hit (`rollD6` and `attack_pools` count in a `u8`).
/// Dice past it are not rolled, Long Range ones first.
pub const hit_dice_count_max = std.math.maxInt(u8);

pub const AttackSpec = struct {
    /// Null only for HITS with no Unit behind them.
    attacker: ?ids.UnitId,
    /// The weapon's printed name, not its slot: an upgrade lost with its Model moves later
    /// slots down. Unread for IMPACT and HITS.
    weapon: []const u8,
    target: ids.UnitId,
    phase: WeaponPhase,
    /// Models in Range with a Visible target Model, or the spotter (R-058).
    acting_models: []const Event.ModelRef,
    /// One bit per acting Model's index: at Long Range.
    long_range_models: u32,
    /// Close combat: the other Units the Batch is split between, in the order PRECISION and
    /// CRITICAL HIT reach them (R-068).
    pools_for: []const Split = &.{},
    /// The pool the one Surge Die goes to: 0 is `target`, then `pools_for` (rules 8.8.1).
    surge_pool: u8 = 0,
    /// IMPACT (X) Y and HITS X (Y) start at the Armour Roll.
    impact: ?Impact = null,
    hits: ?Hits = null,
    casualty_rule: casualties.Rule,

    pub const Split = struct {
        target: ids.UnitId,
        acting_models: []const Event.ModelRef,
        casualty_rule: casualties.Rule,
    };

    pub const Impact = struct {
        /// The Impact Dice the charger allocated to this target.
        dice: u8,
        target_number: u8,
    };

    pub const Hits = struct {
        count: u8,
        damage: u8,
    };
};

pub const AttackResolution = struct {
    spec: AttackSpec,
    stage: Stage = .hit,
    pool: u8 = 0,
    pools: [pool_count_max]Pool = @splat(.{}),
    /// Reactions add or remove Attack Dice before the roll.
    dice_added: i16 = 0,
    /// Reactions to `damage_total` take this from the Total Damage of the pool being resolved.
    damage_reduced: u16 = 0,

    pub const Stage = enum { hit, announce, armour, damage };

    pub const Pool = struct {
        armour: u8 = 0,
        damage: u8 = 0,
        damage_per_die: u8 = 0,
        anti_evade: u8 = 0,
        /// Dice Surge and CRITICAL HIT moved, and the DODGE already taken off them.
        bypassed: u8 = 0,
        dodge: u8 = 0,
        concentrated_fire: ?u8 = null,
        instant: bool = false,
        indirect_fire: bool = false,
    };
};

pub fn start(exec: *Exec, spec: AttackSpec) Exec.Error!void {
    assert(spec.pools_for.len < pool_count_max);
    assert(spec.surge_pool <= spec.pools_for.len);
    var kept = spec;
    kept.acting_models = try exec.arena.dupe(Event.ModelRef, spec.acting_models);
    kept.casualty_rule = try keepRule(exec, spec.casualty_rule);
    const split = try exec.arena.dupe(AttackSpec.Split, spec.pools_for);
    for (split) |*pool| {
        pool.acting_models = try exec.arena.dupe(Event.ModelRef, pool.acting_models);
        pool.casualty_rule = try keepRule(exec, pool.casualty_rule);
    }
    kept.pools_for = split;
    try exec.pushResolution(.{ .attack = .{ .spec = kept } });
}

/// INSTANT against the primary target: no `attack_declared` Reaction answers.
pub fn isInstant(reader: *const Reader, spec: AttackSpec) Exec.Error!bool {
    if (spec.impact != null or spec.hits != null) return false;
    const slot = slotOf(reader, spec) orelse return false;
    const stats = try characteristics.weapon(reader, spec.attacker.?, &slot, spec.target);
    return keywords.has(stats.keywords, .instant);
}

/// The Attack Dice the primary pool of a weapon's attack would roll now, for previews.
pub fn attackDice(reader: *const Reader, spec: AttackSpec) Exec.Error!u16 {
    const slot = slotOf(reader, spec) orelse return 0;
    const stats = try characteristics.weapon(reader, spec.attacker.?, &slot, spec.target);
    var rolled = hitDice(reader, &spec, 0, stats);
    changeDice(&rolled, targetKeywordsOf(reader, spec.attacker, spec.target).attack_dice);
    return @min(rolled.normal +| rolled.long_range, hit_dice_count_max);
}

pub fn @"resume"(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    switch (resolution.stage) {
        .hit => {
            // A Reaction may have destroyed the attacker, or the weapon's Specialist, before
            // the roll.
            if (resolution.spec.hits == null and resolution.spec.impact == null) {
                const reader = readerOf(exec);
                if (!reader.onBattlefield(resolution.spec.attacker.?)) return;
                if (slotOf(&reader, resolution.spec) == null) return;
            }
            try rollToHit(exec, resolution);
            try announce(exec, resolution);
        },
        .announce => try announce(exec, resolution),
        .armour => {
            try rollArmourAndEvade(exec, resolution);
            try offerDamage(exec, resolution);
        },
        .damage => try applyDamage(exec, resolution),
    }
}

/// Changes the Attack Dice of the attack waiting on this Reaction, before it rolls.
pub fn addAttackDice(exec: *Exec, amount: i8) Exec.Error!void {
    const waiting = try waitingAttack(exec);
    assert(waiting.stage == .hit);
    waiting.dice_added +|= amount;
}

/// Takes from the Total Damage of the attack waiting on this Reaction.
pub fn reducePendingDamage(exec: *Exec, amount: u16) Exec.Error!void {
    const waiting = try waitingAttack(exec);
    waiting.damage_reduced +|= amount;
}

/// What casualty removal gets for the pool being resolved: the Damage Marker plus the new
/// Damage, less reductions. Null when no Model is left to see the target from.
pub fn casualtySpec(
    reader: *const Reader,
    resolution: *const AttackResolution,
) Exec.Error!?casualties.CasualtySpec {
    const pool = resolution.pools[resolution.pool];
    const target = targetOf(&resolution.spec, resolution.pool);
    const rule = try removalRule(reader, resolution) orelse return null;
    const new_damage = @as(u16, pool.damage) * pool.damage_per_die;
    const total = reader.unit(target).damage +| new_damage;
    return .{
        .unit = target,
        .total_damage = total -| resolution.damage_reduced,
        .rule = rule,
        .removable_max = pool.concentrated_fire,
        .attacker = resolution.spec.attacker,
        .instant = pool.instant,
    };
}

/// How much of the keywords the Batch's pools share is spent.
const Spent = struct {
    precision: u8 = 0,
    critical: u8 = 0,
};

const HitDice = struct {
    normal: u16 = 0,
    long_range: u16 = 0,
};

const Roll = struct {
    purpose: DicePurpose,
    target_number: u8,
};

fn rollToHit(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    if (resolution.spec.hits) |hits| {
        resolution.pools[0] = .{ .armour = hits.count, .damage_per_die = hits.damage };
        return;
    }
    if (resolution.spec.impact) |impact| return rollImpact(exec, resolution, impact);
    var spent: Spent = .{};
    for (0..resolution.spec.pools_for.len + 1) |index| {
        try rollPool(exec, resolution, @intCast(index), &spent);
    }
}

fn rollImpact(
    exec: *Exec,
    resolution: *AttackResolution,
    impact: AttackSpec.Impact,
) Exec.Error!void {
    // Part 11: a HIDDEN Unit is immune to IMPACT.
    if (readerOf(exec).hasStatus(resolution.spec.target, .hidden)) return;
    const player = readerOf(exec).owner(resolution.spec.attacker.?);
    const hit = try rollPassing(exec, impact.dice, player, .{
        .purpose = .impact,
        .target_number = impact.target_number,
    });
    resolution.pools[0] = .{ .armour = hit, .damage_per_die = 1 };
    try emitPools(exec, .hit, impact.dice, resolution.pools[0]);
}

/// One pool's roll to hit, PRECISION, then Surge and CRITICAL HIT (steps 1 and 2).
fn rollPool(
    exec: *Exec,
    resolution: *AttackResolution,
    index: u8,
    spent: *Spent,
) Exec.Error!void {
    const spec = &resolution.spec;
    const reader = readerOf(exec);
    const target = targetOf(spec, index);
    const slot = slotOf(&reader, spec.*).?;
    const stats = try characteristics.weapon(&reader, spec.attacker.?, &slot, target);
    const against = targetKeywordsOf(&reader, spec.attacker, target);
    var rolled = hitDice(&reader, spec, index, stats);
    const added: i16 = if (index == 0) resolution.dice_added else 0;
    changeDice(&rolled, added +| against.attack_dice);
    const player = reader.owner(spec.attacker.?);
    const total = try rollHits(exec, player, rolled, stats);
    const precision = keywords.value(stats.keywords, .precision) orelse 0;
    const precise = @min(precision -| spent.precision, total.rolled - total.hit);
    spent.precision += precise;
    const pool = &resolution.pools[index];
    pool.* = .{
        .armour = total.hit + precise,
        .damage_per_die = keywords.damagePerDie(
            stats.keywords,
            slot.weapon.damage,
            stats.damage,
            reader.profile(target).combat_tags,
        ),
        .anti_evade = keywords.value(stats.keywords, .anti_evade) orelse 0,
        .concentrated_fire = keywords.value(stats.keywords, .concentrated_fire),
        .instant = keywords.has(stats.keywords, .instant),
        .indirect_fire = keywords.has(stats.keywords, .indirect_fire),
    };
    try emitPools(exec, .hit, total.rolled, pool.*);
    var surge: u8 = 0;
    if (index == spec.surge_pool) surge = try rollSurge(exec, &slot.weapon, target, player);
    const critical = (keywords.value(stats.keywords, .critical_hit) orelse 0) -| spent.critical;
    const moved = keywords.bypass(pool.armour, surge, critical, against.dodge);
    spent.critical += moved.critical_used;
    pool.armour -= moved.moved;
    pool.damage += moved.moved;
    pool.bypassed = moved.moved;
    pool.dodge = against.dodge;
    try emitPools(exec, .surge, 0, pool.*);
}

/// DESIGNER'S NOTE p62: dice with different modifiers are rolled separately.
fn rollHits(
    exec: *Exec,
    player: ids.PlayerId,
    dice_held: HitDice,
    stats: characteristics.WeaponStats,
) Exec.Error!struct { rolled: u8, hit: u8 } {
    const wanted = @as(u32, dice_held.normal) + dice_held.long_range;
    if (wanted > hit_dice_count_max) {
        log.warn("{d} Attack Dice, only {d} rolled", .{ wanted, hit_dice_count_max });
    }
    const normal: u8 = @intCast(@min(dice_held.normal, hit_dice_count_max));
    const long: u8 = @intCast(@min(dice_held.long_range, hit_dice_count_max - normal));
    var passed = try rollPassing(exec, normal, player, .{
        .purpose = .hit,
        .target_number = stats.hit,
    });
    passed += try rollPassing(exec, long, player, .{
        .purpose = .long_range_hit,
        .target_number = characteristics.clampTargetNumber(stats.hit_unclamped + 1),
    });
    return .{ .rolled = normal + long, .hit = passed };
}

/// RoA of every acting Model, with BURST FIRE and LOCKED IN, split by Long Range.
fn hitDice(
    reader: *const Reader,
    spec: *const AttackSpec,
    index: u8,
    stats: characteristics.WeaponStats,
) HitDice {
    const target = targetOf(spec, index);
    const ranged = spec.phase == .assault;
    var rolled: HitDice = .{};
    for (actorsOf(spec, index)) |actor| {
        var rate: u16 = stats.rate_of_attack;
        if (ranged) {
            if (reader.hasStatus(target, .stationary)) {
                rate += keywords.value(stats.keywords, .locked_in) orelse 0;
            }
            if (keywords.burstFire(stats.keywords)) |burst| {
                const distance = @as(i32, burst.range_inches) * 100;
                if (modelWithin(reader, actor, target, distance)) rate += burst.rate_of_attack;
            }
        }
        const far = ranged and actor.model < limits.unit_model_count_max and
            spec.long_range_models >> @intCast(actor.model) & 1 == 1;
        if (far) rolled.long_range +|= rate else rolled.normal +|= rate;
    }
    return rolled;
}

/// R-083: dice removed before rolling are the Long Range ones first.
fn changeDice(rolled: *HitDice, amount: i16) void {
    if (amount >= 0) {
        rolled.normal +|= @intCast(amount);
        return;
    }
    const removed: u16 = @intCast(-@as(i32, amount));
    const from_long = @min(removed, rolled.long_range);
    rolled.long_range -= from_long;
    rolled.normal -|= removed - from_long;
}

/// The dice the Surge Die moves: 0 without one or when no Surge tag matches the target.
fn rollSurge(
    exec: *Exec,
    weapon: *const Weapon,
    target: ids.UnitId,
    player: ids.PlayerId,
) Exec.Error!u8 {
    const die = weapon.surge_dice orelse return 0;
    // A template Surge needs the template, and template weapons are refused.
    if (die == .blast_template) return 0;
    const face = (try exec.rollD6(1, player, .surge, null))[0];
    const reader = readerOf(exec);
    for (weapon.surge_tags) |tag| {
        if (!reader.hasTag(target, tag)) continue;
        return switch (die) {
            .d3 => dice.d3(face),
            .d3_plus_1 => dice.d3(face) + 1,
            .d6 => face,
            .blast_template => unreachable,
        };
    }
    return 0;
}

/// Opens the next pool that has dice and a target left: `armour_roll` Reactions, then its rolls.
fn announce(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    for (resolution.pool..resolution.spec.pools_for.len + 1) |index| {
        const pool = resolution.pools[index];
        const target = targetOf(&resolution.spec, @intCast(index));
        const empty = @as(u16, pool.armour) + pool.damage == 0;
        if (empty or !readerOf(exec).onBattlefield(target)) {
            // A reduction was for this pool and goes with it.
            resolution.damage_reduced = 0;
            continue;
        }
        resolution.pool = @intCast(index);
        resolution.stage = .armour;
        try exec.pushResolution(.{ .attack = resolution.* });
        // R-087: dice that went past it are still part of the Armour Roll to react to.
        if ((pool.armour > 0 or pool.bypassed > 0) and !pool.instant) {
            try reactions.offer(exec, .{ .armour_roll = .{
                .unit = target,
                .attacker = resolution.spec.attacker,
                .amount = pool.armour,
            } });
        }
        return;
    }
}

/// Armour Rolls with TOUGH, then the Evade Roll (steps 3 and 4).
fn rollArmourAndEvade(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    const spec = &resolution.spec;
    const reader = readerOf(exec);
    const target = targetOf(spec, resolution.pool);
    const pool = &resolution.pools[resolution.pool];
    const player = reader.owner(target);
    try returnDodged(exec, pool, targetKeywordsOf(&reader, spec.attacker, target).dodge);
    if (pool.armour > 0) {
        const saved = try rollPassing(exec, pool.armour, player, .{
            .purpose = .armour,
            .target_number = characteristics.armour(&reader, target),
        });
        const tough = targetKeywordsOf(&reader, spec.attacker, target).tough;
        pool.damage += (pool.armour - saved) -| tough;
        pool.armour = 0;
        try emitPools(exec, .armour, 0, pool.*);
    }
    if (pool.damage == 0) return;
    const target_number = characteristics.evadeAgainst(&reader, target, pool.anti_evade) orelse
        return;
    const allowed = evade.granted(&reader, .{
        .attacker = spec.attacker,
        .target = target,
        .ranged = spec.phase == .assault and spec.impact == null and spec.hits == null,
        .indirect_fire = pool.indirect_fire,
        .acting_models = actorsOf(spec, resolution.pool),
    });
    if (!allowed) return;
    pool.damage -= try rollPassing(exec, pool.damage, player, .{
        .purpose = .evade,
        .target_number = target_number,
    });
    try emitPools(exec, .evade, 0, pool.*);
}

/// DODGE gained since Surge was resolved takes dice back into the Armour Pool (R-087).
fn returnDodged(exec: *Exec, pool: *AttackResolution.Pool, dodge: u8) Exec.Error!void {
    const returned = @min(dodge -| pool.dodge, pool.bypassed);
    if (returned == 0) return;
    pool.bypassed -= returned;
    pool.damage -= returned;
    pool.armour += returned;
    try emitPools(exec, .surge, 0, pool.*);
}

fn offerDamage(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    const pool = resolution.pools[resolution.pool];
    try emitPools(exec, .damage, 0, pool);
    resolution.stage = .damage;
    try exec.pushResolution(.{ .attack = resolution.* });
    const amount = @as(u16, pool.damage) * pool.damage_per_die;
    if (amount == 0 or pool.instant) return;
    try reactions.offer(exec, .{ .damage_total = .{
        .unit = targetOf(&resolution.spec, resolution.pool),
        .attacker = resolution.spec.attacker,
        .amount = amount,
    } });
}

/// Step 5. The next pool waits under whatever casualty removal asks.
fn applyDamage(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    const pool = resolution.pools[resolution.pool];
    const reader = readerOf(exec);
    const removal = try casualtySpec(&reader, resolution);
    if (resolution.pool < resolution.spec.pools_for.len) {
        var next = resolution.*;
        next.pool += 1;
        next.stage = .announce;
        next.damage_reduced = 0;
        try exec.pushResolution(.{ .attack = next });
    }
    // With no dice left in the Damage Pool, the step is ignored.
    if (@as(u16, pool.damage) * pool.damage_per_die > 0) {
        if (removal) |spec| try casualties.start(exec, spec);
    }
}

/// FAQ: any Model visible to any Model of the attacking Unit may die, in range or not. A
/// spotter's attack is seen from the spotter alone (R-058). INDIRECT FIRE needs no sight.
fn removalRule(
    reader: *const Reader,
    resolution: *const AttackResolution,
) Exec.Error!?casualties.Rule {
    const spec = &resolution.spec;
    const rule = if (resolution.pool == 0)
        spec.casualty_rule
    else
        spec.pools_for[resolution.pool - 1].casualty_rule;
    if (resolution.pools[resolution.pool].indirect_fire) return .any;
    if (rule != .visible_to) return rule;
    // Only a weapon attack asks who sees: HITS remove `.any`.
    const attacker = spec.attacker.?;
    var seen: std.ArrayList(Event.ModelRef) = .empty;
    const named = rule.visible_to;
    if (named.len > 0 and named[0].unit != attacker) {
        for (named) |ref| {
            const spotter = reader.unit(ref.unit);
            if (spotter.onBattlefield() and ref.model < spotter.models.len) {
                try seen.append(reader.arena, ref);
            }
        }
    } else if (reader.onBattlefield(attacker)) {
        for (0..reader.unit(attacker).models.len) |model| {
            const ref: Event.ModelRef = .{ .unit = attacker, .model = @intCast(model) };
            try seen.append(reader.arena, ref);
        }
    }
    if (seen.items.len > 0) return .{ .visible_to = seen.items };
    // An Engaged Unit's casualties ignore visibility (rules 8.7.5).
    return if (reader.engaged(targetOf(spec, resolution.pool))) .engaged else null;
}

/// The topmost attack on the stack, in a copy of the stack so it may be changed.
fn waitingAttack(exec: *Exec) Exec.Error!*AttackResolution {
    const held = try exec.arena.dupe(Resolution, exec.state.resolving);
    exec.state.resolving = held;
    var index = held.len;
    while (index > 0) {
        index -= 1;
        if (held[index].kind == .attack) return &held[index].kind.attack;
    }
    unreachable;
}

/// Rolls `count` dice, none when 0, and returns how many pass.
fn rollPassing(exec: *Exec, count: u8, player: ids.PlayerId, roll: Roll) Exec.Error!u8 {
    if (count == 0) return 0;
    const target_number: u4 = @intCast(roll.target_number);
    var passed: u8 = 0;
    for (try exec.rollD6(count, player, roll.purpose, target_number)) |face| {
        if (dice.passes(face, roll.target_number)) passed += 1;
    }
    return passed;
}

fn emitPools(
    exec: *Exec,
    stage: @FieldType(Event.AttackPools, "stage"),
    attack: u8,
    pool: AttackResolution.Pool,
) Exec.Error!void {
    try exec.emit(.{ .attack_pools = .{
        .stage = stage,
        .attack = attack,
        .armour = pool.armour,
        .damage = pool.damage,
    } });
}

fn targetKeywordsOf(
    reader: *const Reader,
    attacker: ?ids.UnitId,
    target: ids.UnitId,
) characteristics.TargetKeywords {
    var question: characteristics.Question = .{ .target_keywords = .{
        .defender = target,
        .attacker = attacker,
    } };
    const asked = &question.target_keywords;
    for (reader.unit(target).effects) |held| switch (held.kind) {
        .tough => |amount| asked.addTough(amount),
        .dodge => |amount| asked.addDodge(amount),
        .buff, .debuff, .modifier, .weapon_keyword, .ability_defined => {},
        .status_grant, .weapon_buff, .weapon_debuff => {},
    };
    characteristics.ask(reader, target, &question);
    return question.target_keywords;
}

/// Null when the attacker no longer has the weapon.
fn slotOf(reader: *const Reader, spec: AttackSpec) ?loadout.WeaponSlot {
    const unit = reader.unit(spec.attacker.?);
    const model_count: u8 = @intCast(@min(unit.models.len, std.math.maxInt(u8)));
    const profile = reader.profile(spec.attacker.?);
    const carried = loadout.loadout(profile, unit.upgrades, model_count);
    const index = carried.slotNamed(spec.weapon) orelse return null;
    return carried.weapons[index];
}

fn modelWithin(
    reader: *const Reader,
    from: Event.ModelRef,
    to: ids.UnitId,
    distance: i32,
) bool {
    const models = reader.unit(from.unit).models;
    if (from.model >= models.len) return false;
    for (reader.unit(to).models) |model| {
        const near = reader_file.circleOf(models[from.model]);
        if (geometry.circlesWithin(near, reader_file.circleOf(model), distance)) return true;
    }
    return false;
}

fn targetOf(spec: *const AttackSpec, index: u8) ids.UnitId {
    return if (index == 0) spec.target else spec.pools_for[index - 1].target;
}

fn actorsOf(spec: *const AttackSpec, index: u8) []const Event.ModelRef {
    return if (index == 0) spec.acting_models else spec.pools_for[index - 1].acting_models;
}

fn readerOf(exec: *const Exec) Reader {
    return .{ .view = exec.view(), .arena = exec.arena };
}

fn keepRule(exec: *Exec, rule: casualties.Rule) Exec.Error!casualties.Rule {
    return switch (rule) {
        .visible_to => |models| .{ .visible_to = try exec.arena.dupe(Event.ModelRef, models) },
        .engaged, .any => rule,
    };
}

test {
    _ = @import("sequence_test.zig");
}
