//! The attack sequence from Attack Pool to Total Damage (rules 8.7.4), one Batch at a time.
//!
//! `start` only puts the attack on the Resolution stack, so a caller may offer `attack_declared`
//! Reactions (unless `isInstant`) on top of it. Every roll to hit comes first; then each pool in
//! turn: `armour_roll` Reactions, Armour, `evade_roll` Reactions, Evade, `damage_total`
//! Reactions, casualties. Once the last pool is done, `attack_resolved`,
//! one per pool's target.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const questions = @import("../rules/question.zig");
const tallies = @import("../rules/tally.zig");
const content = @import("../content.zig");
const dice = @import("../dice.zig");
const effect = @import("../effect.zig");
const limits = @import("../geometry.zig").limits;
const evade = @import("evade.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const keywords = @import("keywords.zig");
const loadout = @import("../rules/loadout.zig");
const reactions = @import("../reactions.zig");
const stack = @import("../decision_stack.zig");
const notify = @import("../abilities/notify.zig");
const statuses = @import("../statuses.zig");
const supply = @import("../rules/supply.zig");
const targeting = @import("targeting.zig");
const first_weapon = @import("first_weapon.zig");
const casualties = @import("casualties.zig");
const reader_file = @import("../abilities/reader.zig");
const Event = @import("../event.zig").Event;
const DicePurpose = @import("../event.zig").DicePurpose;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = reader_file.Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Resolution = @import("../resolution.zig").Resolution;
const Trigger = @import("../trigger.zig").Trigger;
const Unit = @import("../unit.zig").Unit;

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
    /// The id, not its slot: an upgrade lost with its Model moves later slots down. Null for
    /// IMPACT and HITS.
    weapon: ?data.WeaponId,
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
    /// Keywords the weapon holds for this attack from the start (R-099).
    keywords: []const effect.WeaponKeyword = &.{},
    /// Weapon BUFFs and DEBUFFs it holds the same way.
    changes: []const questions.OnceChange = &.{},
    /// The attacker's Effects before the Batch spent any, for a redirect to ask again what the
    /// weapon gains; null reads the Effects it has.
    effects_before: ?[]const effect.Effect = null,
    /// A Blast Template weapon: Models under it, `target`'s first, then one for each of
    /// `pools_for` (rules 8.7.6).
    template: ?Template = null,

    pub const Template = struct {
        covered: [pool_count_max]u8 = @splat(0),
        /// The pools from here on are Spillover: dice for the Models under the template alone.
        spill_from: u8 = 1,
        /// Of `covered`, the dice a Flamer Template Model at Long Range rolls.
        covered_far: [pool_count_max]u8 = @splat(0),
        /// A Flamer Template: one bit per attacking Model whose dice are the Models its
        /// template lies over, in place of its Rate of Attack (R-209).
        flamer_models: u32 = 0,
    };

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
        /// The ability they come from.
        ability: ?data.AbilityId = null,
        /// False: `count` Damage outside an attack, with no Armour or Evade Roll (R-108).
        saves: bool = true,
        /// DEBUFF Armour (X) for these Armour Rolls alone.
        armour_debuff: u8 = 0,
        /// Lost by the target once Damage has landed on it and left it standing.
        strips: ?effect.StatusKind = null,
    };
};

/// What abilities change about one attack (`Ctx.attackModifiers`). The defender's changes are
/// for the pool being resolved; the keywords are the attacker's weapon's, for every pool.
pub const Modifiers = struct {
    guard: AttackResolution.Guard = .{},
    /// Keywords the attacker's weapon gains.
    keywords: []const effect.WeaponKeyword = &.{},
};

pub const AttackResolution = struct {
    spec: AttackSpec,
    stage: Stage = .hit,
    pool: u8 = 0,
    pools: [pool_count_max]Pool = @splat(.{}),
    /// Reactions add or remove each pool's Attack Dice before the roll.
    dice_added: [pool_count_max]i16 = @splat(0),
    /// Reactions to `damage_total` take this from the Total Damage of the pool being resolved.
    damage_reduced: u16 = 0,
    /// Keywords abilities gave the weapon for this attack.
    keywords_added: []const effect.WeaponKeyword = &.{},
    /// Where each pool's acting Models stood when the attack started, in their order.
    acting_at: [pool_count_max][]const geometry.Point = @splat(&.{}),
    /// Where the Models each pool's `visible_to` casualty rule names stood then.
    rule_at: [pool_count_max][]const geometry.Point = @splat(&.{}),
    /// Each pool's target's Current Supply when the attack started.
    supply_before: [pool_count_max]u8 = @splat(0),
    /// Total Damage each pool gave casualty removal, after reductions.
    damage_dealt: [pool_count_max]u16 = @splat(0),

    pub const Stage = enum { hit, announce, armour, evade, damage, resolved };

    /// The defender's side of `Modifiers`, kept per pool.
    pub const Guard = struct {
        /// TOUGH (X) and DODGE (X) of the defender.
        tough: u8 = 0,
        dodge: u8 = 0,
        evade_granted: bool = false,
        evade_modifier: i8 = 0,
        /// An Evade Target Number no modifier changes.
        evade_fixed: ?u8 = null,
        /// The Damage of each die is this, then at most `damage_max`.
        damage_fixed: ?u8 = null,
        damage_max: ?u8 = null,

        /// Rules 2.6.1: of two TOUGH or DODGE the higher counts; modifiers add; of two fixed
        /// or maximum values the lower counts; a later fixed Damage replaces an earlier one.
        fn add(guard: *Guard, added: Guard) void {
            guard.tough = @max(guard.tough, added.tough);
            guard.dodge = @max(guard.dodge, added.dodge);
            guard.evade_granted = guard.evade_granted or added.evade_granted;
            guard.evade_modifier +|= added.evade_modifier;
            guard.evade_fixed = lower(guard.evade_fixed, added.evade_fixed);
            guard.damage_max = lower(guard.damage_max, added.damage_max);
            if (added.damage_fixed) |fixed| guard.damage_fixed = fixed;
        }

        fn lower(a: ?u8, b: ?u8) ?u8 {
            const first = a orelse return b;
            const second = b orelse return first;
            return @min(first, second);
        }
    };

    pub const Pool = struct {
        guard: Guard = .{},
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
    kept.keywords = try exec.arena.dupe(effect.WeaponKeyword, spec.keywords);
    kept.changes = try exec.arena.dupe(questions.OnceChange, spec.changes);
    if (spec.effects_before) |held| {
        kept.effects_before = try exec.arena.dupe(effect.Effect, held);
    }
    var resolution: AttackResolution = .{ .spec = kept, .keywords_added = kept.keywords };
    resolution.acting_at[0] = try positionsOf(exec, kept.acting_models);
    resolution.rule_at[0] = try positionsOf(exec, namedBy(kept.casualty_rule));
    for (split, 1..) |pool, index| {
        resolution.acting_at[index] = try positionsOf(exec, pool.acting_models);
        resolution.rule_at[index] = try positionsOf(exec, namedBy(pool.casualty_rule));
    }
    for (0..split.len + 1) |index| {
        const target = targetOf(&kept, @intCast(index));
        resolution.supply_before[index] = supply.currentSupply(&exec.reader(), target);
    }
    try stack.wait(exec, .{ .attack = resolution });
}

/// Where the topmost attack on the Resolution stack has got to; null when there is none.
pub fn waitingStage(exec: *const Exec) ?AttackResolution.Stage {
    const index = topAttack(exec.state.resolving) orelse return null;
    return exec.state.resolving[index].kind.attack.stage;
}

/// Changes the attack waiting on this Reaction. Before the roll to hit, the defender's changes
/// go to the pool of `defender`, or the first when no pool is its. Between two pools they have no
/// pool to go to, and once the last is done nothing is left to change.
pub fn addModifiers(
    exec: *Exec,
    modifiers: Modifiers,
    defender: ?ids.UnitId,
) Exec.Error!void {
    const waiting = try waitingAttack(exec);
    if (waiting.stage == .resolved) return;
    if (modifiers.keywords.len > 0) {
        waiting.keywords_added = try std.mem.concat(exec.arena, effect.WeaponKeyword, &.{
            waiting.keywords_added,
            modifiers.keywords,
        });
    }
    if (waiting.stage == .announce) return;
    var index = waiting.pool;
    if (waiting.stage == .hit) index = poolOf(&waiting.spec, defender) orelse 0;
    waiting.pools[index].guard.add(modifiers.guard);
}

/// Aims the attack waiting on this Reaction at `unit` instead, if its weapon could have been
/// aimed there and is not INSTANT against it; only a weapon's Ranged Attack, before its roll to
/// hit. Spotters are not asked.
pub fn redirect(
    exec: *Exec,
    unit: ids.UnitId,
) Exec.Error!?Rejection {
    const found = switch (try redirectAim(exec, unit)) {
        .refused => |why| return why,
        .aimed => |found| found,
    };
    const waiting = try waitingAttack(exec);
    waiting.spec.target = unit;
    waiting.spec.acting_models = found.aimed.acting_models;
    waiting.spec.long_range_models = found.aimed.long_range_models;
    waiting.spec.casualty_rule = found.aimed.casualtyRule();
    waiting.spec.keywords = found.spent.kept.keywords;
    waiting.spec.changes = found.spent.kept.changes;
    waiting.keywords_added = found.keywords;
    waiting.acting_at[0] = try positionsOf(exec, found.aimed.acting_models);
    waiting.rule_at[0] = waiting.acting_at[0];
    waiting.supply_before[0] = supply.currentSupply(&exec.reader(), unit);
    const before = waiting.spec.effects_before;
    if (before) |held| try found.spent.applyUnspent(exec, held);
    return null;
}

const Redirection = union(enum) {
    refused: Rejection,
    aimed: struct {
        aimed: targeting.Aim,
        /// What the first weapon used gains against the new target (R-099).
        spent: first_weapon.Spent,
        /// All the attack's keywords: those, then what Reactions added.
        keywords: []const effect.WeaponKeyword,
    },
};

/// What `redirect` would do, changing nothing.
pub fn redirectAim(
    exec: *Exec,
    unit: ids.UnitId,
) Exec.Error!Redirection {
    const index = topAttack(exec.state.resolving) orelse return .{ .refused = .not_eligible_now };
    const waiting = exec.state.resolving[index].kind.attack;
    const spec = waiting.spec;
    if (waiting.stage != .hit) return .{ .refused = .not_eligible_now };
    if (spec.hits != null or spec.impact != null) return .{ .refused = .target_illegal };
    if (spec.phase != .assault) return .{ .refused = .target_illegal };
    // R-180: a template stays where it was set.
    if (spec.template != null) return .{ .refused = .target_illegal };
    const attacker = spec.attacker.?;
    const reader = exec.readerOf(try unfiredView(exec, spec));
    const carried = reader.loadout(attacker);
    const slot = carried.slotOf(spec.weapon.?) orelse return .{ .refused = .not_eligible_now };
    const named = &carried.weapons[slot];
    const spent = try first_weapon.of(&reader, attacker, named, &.{unit});
    const keywords_now = try std.mem.concat(exec.arena, effect.WeaponKeyword, &.{
        spent.kept.keywords,
        waiting.keywords_added[spec.keywords.len..],
    });
    const held: questions.Kept = .{ .keywords = keywords_now, .changes = spent.kept.changes };
    // R-117
    var moved = spec;
    moved.target = unit;
    moved.keywords = keywords_now;
    moved.changes = spent.kept.changes;
    if (try isInstant(&reader, moved)) return .{ .refused = .target_illegal };
    return switch (try targeting.aimAs(&reader, attacker, slot, unit, null, held)) {
        .refused => |why| .{ .refused = why },
        .aimed => |aimed| .{
            .aimed = .{ .aimed = aimed, .spent = spent, .keywords = keywords_now },
        },
    };
}

/// What `attack_resolved` reports of one pool of a weapon's attack; null for IMPACT and HITS.
pub fn resolvedReport(
    reader: *const Reader,
    resolution: *const AttackResolution,
    index: u8,
) ?Trigger.AttackResolved {
    const spec = &resolution.spec;
    assert(index <= spec.pools_for.len);
    if (spec.hits != null or spec.impact != null) return null;
    const target = targetOf(spec, index);
    const supply_now = supply.currentSupply(reader, target);
    return .{
        .unit = spec.attacker.?,
        .weapon = spec.weapon.?,
        .target = target,
        .damage_dealt = resolution.damage_dealt[index],
        .supply_reduced = resolution.supply_before[index] -| supply_now,
        .destroyed = reader.unit(target).destroyed,
    };
}

/// INSTANT against `spec.target`: no `attack_declared` Reaction answers for it.
pub fn isInstant(
    reader: *const Reader,
    spec: AttackSpec,
) Exec.Error!bool {
    if (spec.impact != null or spec.hits != null) return false;
    const slot = slotOf(reader, spec) orelse return false;
    const stats = try declaredStats(reader, spec, &slot);
    return keywords.has(stats.keywords, .instant);
}

/// The Attack Dice the primary pool of a weapon's attack would roll now, for previews.
pub fn attackDice(reader: *const Reader, spec: AttackSpec) Exec.Error!u16 {
    const slot = slotOf(reader, spec) orelse return 0;
    const stats = try declaredStats(reader, spec, &slot);
    const actors: Actors = .{
        .refs = spec.acting_models,
        .long_range_models = spec.long_range_models,
        .flamers = if (spec.template) |held| held.flamer_models else 0,
    };
    var rolled = hitDice(reader, &spec, 0, actors, stats);
    changeDice(&rolled, targetKeywordsOf(reader, &spec, spec.target).attack_dice);
    return @min(rolled.normal +| rolled.long_range, hit_dice_count_max);
}

pub fn @"resume"(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    switch (resolution.stage) {
        .hit => {
            // A Reaction may have destroyed the attacker, or the weapon's Specialist, before
            // the roll.
            if (resolution.spec.hits == null and resolution.spec.impact == null) {
                const reader = exec.reader();
                if (!reader.onBattlefield(resolution.spec.attacker.?)) return;
                if (slotOf(&reader, resolution.spec) == null) return;
            }
            try rollToHit(exec, resolution);
            try announce(exec, resolution);
        },
        .announce => try announce(exec, resolution),
        // A Reaction may have destroyed the pool's target: its pool ends there.
        .armour => {
            if (!targetStands(exec, resolution)) return endPool(exec, resolution);
            if (try announceReturned(exec, resolution)) return;
            try rollArmour(exec, resolution);
            if (try offerEvade(exec, resolution)) return;
            try rollEvade(exec, resolution);
            try offerDamage(exec, resolution);
        },
        .evade => {
            if (!targetStands(exec, resolution)) return endPool(exec, resolution);
            try rollEvade(exec, resolution);
            try offerDamage(exec, resolution);
        },
        .damage => {
            if (!targetStands(exec, resolution)) return endPool(exec, resolution);
            try applyDamage(exec, resolution);
        },
        .resolved => try reportResolved(exec, resolution),
    }
}

/// `attack_resolved` for each target, in pool order. Every report is taken and every Reaction
/// offered before a passive changes anything.
fn reportResolved(exec: *Exec, resolution: *const AttackResolution) Exec.Error!void {
    if (resolution.spec.hits) |hits| if (hits.strips) |status| {
        const target = resolution.spec.target;
        if (resolution.damage_dealt[0] > 0 and exec.reader().onBattlefield(target)) {
            try statuses.remove(exec, target, status);
        }
    };
    var reports: [pool_count_max]Trigger = undefined;
    const count = resolution.spec.pools_for.len + 1;
    for (reports[0..count], 0..) |*trigger, index| {
        const reader = exec.reader();
        const report = resolvedReport(&reader, resolution, @intCast(index)) orelse return;
        trigger.* = .{ .attack_resolved = report };
    }
    for (reports[0..count]) |trigger| try reactions.offer(exec, trigger);
    for (reports[0..count]) |trigger| try notify.notify(exec, trigger);
}

/// Changes the Attack Dice of the attack waiting on this Reaction, before it rolls: the pool of
/// `defender`, or the first when no pool is its.
pub fn addAttackDice(exec: *Exec, amount: i8, defender: ?ids.UnitId) Exec.Error!void {
    const waiting = try waitingAttack(exec);
    assert(waiting.stage == .hit);
    waiting.dice_added[poolOf(&waiting.spec, defender) orelse 0] +|= amount;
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
    const new_damage = @as(u16, pool.damage) * damagePerDie(pool);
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

/// Acting Models, with one bit per Model's index for those at Long Range.
const Actors = struct {
    refs: []const Event.ModelRef,
    long_range_models: u32,
    /// One bit per Model's index: attacks with a Flamer Template.
    flamers: u32 = 0,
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
        const pool = &resolution.pools[0];
        pool.damage_per_die = hits.damage;
        if (hits.saves) pool.armour = hits.count else pool.damage = hits.count;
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
    if (exec.reader().hasStatus(resolution.spec.target, .hidden)) return;
    const player = exec.reader().owner(resolution.spec.attacker.?);
    const hit = try rollPassing(exec, impact.dice, player, .{
        .purpose = .impact,
        .target_number = impact.target_number,
    });
    resolution.pools[0].armour = hit;
    resolution.pools[0].damage_per_die = 1;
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
    const reader = exec.reader();
    const target = targetOf(spec, index);
    const slot = slotOf(&reader, spec.*).?;
    var stats = try statsOf(&reader, resolution, &slot, target);
    const against = targetKeywordsOf(&reader, spec, target);
    // FAQ: weapon keywords reach the Main pool alone. INDIRECT FIRE only says what is seen.
    const indirect_fire = keywords.has(stats.keywords, .indirect_fire);
    if (spec.template) |held| {
        if (index >= held.spill_from) stats.keywords = &.{};
    }
    const actors = try actorsNow(&reader, resolution, index);
    var rolled = hitDice(&reader, spec, index, actors, stats);
    changeDice(&rolled, resolution.dice_added[index] +| against.attack_dice);
    const player = reader.owner(spec.attacker.?);
    const total = try rollHits(exec, player, rolled, stats);
    const precision = keywords.value(stats.keywords, .precision) orelse 0;
    const precise = @min(precision -| spent.precision, total.rolled - total.hit);
    spent.precision += precise;
    const pool = &resolution.pools[index];
    const dodge = @max(against.dodge, pool.guard.dodge);
    pool.* = .{
        .guard = pool.guard,
        .armour = total.hit + precise,
        .damage_per_die = stats.damagePerDie(
            slot.weapon.damage,
            reader.profile(target).combat_tags,
        ),
        .anti_evade = keywords.value(stats.keywords, .anti_evade) orelse 0,
        .concentrated_fire = keywords.value(stats.keywords, .concentrated_fire),
        .instant = keywords.has(stats.keywords, .instant),
        .indirect_fire = indirect_fire,
    };
    try emitPools(exec, .hit, total.rolled, pool.*);
    var surge: u8 = 0;
    if (index == spec.surge_pool) {
        const covered = if (spec.template) |held| held.covered[index] else null;
        surge = try rollSurge(exec, stats, target, player, covered);
    }
    const critical = (keywords.value(stats.keywords, .critical_hit) orelse 0) -| spent.critical;
    const moved = keywords.bypass(pool.armour, surge, critical, dodge);
    spent.critical += moved.critical_used;
    pool.armour -= moved.moved;
    pool.damage += moved.moved;
    pool.bypassed = moved.moved;
    pool.dodge = dodge;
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
        .target_number = tallies.clampTargetNumber(stats.hit_unclamped + 1),
    });
    return .{ .rolled = normal + long, .hit = passed };
}

/// RoA of every acting Model, with BURST FIRE and LOCKED IN, split by Long Range.
fn hitDice(
    reader: *const Reader,
    spec: *const AttackSpec,
    index: u8,
    actors: Actors,
    stats: characteristics.WeaponStats,
) HitDice {
    const target = targetOf(spec, index);
    const ranged = spec.phase == .assault;
    var rolled: HitDice = .{};
    if (spec.template) |held| {
        // Spillover: one die for each Model under the template, with no modifiers (FAQ).
        if (index >= held.spill_from) return .{ .normal = held.covered[index] };
    }
    for (actors.refs) |actor| {
        if (isFar(actors.flamers, actor.model)) continue;
        var rate: u16 = stats.rate_of_attack;
        if (ranged) {
            if (reader.hasStatus(target, .stationary)) {
                rate += keywords.value(stats.keywords, .locked_in) orelse 0;
            }
            if (keywords.burstFire(stats.keywords)) |burst| {
                const distance = @as(i32, burst.range_inches) * geometry.limits.units_per_inch;
                if (modelWithin(reader, actor, target, distance)) rate += burst.rate_of_attack;
            }
        }
        const far = ranged and isFar(actors.long_range_models, actor.model);
        if (far) rolled.long_range +|= rate else rolled.normal +|= rate;
    }
    if (spec.template) |held| {
        // A Blast Template: the Models under it, once, with the first acting Model's Range; a
        // Flamer Template: each flaming Model's own.
        const far = actors.refs.len > 0 and isFar(actors.long_range_models, actors.refs[0].model);
        const under = held.covered[index];
        const flamed = held.flamer_models != 0;
        const far_dice = if (flamed) held.covered_far[index] else if (far) under else 0;
        rolled.long_range +|= far_dice;
        rolled.normal +|= under - far_dice;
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
    stats: characteristics.WeaponStats,
    target: ids.UnitId,
    player: ids.PlayerId,
    covered: ?u8,
) Exec.Error!u8 {
    const die = stats.surge_dice orelse return 0;
    // BT: no die, one for each Model under the template.
    const face = if (die == .blast_template)
        0
    else
        (try exec.rollD6(1, player, .surge, null))[0];
    const reader = exec.reader();
    for (stats.surge_tags) |tag| {
        if (!reader.hasTag(target, tag)) continue;
        return switch (die) {
            .d3 => dice.d3(face),
            .d3_plus_1 => dice.d3(face) + 1,
            .d6 => face,
            .blast_template => covered orelse 0,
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
        if (empty or !exec.reader().onBattlefield(target)) {
            // A reduction was for this pool and goes with it.
            resolution.damage_reduced = 0;
            continue;
        }
        resolution.pool = @intCast(index);
        resolution.stage = .armour;
        try stack.wait(exec, .{ .attack = resolution.* });
        // R-087: dice that went past it are still part of the Armour Roll to react to.
        if (pool.armour > 0 or pool.bypassed > 0) {
            const rolling: Trigger = .{ .armour_roll = .{
                .unit = target,
                .attacker = resolution.spec.attacker,
                .amount = pool.armour,
            } };
            // INSTANT denies Reactions, not passives.
            if (pool.instant) try notify.notify(exec, rolling) else try notify.fire(exec, rolling);
        }
        return;
    }
    // No pool is left: the attack has resolved.
    resolution.stage = .resolved;
    try stack.wait(exec, .{ .attack = resolution.* });
}

/// A pool with no die for the Armour Roll that DODGE gained since gives some: the passives
/// hear `armour_roll` again, now with dice, and the roll waits for them.
fn announceReturned(exec: *Exec, resolution: *AttackResolution) Exec.Error!bool {
    const pool = &resolution.pools[resolution.pool];
    if (pool.armour != 0) return false;
    const target = targetOf(&resolution.spec, resolution.pool);
    const against = targetKeywordsOf(&exec.reader(), &resolution.spec, target);
    try returnDodged(exec, pool, @max(against.dodge, pool.guard.dodge));
    if (pool.armour == 0) return false;
    try stack.wait(exec, .{ .attack = resolution.* });
    try notify.notify(exec, .{ .armour_roll = .{
        .unit = target,
        .attacker = resolution.spec.attacker,
        .amount = pool.armour,
    } });
    return true;
}

/// Armour Rolls with TOUGH (step 3).
fn rollArmour(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    const spec = &resolution.spec;
    const reader = exec.reader();
    const target = targetOf(spec, resolution.pool);
    const pool = &resolution.pools[resolution.pool];
    const against = targetKeywordsOf(&reader, spec, target);
    try returnDodged(exec, pool, @max(against.dodge, pool.guard.dodge));
    if (pool.armour == 0) return;
    const saved = try rollPassing(exec, pool.armour, reader.owner(target), .{
        .purpose = .armour,
        .target_number = characteristics.armourDebuffed(
            &reader,
            target,
            if (spec.hits) |hits| hits.armour_debuff else 0,
        ),
    });
    const tough = @max(against.tough, pool.guard.tough);
    pool.damage += (pool.armour - saved) -| tough;
    pool.armour = 0;
    try emitPools(exec, .armour, 0, pool.*);
}

/// Opens `evade_roll` Reactions when an Evade Roll is to be made and Reactions may answer.
fn offerEvade(exec: *Exec, resolution: *AttackResolution) Exec.Error!bool {
    const pool = resolution.pools[resolution.pool];
    if (pool.instant) return false;
    if (try evadeTarget(&exec.reader(), resolution) == null) return false;
    resolution.stage = .evade;
    try stack.wait(exec, .{ .attack = resolution.* });
    try notify.fire(exec, .{ .evade_roll = .{
        .unit = targetOf(&resolution.spec, resolution.pool),
        .attacker = resolution.spec.attacker,
        .amount = pool.damage,
    } });
    return true;
}

/// The Evade Roll (step 4).
fn rollEvade(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    const reader = exec.reader();
    const target_number = try evadeTarget(&reader, resolution) orelse return;
    const pool = &resolution.pools[resolution.pool];
    const target = targetOf(&resolution.spec, resolution.pool);
    pool.damage -= try rollPassing(exec, pool.damage, reader.owner(target), .{
        .purpose = .evade,
        .target_number = target_number,
    });
    try emitPools(exec, .evade, 0, pool.*);
}

/// The Evade Target Number of the pool being resolved; null when no Evade Roll is made.
fn evadeTarget(reader: *const Reader, resolution: *const AttackResolution) Exec.Error!?u8 {
    const spec = &resolution.spec;
    const pool = resolution.pools[resolution.pool];
    const target = targetOf(spec, resolution.pool);
    if (pool.damage == 0) return null;
    const attack: evade.Attack = .{
        .attacker = spec.attacker,
        .target = target,
        .kind = kindOf(spec),
        .indirect_fire = pool.indirect_fire,
        .acting_models = (try actorsNow(reader, resolution, resolution.pool)).refs,
    };
    const outside_attack = if (spec.hits) |hits| !hits.saves else false;
    // R-108: only an ability that says so grants a roll against Damage outside an attack.
    const allowed = if (outside_attack)
        evade.grantedOutsideAttack(reader, attack)
    else
        pool.guard.evade_granted or evade.granted(reader, attack);
    if (!allowed) return null;
    return evade.targetNumber(reader, .{
        .defender = target,
        .attacker = spec.attacker,
        .anti_evade = pool.anti_evade,
        .modifier = pool.guard.evade_modifier,
        .fixed = pool.guard.evade_fixed,
        .kind = attack.kind,
    });
}

/// DODGE gained since Surge was resolved takes dice back into the Armour Pool (R-087).
fn returnDodged(exec: *Exec, pool: *AttackResolution.Pool, dodge: u8) Exec.Error!void {
    const returned = @min(dodge -| pool.dodge, pool.bypassed);
    if (returned == 0) return;
    pool.dodge = dodge;
    pool.bypassed -= returned;
    pool.damage -= returned;
    pool.armour += returned;
    try emitPools(exec, .surge, 0, pool.*);
}

fn offerDamage(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    const pool = resolution.pools[resolution.pool];
    try emitPools(exec, .damage, 0, pool);
    resolution.stage = .damage;
    try stack.wait(exec, .{ .attack = resolution.* });
    const amount = @as(u16, pool.damage) * damagePerDie(pool);
    if (amount == 0 or pool.instant) return;
    try reactions.offer(exec, .{ .damage_total = .{
        .unit = targetOf(&resolution.spec, resolution.pool),
        .attacker = resolution.spec.attacker,
        .amount = amount,
    } });
}

/// Step 5. The next pool, or the end of the attack, waits under whatever casualty removal asks.
fn applyDamage(exec: *Exec, resolution: *AttackResolution) Exec.Error!void {
    const pool = resolution.pools[resolution.pool];
    const reader = exec.reader();
    // With no dice left in the Damage Pool, the step is ignored.
    const amount = @as(u16, pool.damage) * damagePerDie(pool);
    const removal = if (amount > 0) try casualtySpec(&reader, resolution) else null;
    if (removal != null) {
        resolution.damage_dealt[resolution.pool] +|= amount -| resolution.damage_reduced;
    }
    try endPool(exec, resolution);
    if (removal) |spec| try casualties.start(exec, spec);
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
        const declared: Actors = .{ .refs = named, .long_range_models = 0 };
        const spotters = try findAgain(reader, declared, resolution.rule_at[resolution.pool]);
        try seen.appendSlice(reader.arena, spotters.refs);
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
    const held = try stack.writable(exec);
    return &held[topAttack(held).?].kind.attack;
}

fn topAttack(resolving: []const Resolution) ?usize {
    var index = resolving.len;
    while (index > 0) {
        index -= 1;
        if (resolving[index].kind == .attack) return index;
    }
    return null;
}

/// The weapon as it attacks now, with the keywords abilities gave it for this attack.
fn statsOf(
    reader: *const Reader,
    resolution: *const AttackResolution,
    slot: *const loadout.WeaponSlot,
    target: ids.UnitId,
) Exec.Error!characteristics.WeaponStats {
    const attacker = resolution.spec.attacker.?;
    const changes = resolution.spec.changes;
    const stats = try carriedStats(reader, attacker, slot, target, changes);
    return withKeywords(reader, stats, resolution.keywords_added);
}

/// `statsOf` for an attack not yet on the Resolution stack.
fn declaredStats(
    reader: *const Reader,
    spec: AttackSpec,
    slot: *const loadout.WeaponSlot,
) Exec.Error!characteristics.WeaponStats {
    const attacker = spec.attacker.?;
    const stats = try carriedStats(reader, attacker, slot, spec.target, spec.changes);
    return withKeywords(reader, stats, spec.keywords);
}

fn carriedStats(
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    target: ids.UnitId,
    changes: []const questions.OnceChange,
) Exec.Error!characteristics.WeaponStats {
    return characteristics.weaponCarrying(reader, attacker, slot, target, changes);
}

fn withKeywords(
    reader: *const Reader,
    stats: characteristics.WeaponStats,
    added: []const effect.WeaponKeyword,
) Exec.Error!characteristics.WeaponStats {
    if (added.len == 0) return stats;
    // Only the keyword list is used, to merge them by rules 2.6.1.
    var merged: questions.WeaponQuestion = .{ .attacker = 0, .target = null, .id = undefined };
    for (stats.keywords) |keyword| merged.addKeyword(keyword);
    for (added) |keyword| merged.addKeyword(keyword);
    var changed = stats;
    changed.keywords = try reader.arena.dupe(effect.WeaponKeyword, merged.keywords());
    return changed;
}

/// The acting Models of one pool as they are now.
fn actorsNow(
    reader: *const Reader,
    resolution: *const AttackResolution,
    index: u8,
) Exec.Error!Actors {
    const declared: Actors = .{
        .refs = actorsOf(&resolution.spec, index),
        .long_range_models = resolution.spec.long_range_models,
        .flamers = if (resolution.spec.template) |held| held.flamer_models else 0,
    };
    return findAgain(reader, declared, resolution.acting_at[index]);
}

/// Models named when the attack started, as they are now. A Reaction may have removed some,
/// which moves later ones down, so each is found again where it stood then, and keeps its
/// Long Range; one that is gone, or was moved, is left out.
fn findAgain(
    reader: *const Reader,
    declared: Actors,
    stood: []const geometry.Point,
) Exec.Error!Actors {
    // A Resolution built by hand, not by `start`, recorded no positions: the refs stand as named.
    if (stood.len == 0) return declared;
    assert(stood.len == declared.refs.len);
    var found: std.ArrayList(Event.ModelRef) = .empty;
    var long_range_models: u32 = 0;
    var flamers: u32 = 0;
    for (declared.refs, stood) |ref, at| {
        const models = reader.unit(ref.unit).models;
        const now = for (models, 0..) |model, model_index| {
            if (model.position.x == at.x and model.position.y == at.y) break model_index;
        } else continue;
        if (isFar(declared.long_range_models, ref.model)) long_range_models |= bitOf(now);
        if (isFar(declared.flamers, ref.model)) flamers |= bitOf(now);
        try found.append(reader.arena, .{ .unit = ref.unit, .model = @intCast(now) });
    }
    return .{ .refs = found.items, .long_range_models = long_range_models, .flamers = flamers };
}

fn isFar(long_range_models: u32, model: usize) bool {
    return model < limits.unit_model_count_max and long_range_models >> @intCast(model) & 1 == 1;
}

fn bitOf(model: usize) u32 {
    return if (model < limits.unit_model_count_max) @as(u32, 1) << @intCast(model) else 0;
}

fn namedBy(rule: casualties.Rule) []const Event.ModelRef {
    return switch (rule) {
        .visible_to => |refs| refs,
        .engaged, .any => &.{},
    };
}

/// A pool's ending, whatever became of its Damage: the next pool, else the attack's end.
fn endPool(exec: *Exec, resolution: *const AttackResolution) Exec.Error!void {
    var next = resolution.*;
    next.damage_reduced = 0;
    if (resolution.pool < resolution.spec.pools_for.len) {
        next.pool += 1;
        next.stage = .announce;
    } else next.stage = .resolved;
    try stack.wait(exec, .{ .attack = next });
}

fn targetStands(exec: *const Exec, resolution: *const AttackResolution) bool {
    const reader: Reader = .{ .view = exec.view(), .lookup = exec.state.lookup };
    return reader.onBattlefield(targetOf(&resolution.spec, resolution.pool));
}

fn positionsOf(exec: *Exec, actors: []const Event.ModelRef) Exec.Error![]const geometry.Point {
    const positions = try exec.arena.alloc(geometry.Point, actors.len);
    for (actors, positions) |actor, *at| {
        const models = exec.view().findUnit(actor.unit).?.models;
        assert(actor.model < models.len);
        at.* = models[actor.model].position;
    }
    return positions;
}

/// The view as it was before the attack was declared: its weapon not yet fired.
fn unfiredView(exec: *Exec, spec: AttackSpec) Exec.Error!*const GameView {
    const view = try exec.arena.create(GameView);
    view.* = exec.view().*;
    const units = try exec.arena.dupe(Unit, view.units);
    for (units) |*unit| {
        if (unit.id != spec.attacker.?) continue;
        var fired: std.ArrayList(data.WeaponId) = .empty;
        for (unit.weapons_fired) |id| {
            if (id != spec.weapon) try fired.append(exec.arena, id);
        }
        unit.weapons_fired = fired.items;
        if (spec.effects_before) |held| unit.effects = held;
    }
    view.units = units;
    return view;
}

/// The Damage of each die after this attack's fixed and maximum Damage.
fn damagePerDie(pool: AttackResolution.Pool) u8 {
    var per_die = pool.guard.damage_fixed orelse pool.damage_per_die;
    if (pool.guard.damage_max) |most| per_die = @min(per_die, most);
    return per_die;
}

fn kindOf(spec: *const AttackSpec) questions.AttackKind {
    if (spec.hits) |hits| return if (hits.saves) .hits else .ability;
    if (spec.impact != null) return .impact;
    return if (spec.phase == .assault) .ranged else .close_combat;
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
    spec: *const AttackSpec,
    target: ids.UnitId,
) questions.TargetKeywords {
    return characteristics.targetKeywords(reader, .{
        .defender = target,
        .attacker = spec.attacker,
        .attack_kind = kindOf(spec),
    });
}

/// Null when the attacker no longer has the weapon.
fn slotOf(reader: *const Reader, spec: AttackSpec) ?loadout.WeaponSlot {
    const carried = reader.loadout(spec.attacker.?);
    const index = carried.slotOf(spec.weapon.?) orelse return null;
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

fn poolOf(spec: *const AttackSpec, unit: ?ids.UnitId) ?u8 {
    const wanted = unit orelse return null;
    for (0..spec.pools_for.len + 1) |index| {
        if (targetOf(spec, @intCast(index)) == wanted) return @intCast(index);
    }
    return null;
}

fn actorsOf(spec: *const AttackSpec, index: u8) []const Event.ModelRef {
    return if (index == 0) spec.acting_models else spec.pools_for[index - 1].acting_models;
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
