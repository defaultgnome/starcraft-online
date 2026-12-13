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

/// The Roach's centre when its Base touches the Omega Worm's, on the Worm's right.
fn touching() engine.geometry.Point {
    return at(worm_x + radiusOf(.omega_worm) + radiusOf(.roach), worm_y);
}

/// An Omega Worm of player 0 and a Roach of `owner` 3 inches off its right (a Raven, which no
/// enemy ground Model keeps out, for player 1), in `owner`'s turn.
fn approach(s: *GameScenario, owner: engine.PlayerId, phase: engine.Phase) !engine.UnitId {
    try muster(s);
    _ = try s.put(0, .omega_worm, .{ .at = &.{at(worm_x, worm_y)} });
    const far = at(touching().x + 300, worm_y);
    const roach = try s.put(owner, if (owner == 0) .roach else .raven, .{ .at = &.{far} });
    // Another Unit to activate, so that the Phase goes on.
    _ = try s.put(0, .roach, .{ .at = &.{at(3000, 3000)} });
    try s.activation(phase, owner);
    return roach;
}

fn asked(s: *const GameScenario) bool {
    const top = s.view().decisionTop() orelse return false;
    return top == .choice and top.choice.kind == .generic;
}

test "Omega Worm Network: a Unit whose Leading Model ends its Move in contact may return" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const roach = try approach(&s, 0, .movement);
    try expect((try s.command(0, .{ .move = .{ .unit = roach, .to = touching() } })) == .accepted);
    try expect(asked(&s));
    try terran_support.damaged(&s, roach, 1);
    try expect((try s.command(0, .{ .choose = .{ .option = 1 } })) == .accepted);
    try expect(!s.unitOf(roach).onBattlefield());
    try expectEqual(1, s.unitOf(roach).damage);
    try expect(s.unitOf(roach).activated_in != null);
    try expectEqual(.activation, std.meta.activeTag(s.view().decisionTop().?));
}

test "Omega Worm Network: by default the Unit stays" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const roach = try approach(&s, 0, .movement);
    try expect((try s.command(0, .{ .move = .{ .unit = roach, .to = touching() } })) == .accepted);
    try expect(asked(&s));
    // Only the chooser's view names each option.
    const named = (try engine.view(s.arena.allocator(), &s.state, 0)).choice_options;
    try expectEqual(2, named.len);
    try expectEqual(engine.ChoiceOption{ .stay = roach }, named[0]);
    try expectEqual(engine.ChoiceOption{ .return_to_reserves = roach }, named[1]);
    try expectEqual(0, (try engine.view(s.arena.allocator(), &s.state, 1)).choice_options.len);
    try expect((try s.command(0, .timeout)) == .accepted);
    try expect(s.unitOf(roach).onBattlefield());
}

test "Omega Worm Network: a Run ending in contact may return the Unit too" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const roach = try approach(&s, 0, .assault);
    try expect((try s.command(0, .{ .run = .{ .unit = roach, .to = touching() } })) == .accepted);
    try expect(asked(&s));
    try expect((try s.command(0, .{ .choose = .{ .option = 1 } })) == .accepted);
    try expect(!s.unitOf(roach).onBattlefield());
}

test "Omega Worm Network: nothing is asked when the Move ends out of contact" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const roach = try approach(&s, 0, .movement);
    const near = at(touching().x + 100, worm_y);
    try expect((try s.command(0, .{ .move = .{ .unit = roach, .to = near } })) == .accepted);
    try expect(!asked(&s));
}

test "Omega Worm Network: nothing is asked for an Enemy Unit" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const raven = try approach(&s, 1, .movement);
    const to = at(worm_x + radiusOf(.omega_worm) + radiusOf(.raven), worm_y);
    try expect((try s.command(1, .{ .move = .{ .unit = raven, .to = to } })) == .accepted);
    try expect(!asked(&s));
}

test "Omega Worm Network: nothing is asked when only a Follower touches the Worm" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    try muster(&s);
    _ = try s.put(0, .omega_worm, .{ .at = &.{at(worm_x, worm_y)} });
    const gap = 2 * radiusOf(.roach);
    const x = touching().x + 300;
    const roaches = try s.put(0, .roach, .{ .at = &.{ at(x, worm_y + gap), at(x, worm_y) } });
    try s.activation(.movement, 0);
    const result = try s.command(0, .{ .move = .{
        .unit = roaches,
        .to = at(touching().x, worm_y + gap),
        .followers = &.{touching()},
    } });
    try expect(result == .accepted);
    try expect(!asked(&s));
}

test "R-175 Omega Worm Network: no return in the Round the Worm is set" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const worm = try networked(&s);
    try expect(s.reader().setThisRound(worm));
    const roach = try s.put(0, .roach, .{ .at = &.{at(touching().x + 300, worm_y)} });
    s.clearPending();
    try s.activation(.movement, 0);
    try expect((try s.command(0, .{ .move = .{ .unit = roach, .to = touching() } })) == .accepted);
    try expect(!asked(&s));
}

test "Omega Worm Network: a Charge ending in contact with the Worm is not offered" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const roach = try approach(&s, 0, .assault);
    // The Roach starts above the contact spot; the enemy stands in contact with that spot.
    var above = s.unitOf(roach).*;
    const models = try s.arena.allocator().dupe(engine.Model, above.models);
    models[0].position = at(touching().x, worm_y + 300);
    above.models = models;
    try s.replaceUnit(above);
    const reach = touching().x + radiusOf(.roach) + radiusOf(.marauder);
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(reach, worm_y)} });
    try s.forceDice(&.{6});
    try expect((try s.command(0, .{ .declare_charge = .{
        .unit = roach,
        .targets = &.{enemy},
    } })) == .accepted);
    try expect((try s.command(0, .{ .charge_move = .{ .to = touching() } })) == .accepted);
    try expect(!asked(&s));
}

test "Omega Worm Network: a Disengage ending in contact with the Worm is offered" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const roach = try approach(&s, 0, .movement);
    const far = s.unitOf(roach).models[0].position;
    const next = far.x + radiusOf(.roach) + radiusOf(.marauder);
    _ = try s.put(1, .marauder, .{ .at = &.{at(next, worm_y)} });
    const way: engine.Command = .{ .disengage = .{ .unit = roach, .to = touching() } };
    try expect((try s.command(0, way)) == .accepted);
    try expect(asked(&s));
}
