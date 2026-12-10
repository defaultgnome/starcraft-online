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
