//! A Unit's Characteristics as upgrades, effects and passives change them. Order (R-046):
//! printed, upgrades, the sum of modifiers, the highest BUFF, the highest DEBUFF, the clamp.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const abilities = @import("../abilities.zig");
const content = @import("../content.zig");
const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const keyword_math = @import("../attack/keywords.zig");
const loadout = @import("loadout.zig");
const notify = @import("../abilities/notify.zig");
const ask_file = @import("ask.zig");
const question_file = @import("question.zig");
const tally_file = @import("tally.zig");
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const Reader = @import("../abilities/reader.zig").Reader;
const Unit = @import("../unit.zig").Unit;
pub const ask = ask_file.ask;
const askEffects = ask_file.askEffects;
const askTokens = ask_file.askTokens;

const SurgeDice = @typeInfo(@FieldType(content.Weapon, "surge_dice")).optional.child;

/// The Size of a Unit with the SIEGE MODE Status (Mode Transformation).
const siege_mode_size = 3;

// Until the callers import `question`, `ask` and `tally` themselves.
pub const AbilityCost = question_file.AbilityCost;
pub const AttackKind = question_file.AttackKind;
pub const ChargeRoll = question_file.ChargeRoll;
pub const Coherency = question_file.Coherency;
pub const Detection = question_file.Detection;
pub const DisengagePenalty = question_file.DisengagePenalty;
pub const EvadeRoll = question_file.EvadeRoll;
pub const Grant = question_file.Grant;
pub const Impact = question_file.Impact;
pub const Kept = question_file.Kept;
pub const MovementRules = question_file.MovementRules;
pub const OnceChange = question_file.OnceChange;
pub const Question = question_file.Question;
pub const RangeOrigin = question_file.RangeOrigin;
pub const Spend = question_file.Spend;
pub const SupplyBonus = question_file.SupplyBonus;
pub const TargetKeywords = question_file.TargetKeywords;
pub const TargetRule = question_file.TargetRule;
pub const TargetingGrant = question_file.TargetingGrant;
pub const TokenSpeed = question_file.TokenSpeed;
pub const UsableInReserves = question_file.UsableInReserves;
pub const WeaponQuestion = question_file.WeaponQuestion;
pub const once_change_count_max = question_file.once_change_count_max;
pub const spend_count_max = question_file.spend_count_max;
pub const spotter_count_max = question_file.spotter_count_max;
pub const weapon_keyword_count_max = question_file.weapon_keyword_count_max;
pub const Tally = tally_file.Tally;
pub const clampTargetNumber = tally_file.clampTargetNumber;
pub const askWith = ask_file.askWith;
pub const askFrom = ask_file.askFrom;
pub const askOwn = ask_file.askOwn;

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
    const carried = reader.loadout(id);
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

/// What the defender brings against an attack's dice: its TOUGH and DODGE Effects, then what the
/// abilities answer. The highest of each counts.
pub fn targetKeywords(reader: *const Reader, asked: TargetKeywords) TargetKeywords {
    var question: Question = .{ .target_keywords = asked };
    const held = &question.target_keywords;
    for (reader.unit(asked.defender).effects) |carried| switch (carried.kind) {
        .tough => |amount| held.addTough(amount),
        .dodge => |amount| held.addDodge(amount),
        .buff, .debuff, .modifier, .weapon_keyword, .ability_defined => {},
        .status_grant, .weapon_buff, .weapon_debuff => {},
    };
    ask(reader, asked.defender, &question);
    return question.target_keywords;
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

fn toughAnswer(_: *const Reader, _: abilities.Holder, question: *Question) void {
    switch (question.*) {
        .target_keywords => |*held| {
            held.addTough(2);
            held.addDodge(2);
        },
        else => {},
    }
}

fn toughAbility(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .passive, .answer = toughAnswer };
}

test "target keywords take the highest of the Effect and the answer" {
    var fixture: Fixture = undefined;
    fixture.init(.marauder);
    defer fixture.arena.deinit();
    const reader = fixture.reader();
    const effects: [2]effect.Effect = .{
        .{ .source = .concussive_shells, .kind = .{ .tough = 1 } },
        .{ .source = .concussive_shells, .kind = .{ .dodge = 3 } },
    };
    fixture.units[1].effects = &effects;
    const asked: TargetKeywords = .{ .defender = 2, .attacker = 1 };
    const plain = targetKeywords(&reader, asked);
    try std.testing.expectEqual(1, plain.tough);
    try std.testing.expectEqual(3, plain.dodge);
    // The answer is asked of the defender's Effects: an Effect whose source answers.
    fixture.units[1].effects = &.{
        .{ .source = .concussive_shells, .kind = .{ .tough = 1 } },
        .{ .source = .stimpack, .kind = .{ .ability_defined = .{ 0, 0 } } },
    };
    var question: Question = .{ .target_keywords = asked };
    ask_file.askWith(toughAbility, &reader, 2, &question);
    try std.testing.expectEqual(2, question.target_keywords.tough);
    try std.testing.expectEqual(2, question.target_keywords.dodge);
}

const Fixture = @import("reader_fixture.zig").Fixture;
