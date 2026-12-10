//! Game tests: the Summoned Unit cards of the Zerg Faction and the abilities that set them
//! (Roachling Infestation, Underdeveloped Claws).

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");

fn radiusOf(profile: @import("data").UnitProfileId) i32 {
    return engine.base_size.fixtureRadius(profile);
}

const cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .zerg_swarm } },
    .{ .card = .{ .tactical = .lair } },
};

/// A Corpser at (2000, 1500) that has used Roachling Infestation beside itself.
fn infest(s: *GameScenario, corpser: engine.UnitId) !engine.StepResult {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    try s.deal(0, cards);
    try terran_support.beginHeroTurn(s, corpser, .movement);
    return s.use(.{
        .unit = corpser,
        .ability = .roachling_infestation,
        .payment = &.{ 0, 1 },
        .path = .{ .to = at(2000 + radiusOf(.corpser) + radiusOf(.roachling), 1500) },
    });
}

test "Roachling Infestation: SUMMON brings 3 Roachlings beside the Corpser (R-173)" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const corpser = try s.put(0, .corpser, .{ .at = &.{at(2000, 1500)} });
    try expect(try infest(&s, corpser) == .accepted);
    const units = s.view().units;
    const roachlings = units[units.len - 1];
    try expectEqual(.roachling, roachlings.profile);
    try expectEqual(3, roachlings.models.len);
    try expectEqual(corpser, roachlings.summoned_by.?);
}

test "Underdeveloped Claws: a Roachling cannot gain BURROWED" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const roachling = try s.put(0, .roachling, .{ .at = &.{at(2000, 1500)} });
    var ctx = s.ctx(0, .roachling_infestation);
    try ctx.addStatus(roachling, .burrowed);
    try expect(!s.unitOf(roachling).statuses.burrowed);
}

const kerrigan: engine.CardState = .{ .card = .{ .faction = .kerrigans_swarm } };
const worm_x = 1500;
const worm_y = 1500;

fn dropped(unit: engine.UnitId, worm: engine.UnitId, to: engine.geometry.Point) engine.Command {
    const contact = worm_x + radiusOf(.omega_worm) + radiusOf(.roach);
    return .{ .deploy = .{
        .unit = unit,
        .from = at(contact, worm_y),
        .to = to,
        .via = .{ .entry_unit = .{ .unit = worm, .enabler = .{ .unit = worm } } },
    } };
}

fn muster(s: *GameScenario) !void {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    try s.deal(0, &.{kerrigan});
}

/// A Roach that has set the Omega Worm with Omega Network at (1500, 1500).
fn networked(s: *GameScenario) !engine.UnitId {
    try muster(s);
    const roach = try s.put(0, .roach, .{ .at = &.{at(500, 500)} });
    try terran_support.beginHeroTurn(s, roach, .movement);
    try expect(try s.use(.{
        .unit = roach,
        .ability = .omega_network,
        .owner = .{ .card = 0 },
        .path = .{ .to = at(worm_x, worm_y) },
    }) == .accepted);
    return s.view().units[s.view().units.len - 1].id;
}

test "Omega Network: sets an Omega Worm, and no second one while it stands" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    _ = try networked(&s);
    try expectEqual(.omega_worm, s.view().units[s.view().units.len - 1].profile);
    const roach = s.view().units[0].id;
    const again = try s.use(.{
        .unit = roach,
        .ability = .omega_network,
        .owner = .{ .card = 0 },
        .path = .{ .to = at(2500, 2500) },
    });
    try expect(again == .rejected);
}

test "Omega Network: the Worm set this Round brings no Unit in" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const worm = try networked(&s);
    try expect(s.reader().setThisRound(worm));
    const unit = try s.unit(0, .roach, 2, &.{});
    try expect((try s.command(0, dropped(unit, worm, at(1900, worm_y)))) == .rejected);
}

test "Omega Worm Network: its Base is an Entry Edge for a combined Supply of 2 each Round" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    try muster(&s);
    try s.activation(.movement, 0);
    const worm = try s.put(0, .omega_worm, .{ .at = &.{at(worm_x, worm_y)} });
    // Two Roaches are a Supply of 1.
    const first = try s.unit(0, .roach, 2, &.{});
    const second = try s.unit(0, .roach, 2, &.{});
    const third = try s.unit(0, .roach, 2, &.{});
    try expect((try s.command(0, dropped(first, worm, at(1900, worm_y)))) == .accepted);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect((try s.command(0, dropped(second, worm, at(1900, 1250)))) == .accepted);
    try s.decide(.{ .activation = .{ .player = 0 } });
    const over = try s.command(0, dropped(third, worm, at(1900, 1000)));
    try expectEqual(.not_enough_supply, over.rejected);
}

test "R-175 the Omega Worm set this Round has no Detection and is no Source of Creep" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const worm = try s.put(0, .omega_worm, .{ .at = &.{at(worm_x, worm_y)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(worm_x + 400, worm_y)} });
    const own = try s.put(0, .zergling, .{ .at = &.{at(worm_x, worm_y + 400)} });
    const reader = s.reader();
    var question: engine.rules.question.Question = .{ .detection = .{ .unit = enemy } };
    engine.rules.ask.ask(&reader, enemy, &question);
    try expect(question.detection.detected);
    try expect(reader.onCreep(own));
    try s.apply(.{ .effect_added = .{ .unit = worm, .effect = .{
        .source = .omega_network,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_round,
    } } });
    const later = s.reader();
    var again: engine.rules.question.Question = .{ .detection = .{ .unit = enemy } };
    engine.rules.ask.ask(&later, enemy, &again);
    try expect(!again.detection.detected);
    try expect(!later.onCreep(own));
}
