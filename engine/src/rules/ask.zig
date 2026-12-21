//! Puts a question to the abilities: a Unit's passives, its owner's cards, the Effects that
//! can answer and every other Unit's auras. Rules 10.1: the same named ability counts once,
//! however many cards print it.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const content = @import("../content.zig");
const owners = @import("../abilities/owner.zig");
const ids = @import("../ids.zig");
const notify = @import("../abilities/notify.zig");
const question_file = @import("question.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Unit = @import("../unit.zig").Unit;
const Question = question_file.Question;
const Answer = @typeInfo(@FieldType(abilities.Ability, "answer")).optional.child;

/// Hard limit: answers that run inside another answer's Reader calls (an aura's answer that asks
/// the Reader before it returns on other kinds of question). Only a bug in an answer reaches it.
/// The deepest nesting seen in the tests, replays and a 60 second fuzz run is 2 (only the test
/// below nests; the content never answers inside an answer deeper than 1). This is twice that.
pub const answer_depth_max = 4;

/// The one place an ability's `answer` is called. The Reader it gets is a copy that is one answer
/// deeper, so every nested ask passes through here and one counter bounds them all.
pub fn answerAt(
    answer: Answer,
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    std.debug.assert(reader.answer_depth < answer_depth_max);
    // Copying the Reader is deliberate: the Board scratch sits behind a pointer, so the
    // copy shares it and only `answer_depth` differs.
    var deeper = reader.*;
    deeper.answer_depth += 1;
    answer(&deeper, holder, question);
}

/// Puts the question to `subject`'s passives, its owner's cards, the Effects that can answer and
/// every other Unit's auras.
pub fn ask(reader: *const Reader, subject: ids.UnitId, question: *Question) void {
    askSubject(reader, subject, question);
    askAuras(reader, subject, question);
}

/// The Unit's own passives alone, each named ability once (rules 10.1): in Reserves they answer
/// only for what they say works there, which `ask` leaves out.
pub fn askOwn(
    reader: *const Reader,
    subject: ids.UnitId,
    question: *Question,
) void {
    var asked: std.EnumSet(data.AbilityId) = .empty;
    askUnit(reader, reader.unit(subject), .all, &asked, question);
}

fn askSubject(
    reader: *const Reader,
    subject: ids.UnitId,
    question: *Question,
) void {
    const unit = reader.unit(subject);
    const version = reader.view.rules_version;
    // Rules 10.1: the same named ability counts once, however many cards print it.
    var asked: std.EnumSet(data.AbilityId) = .empty;
    // A Unit's own abilities are inactive in Reserves.
    if (unit.onBattlefield()) askUnit(reader, unit, .all, &asked, question);
    for (reader.view.players[unit.owner].cards, 0..) |held, index| {
        const owner: command.AbilityOwner = .{ .card = @intCast(index) };
        const holder: abilities.Holder = .{ .owner = .{ .player = unit.owner, .owner = owner } };
        const texts = owners.cardAbilities(version, held.card);
        askPassives(reader, holder, texts, .all, &asked, question);
    }
    // A spotter carries the Effect that another Unit's attack reads, and a target the Effect
    // that an attack on it reads: such an answer checks which Unit holds it.
    if (question.* == .range_origin) {
        for (reader.view.units) |*carrier| {
            if (!carrier.destroyed) askEffects(reader, carrier, .all, question);
        }
    } else askEffects(reader, unit, .all, question);
    if (targetOf(question, subject)) |target| {
        askEffects(reader, reader.unit(target), .all, question);
    }
}

/// The passives and Effects flagged `aura` on every other Unit on the battlefield, and the
/// tokens of such abilities. Every holder is asked, because only the answer knows whether it
/// reaches the subject: so an aura takes the highest, or adds with a method that counts its name
/// once. An aura's answer must return on any other kind of question before it asks the Reader
/// anything: what the Reader answers may itself ask the auras, without end.
fn askAuras(
    reader: *const Reader,
    subject: ids.UnitId,
    question: *Question,
) void {
    const target = targetOf(question, subject);
    for (reader.view.units) |*other| {
        if (other.id == subject or !other.onBattlefield()) continue;
        var asked: std.EnumSet(data.AbilityId) = .empty;
        askUnit(reader, other, .auras, &asked, question);
        // Their Effects have been asked already.
        if (question.* == .range_origin or other.id == target) continue;
        askEffects(reader, other, .auras, question);
    }
    askTokens(reader, question);
}

pub fn askTokens(reader: *const Reader, question: *Question) void {
    for (reader.view.tokens) |token| {
        const written = reader.lookup(token.ability orelse continue);
        if (!written.aura) continue;
        const answer = written.answer orelse continue;
        answerAt(answer, reader, .{ .token = token }, question);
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
    askPassives(reader, holder, profile.abilities, which, asked, question);
    for (profile.upgrades) |upgrade| {
        const text = upgrade.ability orelse continue;
        if (std.mem.findScalar(data.UpgradeId, unit.upgrades, upgrade.id) == null) continue;
        askPassives(reader, holder, &.{text}, which, asked, question);
    }
}

fn askPassives(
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
        const written = reader.lookup(text.id);
        if (which == .auras and !written.aura) continue;
        const answer = written.answer orelse continue;
        answerAt(answer, reader, holder, question);
    }
}

pub fn askEffects(
    reader: *const Reader,
    carrier: *const Unit,
    which: Which,
    question: *Question,
) void {
    for (carrier.effects) |held| {
        const written = reader.lookup(held.source);
        if (which == .auras and !written.aura) continue;
        const answer = written.answer orelse continue;
        answerAt(answer, reader, .{ .effect = .{ .unit = carrier.id, .effect = held } }, question);
    }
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
    var reader = fixture.reader();
    reader.lookup = &countingAbility;
    const card = content.factionCard(.current, .terran_armed_forces);
    var passive_count: i16 = 0;
    for (card.abilities) |text| {
        if (text.kind == .passive) passive_count += 1;
    }
    var question: Question = .{ .speed = .{} };
    ask(&reader, 1, &question);
    const own = question.speed.modifier;
    fixture.view.players[0].cards = &.{
        .{ .card = .{ .faction = card.id } },
        .{ .card = .{ .faction = card.id } },
    };
    question = .{ .speed = .{} };
    ask(&reader, 1, &question);
    try std.testing.expectEqual(own + passive_count, question.speed.modifier);
    fixture.units[0].deployed = false;
    question = .{ .speed = .{} };
    ask(&reader, 1, &question);
    try std.testing.expectEqual(passive_count, question.speed.modifier);
}

test "range may come from an Effect on another Unit" {
    var fixture: Fixture = undefined;
    fixture.init(.siege_tank);
    defer fixture.arena.deinit();
    var reader = fixture.reader();
    reader.lookup = &countingAbility;
    fixture.units[1].effects = &.{
        .{
            .source = .coordinated_strike,
            .from_unit = 1,
            .kind = .{ .ability_defined = .{ 0, 0 } },
        },
    };
    var question: Question = .{ .range_origin = .{
        .attacker = 1,
        .weapon = .shock_cannon,
    } };
    ask(&reader, 1, &question);
    try std.testing.expectEqual(1, question.range_origin.spotters().len);
    try std.testing.expectEqual(2, question.range_origin.spotters()[0].unit);
}

fn depthAbility(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .passive, .answer = depthAnswer };
}

/// A `.speed` answer records how deep it runs; an `.armour` answer asks `.speed` of Unit 1 and
/// records what that answer saw.
fn depthAnswer(reader: *const Reader, _: abilities.Holder, question: *Question) void {
    switch (question.*) {
        .speed => |*tally| tally.addBuff(reader.answer_depth),
        .armour => |*tally| {
            var nested: Question = .{ .speed = .{} };
            ask(reader, 1, &nested);
            tally.addBuff(nested.speed.buff);
        },
        else => {},
    }
}

/// Any card that prints a passive.
fn passiveProfile() data.UnitProfileId {
    for (content.tables(.current).units) |profile| {
        for (profile.abilities) |text| {
            if (text.kind == .passive) return profile.id;
        }
    }
    unreachable;
}

// The assert on `answer_depth_max` panics, so no test drives it.
test "an answer runs one deep, and an answer inside an answer two" {
    var fixture: Fixture = undefined;
    fixture.init(passiveProfile());
    defer fixture.arena.deinit();
    var reader = fixture.reader();
    reader.lookup = &depthAbility;
    var direct: Question = .{ .speed = .{} };
    ask(&reader, 1, &direct);
    try std.testing.expectEqual(1, direct.speed.buff);
    var nested: Question = .{ .armour = .{} };
    ask(&reader, 1, &nested);
    try std.testing.expectEqual(2, nested.armour.buff);
    try std.testing.expectEqual(0, reader.answer_depth);
}

/// Every kind of question about two Units of one card, as the engine's own code would ask it.
fn expectEveryQuestionAnswers(reader: *const Reader, weapon: data.WeaponId) !void {
    const questions: [23]Question = .{
        .{ .speed = .{} },
        .{ .armour = .{} },
        .{ .evade = .{} },
        .{ .hit_points = .{} },
        .{ .weapon = .{ .attacker = 1, .target = 2, .id = weapon } },
        .{ .evade_granted = .{ .defender = 2, .attacker = 1 } },
        .{ .may_target = .{ .attacker = 1, .target = 2, .weapon = weapon } },
        .{ .range_origin = .{ .attacker = 1, .weapon = weapon } },
        .{ .target_keywords = .{ .defender = 2, .attacker = 1 } },
        .{ .evade_roll = .{ .defender = 2, .attacker = 1 } },
        .{ .ability_cost = .{ .unit = 1, .ability = @fromBackingInt(@intCast(0)), .cost = 1 } },
        .{ .objective_supply = .{ .unit = 1 } },
        .{ .disengage_supply = .{ .unit = 1 } },
        .{ .disengage_penalty = .{ .unit = 1 } },
        .{ .charge_roll = .{ .unit = 1 } },
        .{ .impact = .{ .attacker = 1, .target = 2 } },
        .{ .movement_rules = .{ .unit = 1 } },
        .{ .coherency = .{ .unit = 1 } },
        .{ .usable_in_reserves = .{ .unit = 1, .ability = @fromBackingInt(@intCast(0)) } },
        .{ .targeting_grant = .{ .attacker = 1, .target = 2, .weapon = weapon } },
        .{ .detection = .{ .unit = 1 } },
        .{ .token_speed = .{ .unit = 1, .tally = .{} } },
        .{ .range_origin = .{ .attacker = 2, .weapon = weapon } },
    };
    // The assert in `answerAt` panics past `answer_depth_max`, which fails the test.
    for (questions) |asked| {
        var question = asked;
        ask(reader, 1, &question);
        ask(reader, 2, &question);
    }
}

test "no kind of question nests answers past the limit, for any card" {
    for (content.tables(.current).units) |profile| {
        var fixture: Fixture = undefined;
        fixture.init(profile.id);
        defer fixture.arena.deinit();
        const reader = fixture.reader();
        const weapon = if (profile.weapons.len > 0) profile.weapons[0].id else .strike;
        try expectEveryQuestionAnswers(&reader, weapon);
        fixture.units[1].owner = 1;
        try expectEveryQuestionAnswers(&reader, weapon);
    }
}

test "no kind of question nests answers past the limit, with each card seated" {
    const tables = content.tables(.current);
    // A Unit of each kind, so a card's passive meets the Units it names.
    for (tables.units) |profile| {
        var fixture: Fixture = undefined;
        fixture.init(profile.id);
        defer fixture.arena.deinit();
        const weapon = if (profile.weapons.len > 0) profile.weapons[0].id else .strike;
        for (tables.faction_cards) |card| {
            try expectSeated(&fixture, weapon, .{ .faction = card.id });
        }
        for (tables.tactical_cards) |card| {
            try expectSeated(&fixture, weapon, .{ .tactical = card.id });
        }
        for (tables.creep_cards) |card| {
            try expectSeated(&fixture, weapon, .{ .creep = card.id });
        }
        for (tables.virus_cards) |card| {
            try expectSeated(&fixture, weapon, .{ .virus = card.id });
        }
    }
}

/// `card` is player 0's only card, and both Units are asked as theirs and as another's.
fn expectSeated(fixture: *Fixture, weapon: data.WeaponId, card: player_file.CardRef) !void {
    fixture.seat(0, card);
    const reader = fixture.reader();
    fixture.units[1].owner = 0;
    try expectEveryQuestionAnswers(&reader, weapon);
    fixture.units[1].owner = 1;
    try expectEveryQuestionAnswers(&reader, weapon);
}

const player_file = @import("../player.zig");
const Fixture = @import("reader_fixture.zig").Fixture;
