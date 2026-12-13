//! Game tests: the Pylon and the Khalai card that sets it.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");

const khalai: engine.CardState = .{ .card = .{ .faction = .khalai } };
const pylon_x = 1500;
const pylon_y = 1500;

fn radiusOf(profile: @import("data").UnitProfileId) i32 {
    return engine.base_size.fixtureRadius(profile);
}

/// A Zealot at (500, 500) that has used Pylon Warp-In to set the Pylon at (1500, 1500).
fn warped(s: *GameScenario, enemy: ?engine.geometry.Point) !engine.UnitId {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    try s.deal(0, &.{khalai});
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(500, 500)} });
    if (enemy) |place| _ = try s.put(1, .zergling, .{ .at = &.{place} });
    try terran_support.beginHeroTurn(s, zealot, .movement);
    return zealot;
}

fn warpIn(s: *GameScenario, zealot: engine.UnitId, to: engine.geometry.Point) !engine.StepResult {
    return s.use(.{
        .unit = zealot,
        .ability = .pylon_warp_in,
        .owner = .{ .card = 0 },
        .path = .{ .to = to },
    });
}

test "Pylon Warp-In: sets a Pylon, and no second one while it stands" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const zealot = try warped(&s, null);
    try expect(try warpIn(&s, zealot, at(pylon_x, pylon_y)) == .accepted);
    try expectEqual(.pylon, s.view().units[s.view().units.len - 1].profile);
    try expect((try warpIn(&s, zealot, at(2500, 2500))) == .rejected);
    // #79: players are not offered it, so the browser may end their Unit Turn. The engine's own
    // list, which R-053 reads, keeps it, so that stored command logs replay.
    try s.apply(.round_cleaned_up);
    const other = try s.put(0, .zealot, .{ .at = &.{at(700, 500)} });
    const reader = s.reader();
    const counted = try engine.query.usableAbilitiesOf(&reader, other);
    try expect(offersWarpIn(counted));
    const listed = try engine.query.usableAbilities(s.arena.allocator(), s.view(), other);
    try expect(!offersWarpIn(listed));
}

fn offersWarpIn(options: []const engine.query.AbilityOption) bool {
    for (options) |option| {
        if (option.ability == .pylon_warp_in) return true;
    }
    return false;
}

test "Pylon Warp-In: refused within 10 inches of an Enemy model" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const gap = 1000 - 1 + radiusOf(.zergling) + radiusOf(.pylon);
    const zealot = try warped(&s, at(pylon_x + gap, pylon_y));
    try expect((try warpIn(&s, zealot, at(pylon_x, pylon_y))) == .rejected);
}

fn deployed(unit: engine.UnitId, pylon: engine.UnitId, to: engine.geometry.Point) engine.Command {
    const contact = pylon_x + radiusOf(.pylon) + radiusOf(.zealot);
    return .{ .deploy = .{
        .unit = unit,
        .from = at(contact, pylon_y),
        .to = to,
        .via = .{ .entry_unit = .{ .unit = pylon, .enabler = .{ .unit = pylon } } },
    } };
}

test "Pylon Warp Conduit: off in the Round the Pylon is set, once per Round after" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const zealot = try warped(&s, null);
    try expect(try warpIn(&s, zealot, at(pylon_x, pylon_y)) == .accepted);
    const pylon = s.view().units[s.view().units.len - 1].id;
    try expect(s.reader().setThisRound(pylon));
    const first = try s.unit(0, .zealot, 1, &.{});
    const second = try s.unit(0, .zealot, 1, &.{});
    const early = try s.command(0, deployed(first, pylon, at(1900, pylon_y)));
    try expect(early == .rejected);
    try s.apply(.round_cleaned_up);
    try s.activation(.movement, 0);
    try expect((try s.command(0, deployed(first, pylon, at(1900, pylon_y)))) == .accepted);
    try s.decide(.{ .activation = .{ .player = 0 } });
    const again = try s.command(0, deployed(second, pylon, at(1900, 1250)));
    try expectEqual(.ability_used_up, again.rejected);
}

/// What Khalai Ingenuity takes off a 2-cost ability of `user`.
fn reduction(s: *GameScenario, user: engine.UnitId) u8 {
    const reader = s.reader();
    var question: engine.rules.question.Question = .{ .ability_cost = .{
        .unit = user,
        .ability = .charge,
        .cost = 2,
    } };
    engine.rules.ask.ask(&reader, user, &question);
    return question.ability_cost.reduction;
}

fn spent(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .effect_added = .{ .unit = unit, .effect = .{
        .source = .khalai_ingenuity,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_round,
    } } });
}

test "Khalai Ingenuity: 1 off a cost within 4 inches of the Pylon, once per Round per player" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const pylon = try s.put(0, .pylon, .{ .at = &.{at(pylon_x, pylon_y)} });
    const near = try s.put(0, .zealot, .{ .at = &.{at(pylon_x + 400, pylon_y)} });
    const far = try s.put(0, .zealot, .{ .at = &.{at(pylon_x + 1500, pylon_y)} });
    const enemy = try s.put(1, .zealot, .{ .at = &.{at(pylon_x, pylon_y + 400)} });
    _ = pylon;
    try expectEqual(1, reduction(&s, near));
    try expectEqual(0, reduction(&s, far));
    try expectEqual(0, reduction(&s, enemy));
    // An opponent's use does not use up mine.
    try spent(&s, enemy);
    try expectEqual(1, reduction(&s, near));
    try spent(&s, near);
    try expectEqual(0, reduction(&s, near));
}
