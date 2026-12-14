//! Game tests: the Actions a Unit is offered, and what SIEGE MODE forbids.

const std = @import("std");
const engine = @import("engine");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const expectEqual = std.testing.expectEqual;
const ActionKind = engine.ActionKind;

const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

fn expectActions(
    scenario: *const GameScenario,
    unit: engine.UnitId,
    expected: []const ActionKind,
) !void {
    const found = engine.legalActions(scenario.view(), unit);
    try std.testing.expectEqualSlices(ActionKind, expected, found);
}

fn siege(scenario: *GameScenario, unit: engine.UnitId) !void {
    const on: engine.Event = .{
        .status_changed = .{ .unit = unit, .status = .siege_mode, .on = true },
    };
    try scenario.apply(on);
}

test "Disengage is offered to an Engaged Unit only" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try scenario.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const free = try scenario.put(0, .marine, .{ .at = &.{at(3000, 1000)} });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    try scenario.activation(.movement, 0);
    try expectActions(&scenario, marine, &.{ .move, .disengage, .hold });
    try expectActions(&scenario, free, &.{ .move, .hold });
}

test "Ranged Attack is offered to a Unit with an Assault weapon only" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const zergling = try scenario.put(0, .zergling, .{ .at = &.{at(1000, 1000)} });
    const marine = try scenario.put(0, .marine, .{ .at = &.{at(3000, 1000)} });
    try scenario.activation(.assault, 0);
    try expectActions(&scenario, zergling, &.{ .run, .hold, .charge });
    try expectActions(&scenario, marine, &.{ .run, .hold, .ranged_attack, .charge });
}

test "SIEGE MODE: no Move, Disengage, Run or Charge is offered or taken" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const tank = try scenario.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const marine = try scenario.put(1, .marine, .{ .at = &.{at(1400, 1000)} });
    try siege(&scenario, tank);

    try scenario.activation(.movement, 0);
    try expectActions(&scenario, tank, &.{.hold});
    const path: engine.Command.UnitPath = .{ .unit = tank, .to = at(900, 1000) };
    for ([_]engine.Command{ .{ .move = path }, .{ .disengage = path } }) |command| {
        const result = try scenario.command(0, command);
        try expectEqual(.not_eligible_now, result.rejected);
    }

    try scenario.activation(.assault, 0);
    try expectActions(&scenario, tank, &.{ .hold, .ranged_attack });
    const run = try scenario.command(0, .{ .run = path });
    try expectEqual(.not_eligible_now, run.rejected);
    const charge = try scenario.command(0, .{
        .declare_charge = .{ .unit = tank, .targets = &.{marine} },
    });
    try expectEqual(.not_eligible_now, charge.rejected);
}

test "R-202 an ability neither moves a sieged Unit nor charges with it" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const tank = try scenario.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const marine = try scenario.put(1, .marine, .{ .at = &.{at(1800, 1000)} });
    try siege(&scenario, tank);
    try scenario.unitTurn(.assault, tank);

    var ctx = scenario.ctx(0, .stimpack);
    const moved = ctx.performMove(tank, .{ .leader = 0, .to = at(900, 1000) }, 200);
    try expectEqual(.not_eligible_now, try GameScenario.refusal(&ctx, moved));
    var charging = scenario.ctx(0, .stimpack);
    const charged = charging.declareCharge(.{ .unit = tank, .targets = &.{marine} });
    try expectEqual(.not_eligible_now, try GameScenario.refusal(&charging, charged));
    try ctx.moveDirectly(.{
        .unit = tank,
        .target = .{ .unit = marine },
        .direction = .towards,
        .distance = 300,
    });
    try expectEqual(at(1000, 1000), scenario.unitOf(tank).models[0].position);
}
