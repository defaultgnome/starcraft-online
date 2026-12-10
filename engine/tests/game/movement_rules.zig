//! Game tests: moves that differ from the ordinary rules. Tokens here; the abilities that change
//! a move are proved with test-only abilities in `engine/src/actions/movement_rules_test.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Point = engine.geometry.Point;

const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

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
    try expectEqual(1, scenario.view().tokens.len);
}

test "a Force Field stops a Size 2 Move straight across it" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try begin(&scenario, .marine, .force_field);
    // The way round it is longer than the lone Marine's 7 inches.
    const result = try moveTo(&scenario, marine, at(1690, 1000));
    try expectEqual(engine.Rejection.path_blocked, result.rejected);
    try expectEqual(1, scenario.view().tokens.len);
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
    try expectEqual(0, scenario.view().tokens.len);
}

fn displacementToken(scenario: *GameScenario, owner: u8, centre: Point) !void {
    try scenario.apply(.{ .token_added = .{
        .id = 9,
        .kind = .shade,
        .owner = owner,
        .from_unit = null,
        .circle = .{ .centre = centre, .radius = 100 },
        .displacement = true,
    } });
}

test "DISPLACEMENT: a Move ending on the token sets it in Base contact with the Leading Model" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try scenario.unit(0, .marine, 1, &.{});
    try scenario.place(marine, &.{at(1000, 1000)});
    const enemy = try scenario.unit(1, .marine, 1, &.{});
    try scenario.place(enemy, &.{at(4000, 3000)});
    try displacementToken(&scenario, 1, at(1500, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const result = try moveTo(&scenario, marine, at(1550, 1000));
    try expect(result == .accepted);
    const leader = scenario.unitOf(marine).models[0];
    try expectEqual(at(1550, 1000), leader.position);
    const token = scenario.view().tokens[0];
    const dx: i64 = token.circle.centre.x - leader.position.x;
    const dy: i64 = token.circle.centre.y - leader.position.y;
    const reach: i64 = token.circle.radius + leader.base.circle.radius;
    try expect(dx * dx + dy * dy >= reach * reach);
    try expect(dx * dx + dy * dy <= (reach + 2) * (reach + 2));
}

test "DISPLACEMENT: a token the move does not end on stays" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try scenario.unit(0, .marine, 1, &.{});
    try scenario.place(marine, &.{at(1000, 1000)});
    const enemy = try scenario.unit(1, .marine, 1, &.{});
    try scenario.place(enemy, &.{at(4000, 3000)});
    try displacementToken(&scenario, 1, at(1500, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try expect((try moveTo(&scenario, marine, at(1700, 1000))) == .accepted);
    try expectEqual(at(1500, 1000), scenario.view().tokens[0].circle.centre);
}

/// The token is in Base contact with `leader` (to the rounding of a spot) and clear of it.
fn expectBeside(scenario: *const GameScenario, leader: engine.Model) !void {
    const token = scenario.view().tokens[0];
    const dx: i64 = token.circle.centre.x - leader.position.x;
    const dy: i64 = token.circle.centre.y - leader.position.y;
    const reach: i64 = token.circle.radius + leader.base.circle.radius;
    try expect(dx * dx + dy * dy >= reach * reach);
    try expect(dx * dx + dy * dy <= (reach + 2) * (reach + 2));
}

test "DISPLACEMENT: a contact spot a model holds is skipped for the nearest free one" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try scenario.unit(0, .marine, 1, &.{});
    try scenario.place(marine, &.{at(1550, 1500)});
    const enemy = try scenario.unit(1, .marine, 1, &.{});
    try scenario.place(enemy, &.{at(4000, 3000)});
    const blocker = try scenario.unit(0, .marine, 1, &.{});
    // Where the token would go, straight towards where it lay.
    try scenario.place(blocker, &.{at(1387, 1000)});
    try displacementToken(&scenario, 1, at(1500, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try expect((try moveTo(&scenario, marine, at(1550, 1000))) == .accepted);
    const leader = scenario.unitOf(marine).models[0];
    try expectBeside(&scenario, leader);
    const token = scenario.view().tokens[0].circle;
    try expect(!engine.geometry.circlesOverlap(token, .{
        .centre = at(1387, 1000),
        .radius = leader.base.circle.radius,
    }));
}

test "DISPLACEMENT: with no room for the token it stays where it lay" {
    const small: engine.Battlefield = .{ .width = 400, .height = 400, .terrain = &.{} };
    var scenario = GameScenario.init(small);
    defer scenario.deinit();
    const marine = try scenario.unit(0, .marine, 1, &.{});
    try scenario.place(marine, &.{at(110, 200)});
    try displacementToken(&scenario, 1, at(275, 200));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try expect((try moveTo(&scenario, marine, at(200, 200))) == .accepted);
    try expectEqual(at(275, 200), scenario.view().tokens[0].circle.centre);
}

test "DISPLACEMENT: a Follower may not end on the token" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marines = try scenario.unit(0, .marine, 2, &.{});
    try scenario.place(marines, &.{ at(1000, 1000), at(1000, 874) });
    const enemy = try scenario.unit(1, .marine, 1, &.{});
    try scenario.place(enemy, &.{at(4000, 3000)});
    try displacementToken(&scenario, 1, at(1000, 1400));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const result = try scenario.command(0, .{ .move = .{
        .unit = marines,
        .to = at(1000, 1126),
        .followers = &.{at(1000, 1400)},
    } });
    try expect(result == .rejected);
    try expectEqual(at(1000, 1000), scenario.unitOf(marines).models[0].position);
}

test "DISPLACEMENT: a Charge ending on the token sets it beside the Leading Model" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    try scenario.phase(1, .assault);
    const roaches = try scenario.unit(0, .roach, 1, &.{});
    const marauders = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(roaches, &.{at(1000, 1000)});
    try scenario.place(marauders, &.{at(1876, 1000)});
    try displacementToken(&scenario, 1, at(1700, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try scenario.forceDice(&.{3});
    const declared: engine.Command = .{ .declare_charge = .{
        .unit = roaches,
        .targets = &.{marauders},
    } };
    _ = try scenario.command(0, declared);
    const result = try scenario.command(0, .{ .charge_move = .{ .to = at(1700, 1000) } });
    try expect(result == .accepted);
    try expectBeside(&scenario, scenario.unitOf(roaches).models[0]);
}

test "DISPLACEMENT: a Deploy ending on the token sets it aside before the Reactions" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    try scenario.apply(.{ .deployment_set = .acropolis });
    try scenario.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try scenario.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    const marines = try scenario.unit(0, .marine, 0, &.{});
    const enemy = try scenario.unit(1, .marine, 1, &.{});
    try scenario.place(enemy, &.{at(3000, 2000)});
    var unplaced = scenario.unitOf(marines).*;
    unplaced.model_count_starting = 1;
    try scenario.replaceUnit(unplaced);
    try displacementToken(&scenario, 1, at(900, 400));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const result = try scenario.command(0, .{ .deploy = .{
        .unit = marines,
        .from = at(900, -63),
        .to = at(900, 337),
    } });
    try expect(result == .accepted);
    try expectBeside(&scenario, scenario.unitOf(marines).models[0]);
    var moved_at: ?usize = null;
    var offered_at: ?usize = null;
    var landed = false;
    for (result.accepted, 0..) |event, index| {
        if (event == .token_moved) moved_at = index;
        if (event == .leading_model_moved) landed = true;
        if (event == .decision_pushed and landed and offered_at == null) offered_at = index;
    }
    try expect(moved_at != null);
    if (offered_at) |offered| try expect(moved_at.? < offered);
}

/// A Point Defense Drone (Gliding: DISPLACEMENT) of `owner` at `centre`.
fn drone(scenario: *GameScenario, owner: u8, centre: Point) !engine.UnitId {
    return scenario.put(owner, .point_defense_drone, .{ .at = &.{centre} });
}

/// The drone is in Base contact with `leader` (to the rounding of a spot) and clear of it.
fn expectDroneBeside(scenario: *const GameScenario, id: engine.UnitId, leader: engine.Model) !void {
    const model = scenario.unitOf(id).models[0];
    const dx: i64 = model.position.x - leader.position.x;
    const dy: i64 = model.position.y - leader.position.y;
    const reach: i64 = model.base.circle.radius + leader.base.circle.radius;
    try expect(dx * dx + dy * dy >= reach * reach);
    try expect(dx * dx + dy * dy <= (reach + 2) * (reach + 2));
}

test "R-198 Gliding: a Marine ending its Move on a Point Defense Drone sets the drone aside" {
    for ([_]u8{ 0, 1 }) |owner| {
        var scenario = GameScenario.init(table);
        defer scenario.deinit();
        const marine = try scenario.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
        _ = try scenario.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
        const glider = try drone(&scenario, owner, at(1500, 1000));
        try scenario.decide(.{ .activation = .{ .player = 0 } });
        try expect((try moveTo(&scenario, marine, at(1550, 1000))) == .accepted);
        const leader = scenario.unitOf(marine).models[0];
        try expectEqual(at(1550, 1000), leader.position);
        try expectDroneBeside(&scenario, glider, leader);
        // Nearest to where it stood: on the near side.
        try expect(scenario.unitOf(glider).models[0].position.x < 1550);
    }
}

test "Gliding: a Move that does not end on the drone leaves it" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try scenario.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    const glider = try drone(&scenario, 0, at(1500, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try expect((try moveTo(&scenario, marine, at(1700, 1000))) == .accepted);
    try expectEqual(at(1500, 1000), scenario.unitOf(glider).models[0].position);
}

test "Gliding: a Follower cannot end on the drone" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marines = try scenario.put(0, .marine, .{ .at = &.{ at(1000, 1000), at(1000, 874) } });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    _ = try drone(&scenario, 0, at(1000, 1400));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const result = try scenario.command(0, .{ .move = .{
        .unit = marines,
        .to = at(1000, 1126),
        .followers = &.{at(1000, 1400)},
    } });
    try expect(result == .rejected);
}

test "R-198 Gliding: a contact spot a model holds is skipped for the nearest free one" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try scenario.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    _ = try scenario.put(0, .marine, .{ .at = &.{at(1387, 1000)} });
    const glider = try drone(&scenario, 0, at(1500, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try expect((try moveTo(&scenario, marine, at(1550, 1000))) == .accepted);
    const leader = scenario.unitOf(marine).models[0];
    try expectDroneBeside(&scenario, glider, leader);
    const where = scenario.unitOf(glider).models[0];
    try expect(!engine.geometry.circlesOverlap(.{
        .centre = at(1387, 1000),
        .radius = leader.base.circle.radius,
    }, .{ .centre = where.position, .radius = where.base.circle.radius }));
}

test "R-198 Gliding: an enemy Flying Leading Model may have the drone set in contact with it" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const raven = try scenario.put(0, .raven, .{ .at = &.{at(1000, 1000)} });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    const glider = try drone(&scenario, 1, at(1500, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try expect((try moveTo(&scenario, raven, at(1550, 1000))) == .accepted);
    try expectDroneBeside(&scenario, glider, scenario.unitOf(raven).models[0]);
}

test "R-198 Gliding: two drones under one Leading Model end apart, clear of each other" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try scenario.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    const first = try drone(&scenario, 0, at(1530, 1000));
    const second = try drone(&scenario, 0, at(1570, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try expect((try moveTo(&scenario, marine, at(1550, 1000))) == .accepted);
    const leader = scenario.unitOf(marine).models[0];
    try expectDroneBeside(&scenario, first, leader);
    try expectDroneBeside(&scenario, second, leader);
    const a = scenario.unitOf(first).models[0];
    const b = scenario.unitOf(second).models[0];
    try expect(!engine.geometry.circlesOverlap(
        .{ .centre = a.position, .radius = a.base.circle.radius },
        .{ .centre = b.position, .radius = b.base.circle.radius },
    ));
}

test "R-198 Gliding: a Disengage ending on the drone sets it aside" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const marine = try scenario.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(1000 + 2 * 63, 1000)} });
    const glider = try drone(&scenario, 0, at(1500, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const result = try scenario.command(0, .{ .disengage = .{
        .unit = marine,
        .to = at(1500, 1000),
    } });
    try expect(result == .accepted);
    try expectDroneBeside(&scenario, glider, scenario.unitOf(marine).models[0]);
}

test "Gliding: a Charge ending on the drone sets it beside the Leading Model" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    try scenario.phase(1, .assault);
    const roaches = try scenario.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const marauders = try scenario.put(1, .marauder, .{ .at = &.{at(1876, 1000)} });
    const glider = try drone(&scenario, 1, at(1700, 1000));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try scenario.forceDice(&.{3});
    _ = try scenario.command(0, .{ .declare_charge = .{
        .unit = roaches,
        .targets = &.{marauders},
    } });
    const result = try scenario.command(0, .{ .charge_move = .{ .to = at(1700, 1000) } });
    try expect(result == .accepted);
    try expectDroneBeside(&scenario, glider, scenario.unitOf(roaches).models[0]);
}

test "Gliding: a Deploy ending on the drone sets it aside" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    try scenario.apply(.{ .deployment_set = .acropolis });
    try scenario.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try scenario.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    const marines = try scenario.unit(0, .marine, 0, &.{});
    _ = try scenario.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    var unplaced = scenario.unitOf(marines).*;
    unplaced.model_count_starting = 1;
    try scenario.replaceUnit(unplaced);
    const glider = try drone(&scenario, 0, at(900, 400));
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const result = try scenario.command(0, .{ .deploy = .{
        .unit = marines,
        .from = at(900, -63),
        .to = at(900, 337),
    } });
    try expect(result == .accepted);
    try expectDroneBeside(&scenario, glider, scenario.unitOf(marines).models[0]);
}
