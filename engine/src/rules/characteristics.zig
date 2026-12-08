//! A Unit's Characteristics as upgrades, effects and passives change them. Order (R-046):
//! printed, upgrades, the sum of modifiers, the highest BUFF, the highest DEBUFF, the clamp.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const data = @import("data");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const content = @import("../content.zig");
const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const keyword_math = @import("../attack/keywords.zig");
const loadout = @import("loadout.zig");
const notify = @import("../abilities/notify.zig");
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const Reader = @import("../abilities/reader.zig").Reader;
const Unit = @import("../unit.zig").Unit;

const SurgeDice = @typeInfo(@FieldType(content.Weapon, "surge_dice")).optional.child;

/// Rules 3.4: no Target Number goes below 2+ or above 6+.
const target_number_min = 2;
const target_number_max = 6;
/// The Size of a Unit with the SIEGE MODE Status (Mode Transformation).
const siege_mode_size = 3;
/// Hard limit: a weapon holds each keyword once, PIERCE once per tag.
pub const weapon_keyword_count_max = @typeInfo(effect.WeaponKeyword).@"union".field_names.len +
    @typeInfo(data.CombatTag).@"enum".field_names.len;
/// Soft limit: Spotters of one attack; further ones are not offered.
pub const spotter_count_max = 32;
/// Hard limit: once changes for one Batch alone: a BUFF and a DEBUFF of each weapon
/// Characteristic (all but Speed, Armour, Evade, Size and Hit Points).
pub const once_change_count_max =
    (@typeInfo(effect.Effect.Characteristic).@"enum".field_names.len - 5) * 2;
/// Hard limit: distinct abilities that spend on one question. Content has 18 such sources
/// (once keywords and changes, `spend` calls and `first_only` Effects); this is twice that,
/// rounded up to 16.
pub const spend_count_max = 48;

const log = std.log.scoped(.characteristics);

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
    weapon_name: []const u8,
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

/// The changes to one Characteristic. Positive is better for its Unit, so a bonus lowers a
/// Target Number and raises a value.
pub const Tally = struct {
    /// Whose Characteristic is asked, for a card's passive; null for a weapon's or a roll's.
    unit: ?ids.UnitId = null,
    modifier: i16 = 0,
    buff: u8 = 0,
    debuff: u8 = 0,

    pub fn addModifier(tally: *Tally, amount: i8) void {
        tally.modifier +|= amount;
    }

    pub fn addBuff(tally: *Tally, amount: u8) void {
        tally.buff = @max(tally.buff, amount);
    }

    pub fn addDebuff(tally: *Tally, amount: u8) void {
        tally.debuff = @max(tally.debuff, amount);
    }

    fn value(tally: Tally, printed: u8) u8 {
        const changed = @as(i32, printed) + tally.modifier + tally.buff - tally.debuff;
        return @intCast(std.math.clamp(changed, 0, std.math.maxInt(u8)));
    }

    pub fn targetNumber(tally: Tally, printed: u8) u8 {
        return clampTargetNumber(tally.unclamped(printed));
    }

    fn unclamped(tally: Tally, printed: u8) i32 {
        return @as(i32, printed) - tally.modifier - tally.buff + tally.debuff;
    }
};

pub const WeaponQuestion = struct {
    attacker: ids.UnitId,
    target: ?ids.UnitId,
    /// The printed name.
    name: []const u8,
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

    fn spend(question: *WeaponQuestion, spent: Spend) void {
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
    weapon_name: []const u8,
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
    weapon_name: []const u8,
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

/// A weapon as it attacks now.
pub const WeaponStats = struct {
    /// Dice, or the number added to the Blast Template, as the card's weapon says.
    rate_of_attack: u8,
    /// Target Number.
    hit: u8,
    /// `hit` before the clamp, for modifiers that come later (rules 3.4).
    hit_unclamped: i32,
    /// Before PIERCE and the fixed and maximum Damage: read `damagePerDie`.
    damage: u8,
    keywords: []const effect.WeaponKeyword,
    /// In inches; null for a weapon with no Range in inches.
    range: ?u8 = null,
    damage_fixed: ?u8 = null,
    damage_max: ?u8 = null,
    surge_tags: []const data.CombatTag = &.{},
    surge_dice: ?SurgeDice = null,
    long_range_denied: bool = false,
    /// What a Batch declared now keeps after spending `spends`.
    once_keywords: []const effect.WeaponKeyword = &.{},
    once_changes: []const OnceChange = &.{},
    spends: []const Spend = &.{},

    /// PIERCE, then a fixed Damage, then a maximum.
    pub fn damagePerDie(
        stats: WeaponStats,
        printed: u8,
        target_tags: []const data.CombatTag,
    ) u8 {
        var per_die = stats.damage_fixed orelse
            keyword_math.damagePerDie(stats.keywords, printed, stats.damage, target_tags);
        if (stats.damage_max) |most| per_die = @min(per_die, most);
        return per_die;
    }
};

pub fn clampTargetNumber(value: i32) u8 {
    return @intCast(std.math.clamp(value, target_number_min, target_number_max));
}

/// In inches; null cannot move.
pub fn speed(reader: *const Reader, id: ids.UnitId) ?u8 {
    // R-048: Effects change whichever of a split Speed is in use.
    const printed = printedSpeed(reader.profile(id), reader.unit(id).modelCount()) orelse
        return null;
    var question: Question = .{ .token_speed = .{
        .unit = id,
        .tally = tallyOf(reader, id, .speed),
    } };
    askTokens(notify.engineLookup(), reader, &question);
    return question.token_speed.tally.value(printed);
}

/// FAQ: abilities do not work in Reserves, so a Deploy goes by the printed Speed changed only by
/// the Effects the Unit carries (a Stimpack resolved through Raiders Roll). Null cannot move.
pub fn speedInReserves(lookup: *const abilities.Lookup, reader: *const Reader, id: ids.UnitId) ?u8 {
    const unit = reader.unit(id);
    const printed = printedSpeed(reader.profile(id), unit.modelCount()) orelse return null;
    var tally: Tally = .{ .unit = id };
    addEffects(&tally, unit.effects, .speed);
    var question: Question = .{ .speed = tally };
    askEffects(lookup, reader, unit, .all, &question);
    return question.speed.value(printed);
}

/// The Unit's own passives alone, each named ability once (rules 10.1): in Reserves they answer
/// only for what they say works there, which `askFrom` leaves out.
pub fn askOwn(
    lookup: *const abilities.Lookup,
    reader: *const Reader,
    subject: ids.UnitId,
    question: *Question,
) void {
    var asked: std.EnumSet(data.AbilityId) = .empty;
    askUnit(lookup, reader, reader.unit(subject), .all, &asked, question);
}

/// The card's Speed in inches for this many Models, which may be split (rules 5.1).
pub fn printedSpeed(profile: *const data.UnitProfile, model_count: u8) ?u8 {
    if (model_count == 1) {
        if (profile.speed_alone_inches) |alone| return alone;
    }
    return profile.speed_inches;
}

pub fn armour(reader: *const Reader, id: ids.UnitId) u8 {
    return tallyOf(reader, id, .armour).targetNumber(reader.profile(id).armour);
}

/// `armour` with a DEBUFF of one attack beside the Unit's own: the higher counts (R-046).
pub fn armourDebuffed(reader: *const Reader, id: ids.UnitId, debuff: u8) u8 {
    var tally = tallyOf(reader, id, .armour);
    tally.addDebuff(debuff);
    return tally.targetNumber(reader.profile(id).armour);
}

/// Null: the card has no Evade; `Question.evade_granted` may still allow a roll.
pub fn evade(reader: *const Reader, id: ids.UnitId) ?u8 {
    const printed = reader.profile(id).evade orelse return null;
    return tallyOf(reader, id, .evade).targetNumber(printed);
}

/// The Evade Target Number with the changes of one attack (ANTI-EVADE, `Question.evade_roll`)
/// added before the clamp.
pub fn evadeAgainst(reader: *const Reader, id: ids.UnitId, attack: Tally) ?u8 {
    const printed = reader.profile(id).evade orelse return null;
    var tally = tallyOf(reader, id, .evade);
    tally.modifier +|= attack.modifier;
    tally.addBuff(attack.buff);
    tally.addDebuff(attack.debuff);
    return tally.targetNumber(printed);
}

pub fn hitPoints(reader: *const Reader, id: ids.UnitId) u8 {
    const unit = reader.unit(id);
    const model_count: u8 = @intCast(@min(unit.models.len, std.math.maxInt(u8)));
    const carried = loadout.loadout(reader.profile(id), unit.upgrades, model_count);
    return @max(1, tallyOf(reader, id, .hit_points).value(carried.hit_points));
}

pub fn size(reader: *const Reader, id: ids.UnitId) u8 {
    return sizeOf(reader.view.rules_version, reader.unit(id));
}

/// Size comes from the Unit alone and asks no ability: building the Board needs it, and an
/// ability's answer may look at the Board.
pub fn sizeOf(version: RulesVersion, unit: *const Unit) u8 {
    if (unit.statuses.burrowed) return 0;
    // Only a Flying card has no Size.
    const printed = content.unitProfile(version, unit.profile).size orelse 0;
    const base: u8 = if (unit.statuses.siege_mode) siege_mode_size else printed;
    var tally: Tally = .{};
    addEffects(&tally, unit.effects, .size);
    return tally.value(base);
}

/// `slot` is one of the attacker's loadout.
pub fn weapon(
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    target: ?ids.UnitId,
) Allocator.Error!WeaponStats {
    return weaponWith(abilities.ability, reader, attacker, slot, target);
}

/// `weapon` with the abilities' code from `lookup`, so tests can supply their own.
pub fn weaponWith(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    target: ?ids.UnitId,
) Allocator.Error!WeaponStats {
    return weaponCarrying(lookup, reader, attacker, slot, target, &.{});
}

/// `weaponWith` for an attack that kept `changes` after spending their sources.
pub fn weaponCarrying(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    target: ?ids.UnitId,
    changes: []const OnceChange,
) Allocator.Error!WeaponStats {
    const printed = &slot.weapon;
    var question: Question = .{ .weapon = .{
        .attacker = attacker,
        .target = target,
        .name = printed.name,
        .phase = printed.phase,
    } };
    const asked = &question.weapon;
    for (printed.keywords) |keyword| asked.addKeyword(keyword);
    for (slot.keywords_added[0..slot.keywords_added_count]) |keyword| asked.addKeyword(keyword);
    const effects = reader.unit(attacker).effects;
    addEffects(&asked.rate_of_attack, effects, .rate_of_attack);
    addEffects(&asked.hit, effects, .hit);
    addEffects(&asked.damage, effects, .damage);
    addEffects(&asked.range, effects, .range);
    addGrantedKeywords(asked, effects);
    addWeaponChanges(asked, effects);
    for (changes) |held| asked.change(held);
    askWith(lookup, reader, attacker, &question);
    return statsOf(reader.arena, printed, asked);
}

fn statsOf(
    arena: Allocator,
    printed: *const content.Weapon,
    asked: *const WeaponQuestion,
) Allocator.Error!WeaponStats {
    const rate = switch (printed.rate_of_attack) {
        .dice => |dice| dice,
        .blast_template_plus => |plus| plus,
    };
    var tags: std.ArrayList(data.CombatTag) = .empty;
    try tags.appendSlice(arena, printed.surge_tags);
    var added = asked.surge_tags_added;
    var iterator = added.iterator();
    while (iterator.next()) |tag| {
        if (std.mem.findScalar(data.CombatTag, tags.items, tag) != null) continue;
        try tags.append(arena, tag);
    }
    const once = asked.once_keywords_held[0..asked.once_keyword_count];
    return .{
        .rate_of_attack = asked.rate_of_attack.value(rate),
        .hit = asked.hit.targetNumber(printed.hit),
        .hit_unclamped = asked.hit.unclamped(printed.hit),
        .damage = asked.damage.value(printed.damage),
        .keywords = try arena.dupe(effect.WeaponKeyword, asked.keywords()),
        .range = switch (printed.range) {
            .inches => |inches| asked.range.value(inches),
            .flamer_template, .engagement => null,
        },
        .damage_fixed = asked.damage_fixed,
        .damage_max = asked.damage_max,
        .surge_tags = tags.items,
        .surge_dice = asked.surge_dice orelse printed.surge_dice,
        .long_range_denied = asked.long_range_denied,
        .once_keywords = try arena.dupe(effect.WeaponKeyword, once),
        .once_changes = try arena.dupe(
            OnceChange,
            asked.once_changes_held[0..asked.once_change_count],
        ),
        .spends = try arena.dupe(Spend, asked.spends_held[0..asked.spend_count]),
    };
}

/// Puts the question to `subject`'s passives, its owner's cards, the Effects that can answer and
/// every other Unit's auras.
pub fn ask(reader: *const Reader, subject: ids.UnitId, question: *Question) void {
    askFrom(notify.engineLookup(), reader, subject, question);
}

fn tallyOf(
    reader: *const Reader,
    id: ids.UnitId,
    comptime asked: std.meta.Tag(Question),
) Tally {
    var tally: Tally = .{ .unit = id };
    const characteristic = @field(effect.Effect.Characteristic, @tagName(asked));
    addEffects(&tally, reader.unit(id).effects, characteristic);
    var question = @unionInit(Question, @tagName(asked), tally);
    ask(reader, id, &question);
    return @field(question, @tagName(asked));
}

fn addEffects(
    tally: *Tally,
    effects: []const effect.Effect,
    characteristic: effect.Effect.Characteristic,
) void {
    for (effects) |held| switch (held.kind) {
        .buff => |change| {
            if (change.characteristic == characteristic) tally.addBuff(change.amount);
        },
        .debuff => |change| {
            if (change.characteristic == characteristic) tally.addDebuff(change.amount);
        },
        .modifier => |change| {
            if (change.characteristic == characteristic) tally.addModifier(change.amount);
        },
        .weapon_keyword, .ability_defined, .tough, .dodge => {},
        .status_grant, .weapon_buff, .weapon_debuff => {},
    };
}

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

fn addGrantedKeywords(question: *WeaponQuestion, effects: []const effect.Effect) void {
    for (effects) |held| {
        const grant = switch (held.kind) {
            .weapon_keyword => |grant| grant,
            else => continue,
        };
        if (!names(question, grant.weapon, grant.phase)) continue;
        if (grant.first_only) {
            question.addKeywordOnce(grant.keyword, .{ .source = held.source, .lasts = null });
        } else question.addKeyword(grant.keyword);
    }
}

fn addWeaponChanges(question: *WeaponQuestion, effects: []const effect.Effect) void {
    for (effects) |held| {
        const changed, const buff = switch (held.kind) {
            .weapon_buff => |changed| .{ changed, true },
            .weapon_debuff => |changed| .{ changed, false },
            else => continue,
        };
        if (!names(question, changed.weapon, changed.phase)) continue;
        const added: OnceChange = .{ .change = changed.change, .buff = buff };
        if (changed.first_only) {
            question.changeOnce(added, .{ .source = held.source, .lasts = null });
        } else question.change(added);
    }
}

/// Whether a grant for this weapon name and Phase is for the weapon asked about.
fn names(question: *const WeaponQuestion, name: ?[]const u8, phase: ?effect.WeaponPhase) bool {
    if (phase) |wanted| {
        if (wanted != question.phase) return false;
    }
    const wanted = name orelse return true;
    return std.mem.eql(u8, wanted, question.name);
}

/// `ask` with the abilities' code from `lookup`, so tests can supply their own.
pub fn askWith(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    subject: ids.UnitId,
    question: *Question,
) void {
    askFrom(&lookup, reader, subject, question);
}

/// `askWith` for a lookup known only as the game runs. Nothing here allocates.
pub fn askFrom(
    lookup: *const abilities.Lookup,
    reader: *const Reader,
    subject: ids.UnitId,
    question: *Question,
) void {
    askSubject(lookup, reader, subject, question);
    askAuras(lookup, reader, subject, question);
}

fn askSubject(
    lookup: *const abilities.Lookup,
    reader: *const Reader,
    subject: ids.UnitId,
    question: *Question,
) void {
    const unit = reader.unit(subject);
    const version = reader.view.rules_version;
    // Rules 10.1: the same named ability counts once, however many cards print it.
    var asked: std.EnumSet(data.AbilityId) = .empty;
    // A Unit's own abilities are inactive in Reserves.
    if (unit.onBattlefield()) askUnit(lookup, reader, unit, .all, &asked, question);
    for (reader.view.players[unit.owner].cards, 0..) |held, index| {
        const owner: command.AbilityOwner = .{ .card = @intCast(index) };
        const holder: abilities.Holder = .{ .owner = .{ .player = unit.owner, .owner = owner } };
        const texts = switch (held.card) {
            .faction => |id| content.factionCard(version, id).abilities,
            .tactical => |id| content.tacticalCard(version, id).abilities,
            .creep => |id| content.creepCard(version, id).abilities,
        };
        askPassives(lookup, reader, holder, texts, .all, &asked, question);
    }
    // A spotter carries the Effect that another Unit's attack reads, and a target the Effect
    // that an attack on it reads: such an answer checks which Unit holds it.
    if (question.* == .range_origin) {
        for (reader.view.units) |*carrier| {
            if (!carrier.destroyed) askEffects(lookup, reader, carrier, .all, question);
        }
    } else askEffects(lookup, reader, unit, .all, question);
    if (targetOf(question, subject)) |target| {
        askEffects(lookup, reader, reader.unit(target), .all, question);
    }
}

/// The passives and Effects flagged `aura` on every other Unit on the battlefield, and the
/// tokens of such abilities. Every holder is asked, because only the answer knows whether it
/// reaches the subject: so an aura takes the highest, or adds with a method that counts its name
/// once. An aura's answer must return on any other kind of question before it asks the Reader
/// anything: what the Reader answers may itself ask the auras, without end.
fn askAuras(
    lookup: *const abilities.Lookup,
    reader: *const Reader,
    subject: ids.UnitId,
    question: *Question,
) void {
    const target = targetOf(question, subject);
    for (reader.view.units) |*other| {
        if (other.id == subject or !other.onBattlefield()) continue;
        var asked: std.EnumSet(data.AbilityId) = .empty;
        askUnit(lookup, reader, other, .auras, &asked, question);
        // Their Effects have been asked already.
        if (question.* == .range_origin or other.id == target) continue;
        askEffects(lookup, reader, other, .auras, question);
    }
    askTokens(lookup, reader, question);
}

fn askTokens(lookup: *const abilities.Lookup, reader: *const Reader, question: *Question) void {
    for (reader.view.tokens) |token| {
        const written = lookup(token.ability orelse continue);
        if (!written.aura) continue;
        const answer = written.answer orelse continue;
        answer(reader, .{ .token = token }, question);
    }
}

/// The other Unit a weapon question names, whose Effects are asked too.
fn targetOf(question: *const Question, subject: ids.UnitId) ?ids.UnitId {
    if (question.* != .weapon) return null;
    const target = question.weapon.target orelse return null;
    return if (target == subject) null else target;
}

const Which = enum { all, auras };

/// The passives of the Unit's card and of the upgrades it took.
fn askUnit(
    lookup: *const abilities.Lookup,
    reader: *const Reader,
    unit: *const Unit,
    which: Which,
    asked: *std.EnumSet(data.AbilityId),
    question: *Question,
) void {
    const profile = reader.profile(unit.id);
    const holder: abilities.Holder = .{
        .owner = .{ .player = unit.owner, .owner = .{ .unit = unit.id } },
    };
    askPassives(lookup, reader, holder, profile.abilities, which, asked, question);
    for (profile.upgrades) |upgrade| {
        const text = upgrade.ability orelse continue;
        if (std.mem.findScalar(data.UpgradeId, unit.upgrades, upgrade.id) == null) continue;
        askPassives(lookup, reader, holder, &.{text}, which, asked, question);
    }
}

fn askPassives(
    lookup: *const abilities.Lookup,
    reader: *const Reader,
    holder: abilities.Holder,
    texts: []const data.AbilityText,
    which: Which,
    asked: *std.EnumSet(data.AbilityId),
    question: *Question,
) void {
    for (texts) |text| {
        if (text.kind != .passive or asked.contains(text.id)) continue;
        asked.insert(text.id);
        const written = lookup(text.id);
        if (which == .auras and !written.aura) continue;
        const answer = written.answer orelse continue;
        answer(reader, holder, question);
    }
}

fn askEffects(
    lookup: *const abilities.Lookup,
    reader: *const Reader,
    carrier: *const Unit,
    which: Which,
    question: *Question,
) void {
    for (carrier.effects) |held| {
        const written = lookup(held.source);
        if (which == .auras and !written.aura) continue;
        const answer = written.answer orelse continue;
        answer(reader, .{ .effect = .{ .unit = carrier.id, .effect = held } }, question);
    }
}

const Fixture = struct {
    units: [2]Unit,
    view: @import("../game_view.zig").GameView,
    arena: std.heap.ArenaAllocator,
    scratch: @import("../query/Scratch.zig"),

    const models: [3]@import("../unit.zig").Model = @splat(.{
        .position = .{ .x = 100, .y = 100 },
        .base = .{ .circle = .{ .radius = 63 } },
        .damage = 0,
    });

    fn init(fixture: *Fixture, profile: data.UnitProfileId) void {
        const unit: Unit = .{
            .id = 1,
            .owner = 0,
            .profile = profile,
            .deployed = true,
            .models = &models,
        };
        fixture.units = .{ unit, unit };
        fixture.units[1].id = 2;
        fixture.arena = .init(std.testing.allocator);
        fixture.view = .{
            .rules_version = .current,
            .round = 1,
            .phase = .movement,
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &fixture.units,
            .decisions = &.{},
        };
    }

    fn reader(fixture: *Fixture) Reader {
        fixture.scratch = .{ .arena = fixture.arena.allocator() };
        return .{
            .view = &fixture.view,
            .arena = fixture.arena.allocator(),
            .scratch = &fixture.scratch,
        };
    }
};

fn buffOf(source: data.AbilityId, of: effect.Effect.Characteristic, amount: u8) effect.Effect {
    return .{ .source = source, .kind = .{ .buff = .{ .characteristic = of, .amount = amount } } };
}

fn debuffOf(source: data.AbilityId, of: effect.Effect.Characteristic, amount: u8) effect.Effect {
    const change: effect.Effect.Change = .{ .characteristic = of, .amount = amount };
    return .{ .source = source, .kind = .{ .debuff = change } };
}

test "a split Speed is the second value once one Model is left" {
    var fixture: Fixture = undefined;
    fixture.init(.marauder);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    try std.testing.expectEqual(4, speed(&reader, 1));
    fixture.units[0].models = Fixture.models[0..1];
    try std.testing.expectEqual(7, speed(&reader, 1));
}

test "R-046 the highest BUFF and the highest DEBUFF apply, and modifiers add" {
    var fixture: Fixture = undefined;
    fixture.init(.marauder);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    // Stimpack BUFF Speed (3) and Concussive Shells DEBUFF Speed (2).
    fixture.units[0].effects = &.{
        buffOf(.stimpack, .speed, 3),
        debuffOf(.concussive_shells, .speed, 2),
    };
    try std.testing.expectEqual(5, speed(&reader, 1));
    // FAQ: Wild Mutation and Glial Reconstitution are both BUFF Speed.
    fixture.units[0].effects = &.{
        buffOf(.wild_mutation, .speed, 2),
        buffOf(.glial_reconstitution, .speed, 3),
    };
    try std.testing.expectEqual(7, speed(&reader, 1));
    // FAQ: Accelerating Creep is a flat modifier, so it adds to the BUFF.
    fixture.units[0].effects = &.{
        buffOf(.wild_mutation, .speed, 2),
        .{
            .source = .speed_on_creep,
            .kind = .{ .modifier = .{ .characteristic = .speed, .amount = 1 } },
        },
    };
    try std.testing.expectEqual(7, speed(&reader, 1));
}

test "R-046 Speed stops at 0 and Target Numbers stay between 2 and 6" {
    var fixture: Fixture = undefined;
    fixture.init(.marauder);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    fixture.units[0].effects = &.{debuffOf(.concussive_shells, .speed, 9)};
    try std.testing.expectEqual(0, speed(&reader, 1));
    try std.testing.expectEqual(4, armour(&reader, 1));
    fixture.units[0].effects = &.{buffOf(.stimpack, .armour, 5)};
    try std.testing.expectEqual(2, armour(&reader, 1));
    fixture.units[0].effects = &.{debuffOf(.stimpack, .armour, 5)};
    try std.testing.expectEqual(6, armour(&reader, 1));
    fixture.units[0].effects = &.{buffOf(.stimpack, .evade, 1)};
    try std.testing.expectEqual(5, evade(&reader, 1));
}

test "Hit Points count upgrades, and Size follows BURROWED and SIEGE MODE" {
    var fixture: Fixture = undefined;
    fixture.init(.marauder);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    try std.testing.expectEqual(5, hitPoints(&reader, 1));
    fixture.units[0].upgrades = &.{.kinetic_foam};
    try std.testing.expectEqual(6, hitPoints(&reader, 1));
    try std.testing.expectEqual(2, size(&reader, 1));
    fixture.units[0].statuses.siege_mode = true;
    try std.testing.expectEqual(3, size(&reader, 1));
    fixture.units[0].statuses.burrowed = true;
    try std.testing.expectEqual(0, size(&reader, 1));
}

test "a weapon takes the keywords and changes of its Unit's Effects" {
    var fixture: Fixture = undefined;
    fixture.init(.marauder);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    fixture.units[0].effects = &.{
        .{
            .source = .stimpack,
            .kind = .{ .weapon_keyword = .{
                .weapon = "Quad K12",
                .keyword = .{ .precision = 2 },
            } },
        },
        buffOf(.wild_mutation, .hit, 1),
    };
    const carried = loadout.loadout(reader.profile(1), &.{.laser_targeting_systems}, 3);
    const gun = try weapon(&reader, 1, &carried.weapons[0], 2);
    try std.testing.expectEqual(2, gun.hit);
    try std.testing.expectEqual(3, gun.rate_of_attack);
    // Printed PIERCE, the upgrade's LONG RANGE and the Effect's PRECISION.
    try std.testing.expectEqual(3, gun.keywords.len);
    const strike = try weapon(&reader, 1, &carried.weapons[1], 2);
    try std.testing.expectEqual(0, strike.keywords.len);
}

fn countingAbility(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .passive, .answer = countAnswer };
}

fn countAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    switch (question.*) {
        .speed => |*tally| tally.addModifier(1),
        .range_origin => |*origin| switch (holder) {
            .effect => |held| origin.allowSpotter(held.unit, 800),
            .owner, .token => {},
        },
        else => {},
    }
}

test "passives are asked once per name, and only on the battlefield" {
    var fixture: Fixture = undefined;
    fixture.init(.marauder);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    const card = content.factionCard(.current, .terran_armed_forces);
    var passive_count: i16 = 0;
    for (card.abilities) |text| {
        if (text.kind == .passive) passive_count += 1;
    }
    var question: Question = .{ .speed = .{} };
    askWith(countingAbility, &reader, 1, &question);
    const own = question.speed.modifier;
    fixture.view.players[0].cards = &.{
        .{ .card = .{ .faction = card.id } },
        .{ .card = .{ .faction = card.id } },
    };
    question = .{ .speed = .{} };
    askWith(countingAbility, &reader, 1, &question);
    try std.testing.expectEqual(own + passive_count, question.speed.modifier);
    fixture.units[0].deployed = false;
    question = .{ .speed = .{} };
    askWith(countingAbility, &reader, 1, &question);
    try std.testing.expectEqual(passive_count, question.speed.modifier);
}

test "range may come from an Effect on another Unit" {
    var fixture: Fixture = undefined;
    fixture.init(.siege_tank);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    fixture.units[1].effects = &.{
        .{
            .source = .coordinated_strike,
            .from_unit = 1,
            .kind = .{ .ability_defined = .{ 0, 0 } },
        },
    };
    var question: Question = .{ .range_origin = .{
        .attacker = 1,
        .weapon_name = "Shock Cannon",
    } };
    askWith(countingAbility, &reader, 1, &question);
    try std.testing.expectEqual(1, question.range_origin.spotters().len);
    try std.testing.expectEqual(2, question.range_origin.spotters()[0].unit);
}

test "Spotters past the limit are not offered" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var origin: RangeOrigin = .{ .attacker = 1, .weapon_name = "Shock Cannon" };
    for (0..spotter_count_max + 1) |unit| origin.allowSpotter(@intCast(unit), 800);
    origin.allowSpotter(0, 900);
    try std.testing.expectEqual(spotter_count_max, origin.spotters().len);
    try std.testing.expectEqual(900, origin.spotters()[0].distance);
}

test "R-048 a DEBUFF changes the split Speed in use" {
    var fixture: Fixture = undefined;
    fixture.init(.marauder);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    fixture.units[0].effects = &.{debuffOf(.concussive_shells, .speed, 2)};
    try std.testing.expectEqual(2, speed(&reader, 1));
    fixture.units[0].models = Fixture.models[0..1];
    try std.testing.expectEqual(5, speed(&reader, 1));
}

test "keywords do not stack: the highest value of each is kept" {
    var question: WeaponQuestion = .{ .attacker = 1, .target = null, .name = "Quad K12" };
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
    var question: WeaponQuestion = .{ .attacker = 1, .target = null, .name = "Quad K12" };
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
    var question: WeaponQuestion = .{ .attacker = 1, .target = null, .name = "Quad K12" };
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
    var origin: RangeOrigin = .{ .attacker = 1, .weapon_name = "" };
    for (0..spotter_count_max + 2) |token| origin.allowTokenSpotter(@intCast(token), 100);
    origin.allowTokenSpotter(0, 200);
    try std.testing.expectEqual(spotter_count_max, origin.tokenSpotters().len);
    try std.testing.expectEqual(200, origin.tokenSpotters()[0].distance);
    try std.testing.expect(origin.token_spotters_dropped);
}
