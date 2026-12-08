//! Game tests: moves that differ from the ordinary rules. Tokens here; the abilities that change
//! a move are proved with test-only abilities in `engine/src/actions/movement_rules_test.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Point = engine.geometry.Point;

const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

/// One Unit of player 0 at (1000, 1000) facing a token at (1500, 1000), player 0 to act.
fn begin(
    scenario: *GameScenario,
    profile: data.UnitProfileId,
    kind: engine.Token.Kind,
) !engine.UnitId {
    const unit = try scenario.unit(0, profile, 1, &.{});
    try scenario.place(unit, &.{at(1000, 1000)});
    const enemy = try scenario.unit(1, .marine, 1, &.{});
    try scenario.place(enemy, &.{at(4000, 3000)});
    try scenario.apply(.{ .token_added = .{
        .id = 9,
        .kind = kind,
        .owner = 1,
        .from_unit = enemy,
        .circle = .{ .centre = at(1500, 1000), .radius = 100 },
    } });
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    return unit;
}

fn moveTo(scenario: *GameScenario, unit: engine.UnitId, to: Point) !engine.StepResult {
    return scenario.command(0, .{ .move = .{ .unit = unit, .to = to } });
}

test "7.3.1 a Move crosses a token but does not end on it" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try begin(&scenario, .marine, .creep_tumor);
    const onto = try moveTo(&scenario, marine, at(1550, 1000));
    try expectEqual(engine.Rejection.end_illegal, onto.rejected);
    const result = try moveTo(&scenario, marine, at(1700, 1000));
    try expect(result == .accepted);
    try expectEqual(1, scenario.state.public.tokens.len);
}

test "a Force Field stops a Size 2 Move straight across it" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try begin(&scenario, .marine, .force_field);
    // The way round it is longer than the lone Marine's 7 inches.
    const result = try moveTo(&scenario, marine, at(1690, 1000));
    try expectEqual(engine.Rejection.path_blocked, result.rejected);
    try expectEqual(1, scenario.state.public.tokens.len);
}

test "a Size 3 Move across a Force Wall removes it" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const immortal = try begin(&scenario, .immortal, .force_wall);
    const result = try moveTo(&scenario, immortal, at(1700, 1000));
    try expect(result == .accepted);
    var removed = false;
    for (result.accepted) |event| {
        if (event == .token_removed) removed = event.token_removed.id == 9;
    }
    try expect(removed);
    try expectEqual(0, scenario.state.public.tokens.len);
}
