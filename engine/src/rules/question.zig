//! What passives and effects are asked: the `Question` union and the payload each kind of
//! question carries. The dispatch is `ask.zig`; the arithmetic is `characteristics.zig`.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const command = @import("../command.zig");
const content = @import("../content.zig");
const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const tally_file = @import("tally.zig");
const Tally = tally_file.Tally;

const SurgeDice = @typeInfo(@FieldType(content.Weapon, "surge_dice")).optional.child;

/// Hard limit: a weapon holds each keyword once, PIERCE once per tag.
pub const weapon_keyword_count_max = @typeInfo(effect.WeaponKeyword).@"union".field_names.len +
    @typeInfo(data.CombatTag).@"enum".field_names.len;
/// Soft limit: Spotters of one attack; further ones are not offered.
pub const spotter_count_max = 32;
/// Hard limit: once changes for one Batch alone: a BUFF and a DEBUFF of each Characteristic.
/// Only a weapon's are asked for, but the list is sized on all so it cannot overflow.
pub const once_change_count_max =
    @typeInfo(effect.Effect.Characteristic).@"enum".field_names.len * 2;
/// Hard limit: spends dedupe by source, so at most one per ability.
pub const spend_count_max = @typeInfo(data.AbilityId).@"enum".field_names.len;

const log = std.log.scoped(.question);

/// What passives and effects are asked. Answers add to the question; they never overwrite.
pub const Question = union(enum) {
    speed: Tally,
    armour: Tally,
    evade: Tally,
    hit_points: Tally,
    weapon: WeaponQuestion,
    /// May the defender roll Evade against this attack?
    evade_granted: Grant,
    /// May this attack be aimed despite an engagement (Indomitable, Point Blank, PINPOINT)?
    may_target: TargetRule,
    /// Other Units range and line of sight may be measured from (Coordinated Strike).
    range_origin: RangeOrigin,
    /// What the target brings against an attack's dice.
    target_keywords: TargetKeywords,
    /// The Evade Roll against one attacker.
    evade_roll: EvadeRoll,
    ability_cost: AbilityCost,
    /// The Supply a Unit contests a Mission Marker with.
    objective_supply: SupplyBonus,
    /// The Supply a Unit counts for the Disengage check.
    disengage_supply: SupplyBonus,
    disengage_penalty: DisengagePenalty,
    charge_roll: ChargeRoll,
    impact: Impact,
    movement_rules: MovementRules,
    coherency: Coherency,
    usable_in_reserves: UsableInReserves,
    /// What a Reaction to `attack_declared` would give the weapon that decides what it may be
    /// aimed at. Asked only of the attacker's Reactions it could use now.
    targeting_grant: TargetingGrant,
    /// Does a "while within, lose HIDDEN" source reach this HIDDEN Unit (`statuses.zig`)?
    detection: Detection,
    /// `speed` again, naming the Unit: asked only of tokens, whose answers reach by distance.
    token_speed: TokenSpeed,
};

pub const TokenSpeed = struct {
    unit: ids.UnitId,
    tally: Tally,
};

pub const Detection = struct {
    unit: ids.UnitId,
    detected: bool = false,
};

/// A Reaction that answers must give the same keywords when it resolves (`Ctx.attackModifiers`):
/// a Batch whose command names it uses it as the Batch is declared.
pub const TargetingGrant = struct {
    attacker: ids.UnitId,
    target: ids.UnitId,
    weapon: data.WeaponId,
    indirect_fire: bool = false,
    pinpoint: bool = false,
    /// LONG RANGE (X); 0 grants none.
    long_range_inches: u8 = 0,
};

/// A grant spent by the next Batch (R-099). `lasts` null: the Effect `source` on the attacker
/// is removed. Otherwise the attacker gains an Effect `source` that lasts so long, its
/// `ability_defined` naming the target, which the source's answer reads to grant no more.
pub const Spend = struct {
    source: data.AbilityId,
    lasts: ?effect.Effect.Expiry,
};

/// A weapon BUFF or DEBUFF for one Batch alone.
pub const OnceChange = struct {
    change: effect.Effect.Change,
    buff: bool,
};

/// What an attack holds for its weapon beyond what the Unit has.
pub const Kept = struct {
    keywords: []const effect.WeaponKeyword = &.{},
    changes: []const OnceChange = &.{},
};

pub const WeaponQuestion = struct {
    attacker: ids.UnitId,
    target: ?ids.UnitId,
    id: data.WeaponId,
    phase: effect.WeaponPhase = .assault,
    once_keywords_held: [weapon_keyword_count_max]effect.WeaponKeyword = undefined,
    once_keyword_count: u8 = 0,
    spends_held: [spend_count_max]Spend = undefined,
    spend_count: u8 = 0,
    once_changes_held: [once_change_count_max]OnceChange = undefined,
    once_change_count: u8 = 0,
    rate_of_attack: Tally = .{},
    hit: Tally = .{},
    damage: Tally = .{},
    keywords_held: [weapon_keyword_count_max]effect.WeaponKeyword = undefined,
    keyword_count: u8 = 0,
    /// The Damage is this, then at most `damage_max`.
    damage_fixed: ?u8 = null,
    damage_max: ?u8 = null,
    surge_tags_added: std.EnumSet(data.CombatTag) = .empty,
    surge_dice: ?SurgeDice = null,
    /// Changes to the Range, in inches.
    range: Tally = .{},
    long_range_denied: bool = false,
    /// How many of the attacker's Models attack with a Flamer Template instead of their dice.
    flamer_models: u8 = 0,

    pub fn keywords(question: *const WeaponQuestion) []const effect.WeaponKeyword {
        return question.keywords_held[0..question.keyword_count];
    }

    /// Rules 2.6.1: keywords do not stack; of two values the highest counts.
    pub fn addKeyword(question: *WeaponQuestion, keyword: effect.WeaponKeyword) void {
        for (question.keywords_held[0..question.keyword_count]) |*held| {
            if (!sameKeyword(held.*, keyword)) continue;
            if (keywordValue(keyword) > keywordValue(held.*)) held.* = keyword;
            return;
        }
        std.debug.assert(question.keyword_count < weapon_keyword_count_max);
        question.keywords_held[question.keyword_count] = keyword;
        question.keyword_count += 1;
    }

    /// A keyword for one Batch alone: the attack keeps it, and `spent.source` is spent.
    pub fn addKeywordOnce(
        question: *WeaponQuestion,
        keyword: effect.WeaponKeyword,
        spent: Spend,
    ) void {
        question.addKeyword(keyword);
        question.spend(spent);
        for (question.once_keywords_held[0..question.once_keyword_count]) |*held| {
            if (!sameKeyword(held.*, keyword)) continue;
            if (keywordValue(keyword) > keywordValue(held.*)) held.* = keyword;
            return;
        }
        assert(question.once_keyword_count < weapon_keyword_count_max);
        question.once_keywords_held[question.once_keyword_count] = keyword;
        question.once_keyword_count += 1;
    }

    pub fn change(question: *WeaponQuestion, added: OnceChange) void {
        const tally = switch (added.change.characteristic) {
            .rate_of_attack => &question.rate_of_attack,
            .hit => &question.hit,
            .damage => &question.damage,
            .range => &question.range,
            // Not a weapon's.
            .speed, .armour, .evade, .size, .hit_points => return,
        };
        const amount = added.change.amount;
        if (added.buff) tally.addBuff(amount) else tally.addDebuff(amount);
    }

    /// A change for one Batch alone: the attack keeps it, and `spent.source` is spent.
    pub fn changeOnce(question: *WeaponQuestion, added: OnceChange, spent: Spend) void {
        question.change(added);
        question.spend(spent);
        // Like `change`: of two with the same Characteristic and kind, the highest counts.
        for (question.once_changes_held[0..question.once_change_count]) |*held| {
            if (held.change.characteristic != added.change.characteristic) continue;
            if (held.buff != added.buff) continue;
            if (added.change.amount > held.change.amount) held.* = added;
            return;
        }
        assert(question.once_change_count < once_change_count_max);
        question.once_changes_held[question.once_change_count] = added;
        question.once_change_count += 1;
    }

    /// Spent by the Batch with no grant to keep: a record of the first Batch alone.
    pub fn spend(question: *WeaponQuestion, spent: Spend) void {
        for (question.spends_held[0..question.spend_count]) |held| {
            if (held.source == spent.source) return;
        }
        assert(question.spend_count < spend_count_max);
        question.spends_held[question.spend_count] = spent;
        question.spend_count += 1;
    }
};

pub const Grant = struct {
    defender: ids.UnitId,
    /// Null for HITS with no Unit behind them.
    attacker: ?ids.UnitId,
    granted: bool = false,
    /// With `granted`: against Damage outside an attack too, which otherwise has no Evade
    /// Roll (R-108).
    outside_attack: bool = false,
    /// What is dealing the Damage; null where the asker does not say.
    attack_kind: ?AttackKind = null,
};

pub const AttackKind = enum { ranged, close_combat, impact, hits, ability };

pub const TargetRule = struct {
    attacker: ids.UnitId,
    target: ids.UnitId,
    weapon: data.WeaponId,
    allowed: bool = false,
    forbidden: bool = false,
};

pub const EvadeRoll = struct {
    defender: ids.UnitId,
    /// Null for HITS with no Unit behind them.
    attacker: ?ids.UnitId,
    /// What is dealing the Damage; null where the asker does not say.
    attack_kind: ?AttackKind = null,
    tally: Tally = .{},
    /// A Target Number no modifier changes.
    fixed: ?u8 = null,
};

pub const AbilityCost = struct {
    /// The acting Unit.
    unit: ?ids.UnitId,
    ability: data.AbilityId,
    /// The cost before reductions.
    cost: u8,
    reduction: u8 = 0,
    /// A card grants the ability: for a text that excludes those (R-132).
    from_card: bool = false,
    /// What the use is aimed at; null when it is not named yet.
    targets: ?[]const command.Target = null,
    spends_held: [spend_count_max]Spend = undefined,
    spend_count: u8 = 0,

    pub fn spends(asked: *const AbilityCost) []const Spend {
        return asked.spends_held[0..asked.spend_count];
    }

    /// A "first ability" source: `spent` happens when a use it answered resolves.
    pub fn spend(asked: *AbilityCost, spent: Spend) void {
        for (asked.spends_held[0..asked.spend_count]) |held| {
            if (held.source == spent.source) return;
        }
        assert(asked.spend_count < spend_count_max);
        asked.spends_held[asked.spend_count] = spent;
        asked.spend_count += 1;
    }
};

pub const SupplyBonus = struct {
    unit: ids.UnitId,
    /// Added to the Unit's Supply.
    bonus: i16 = 0,
    /// The least it counts after `bonus`.
    floor: u8 = 0,
    /// The abilities `addOnce` has counted.
    counted: std.EnumSet(data.AbilityId) = .empty,

    /// For an aura, which every holder is asked: one name adds once (rules 10.1).
    pub fn addOnce(asked: *SupplyBonus, source: data.AbilityId, amount: i16) void {
        if (asked.counted.contains(source)) return;
        asked.counted.insert(source);
        asked.bonus +|= amount;
    }
};

pub const DisengagePenalty = struct {
    unit: ids.UnitId,
    ignored: bool = false,
};

pub const ChargeRoll = struct {
    unit: ids.UnitId,
    /// Dice rolled; the highest counts.
    dice: u8 = 1,
    bonus: u8 = 0,
};

pub const Impact = struct {
    attacker: ids.UnitId,
    target: ids.UnitId,
    dice_per_model: u8 = 0,
    hit: Tally = .{},
    immune: bool = false,
};

/// How a Unit's move differs from the ordinary rules.
pub const MovementRules = struct {
    unit: ids.UnitId,
    /// The gap it needs in 1/100 inch; null is its Base's width.
    gap_clearance: ?i32 = null,
    /// IMPASSABLE terrain up to this Size is removed when crossed or ended on.
    removes_size_max: ?u8 = null,
    /// IMPASSABLE terrain up to this Size is passed over.
    passes_size_max: ?u8 = null,
    ignores_access_points: bool = false,
    /// Set down (PLACE): the Base ends wholly on one elevation, not hanging over a platform edge.
    ends_level: bool = false,
    through_units: bool = false,
    /// Move and Run keep BURROWED.
    keeps_burrowed: bool = false,
};

pub const Coherency = struct {
    unit: ids.UnitId,
    /// Horizontal, in 1/100 inch; null is the ordinary distance.
    distance: ?i32 = null,
};

pub const UsableInReserves = struct {
    unit: ids.UnitId,
    ability: data.AbilityId,
    allowed: bool = false,
};

pub const RangeOrigin = struct {
    attacker: ids.UnitId,
    weapon: data.WeaponId,
    spotters_held: [spotter_count_max]Spotter = undefined,
    spotter_count: u8 = 0,
    token_spotters_held: [spotter_count_max]TokenSpotter = undefined,
    token_spotter_count: u8 = 0,
    token_spotters_dropped: bool = false,
    line_of_sight_waived: bool = false,
    ignores_hidden: bool = false,

    pub const TokenSpotter = struct {
        token: u16,
        /// How close to the token the target must be, in 1/100 inch.
        distance: i32,
    };

    pub const Spotter = struct {
        unit: ids.UnitId,
        /// How close to the target a Model of the spotter must be, in 1/100 inch.
        distance: i32,
    };

    pub fn spotters(origin: *const RangeOrigin) []const Spotter {
        return origin.spotters_held[0..origin.spotter_count];
    }

    pub fn tokenSpotters(origin: *const RangeOrigin) []const TokenSpotter {
        return origin.token_spotters_held[0..origin.token_spotter_count];
    }

    /// A token allowed twice keeps the longer distance. Soft limit: more tokens than
    /// `spotter_count_max` are left out, and reported once.
    pub fn allowTokenSpotter(origin: *RangeOrigin, token: u16, distance: i32) void {
        for (origin.token_spotters_held[0..origin.token_spotter_count]) |*held| {
            if (held.token != token) continue;
            held.distance = @max(held.distance, distance);
            return;
        }
        if (origin.token_spotter_count == spotter_count_max) {
            if (!origin.token_spotters_dropped) {
                log.warn("only {d} token spotters are held", .{spotter_count_max});
            }
            origin.token_spotters_dropped = true;
            return;
        }
        const added: TokenSpotter = .{ .token = token, .distance = distance };
        origin.token_spotters_held[origin.token_spotter_count] = added;
        origin.token_spotter_count += 1;
    }

    /// A Unit allowed twice keeps the longer distance.
    pub fn allowSpotter(origin: *RangeOrigin, unit: ids.UnitId, distance: i32) void {
        for (origin.spotters_held[0..origin.spotter_count]) |*held| {
            if (held.unit != unit) continue;
            held.distance = @max(held.distance, distance);
            return;
        }
        if (origin.spotter_count == spotter_count_max) return;
        origin.spotters_held[origin.spotter_count] = .{ .unit = unit, .distance = distance };
        origin.spotter_count += 1;
    }
};

pub const TargetKeywords = struct {
    defender: ids.UnitId,
    /// Null for HITS with no Unit behind them.
    attacker: ?ids.UnitId,
    /// What is dealing the Damage; null where the asker does not say.
    attack_kind: ?AttackKind = null,
    /// TOUGH (X): failed Armour Rolls turned into successes.
    tough: u8 = 0,
    /// DODGE (X): fewer dice moved past the Armour Roll.
    dodge: u8 = 0,
    /// Added to the attacker's Attack Dice (Guardian Shield).
    attack_dice: i8 = 0,
    /// The abilities whose dice `addAttackDiceOnce` has counted.
    dice_counted: std.EnumSet(data.AbilityId) = .empty,

    /// For an aura: several Units may hold it, and one named ability counts once (rules 10.1).
    pub fn addAttackDiceOnce(held: *TargetKeywords, source: data.AbilityId, amount: i8) void {
        if (held.dice_counted.contains(source)) return;
        held.dice_counted.insert(source);
        held.attack_dice +|= amount;
    }

    pub fn addTough(held: *TargetKeywords, amount: u8) void {
        held.tough = @max(held.tough, amount);
    }

    pub fn addDodge(held: *TargetKeywords, amount: u8) void {
        held.dodge = @max(held.dodge, amount);
    }
};

/// PIERCE against one tag and against another are different keywords.
fn sameKeyword(a: effect.WeaponKeyword, b: effect.WeaponKeyword) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    return a != .pierce or a.pierce.tag == b.pierce.tag;
}

fn keywordValue(keyword: effect.WeaponKeyword) u8 {
    return switch (keyword) {
        .anti_evade, .concentrated_fire, .critical_hit => |value| value,
        .locked_in, .long_range_inches, .precision => |value| value,
        .pierce => |pierce| pierce.damage,
        .burst_fire => |burst| burst.rate_of_attack,
        .bulky, .indirect_fire, .instant, .pinpoint, .sidearm, .siege_mode, .specialist => 0,
    };
}

test "Spotters past the limit are not offered" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var origin: RangeOrigin = .{ .attacker = 1, .weapon = .shock_cannon };
    for (0..spotter_count_max + 1) |unit| origin.allowSpotter(@intCast(unit), 800);
    origin.allowSpotter(0, 900);
    try std.testing.expectEqual(spotter_count_max, origin.spotters().len);
    try std.testing.expectEqual(900, origin.spotters()[0].distance);
}

test "keywords do not stack: the highest value of each is kept" {
    var question: WeaponQuestion = .{ .attacker = 1, .target = null, .id = .quad_k12 };
    question.addKeyword(.{ .precision = 1 });
    question.addKeyword(.{ .precision = 3 });
    question.addKeyword(.{ .precision = 2 });
    question.addKeyword(.sidearm);
    question.addKeyword(.sidearm);
    question.addKeyword(.{ .pierce = .{ .tag = .light, .damage = 2 } });
    question.addKeyword(.{ .pierce = .{ .tag = .armoured, .damage = 2 } });
    try std.testing.expectEqual(4, question.keywords().len);
    try std.testing.expectEqual(3, question.keywords()[0].precision);
}

test "nine holders of one once aura give one once keyword and one spend" {
    var question: WeaponQuestion = .{ .attacker = 1, .target = null, .id = .quad_k12 };
    for (0..9) |_| {
        question.addKeywordOnce(.{ .precision = 1 }, .{ .source = .stimpack, .lasts = null });
        question.changeOnce(
            .{ .change = .{ .characteristic = .damage, .amount = 1 }, .buff = true },
            .{ .source = .stimpack, .lasts = null },
        );
    }
    try std.testing.expectEqual(1, question.once_keyword_count);
    try std.testing.expectEqual(1, question.once_change_count);
    try std.testing.expectEqual(1, question.spend_count);
    var cost: AbilityCost = .{ .unit = 1, .ability = .stimpack, .cost = 1 };
    for (0..9) |_| cost.spend(.{ .source = .khalas_gift, .lasts = null });
    try std.testing.expectEqual(1, cost.spends().len);
}

test "two once changes of one Characteristic keep the higher" {
    var question: WeaponQuestion = .{ .attacker = 1, .target = null, .id = .quad_k12 };
    const low: OnceChange = .{ .change = .{ .characteristic = .hit, .amount = 1 }, .buff = true };
    const high: OnceChange = .{ .change = .{ .characteristic = .hit, .amount = 2 }, .buff = true };
    question.changeOnce(low, .{ .source = .stimpack, .lasts = null });
    question.changeOnce(high, .{ .source = .khalas_gift, .lasts = null });
    question.changeOnce(low, .{ .source = .khalas_gift, .lasts = null });
    try std.testing.expectEqual(1, question.once_change_count);
    try std.testing.expectEqual(2, question.once_changes_held[0].change.amount);
}

test "token spotters past the limit are left out" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var origin: RangeOrigin = .{ .attacker = 1, .weapon = .strike };
    for (0..spotter_count_max + 2) |token| origin.allowTokenSpotter(@intCast(token), 100);
    origin.allowTokenSpotter(0, 200);
    try std.testing.expectEqual(spotter_count_max, origin.tokenSpotters().len);
    try std.testing.expectEqual(200, origin.tokenSpotters()[0].distance);
    try std.testing.expect(origin.token_spotters_dropped);
}
