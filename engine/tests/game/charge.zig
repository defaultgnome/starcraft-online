//! Game tests: the Charge Action, from `declare_charge` to the end of the move through `step`.

const std = @import("std");
const engine = @import("engine");
const GameScenario = engine.GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Point = engine.geometry.Point;
const Rejection = engine.Rejection;

const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

/// The Base radius of Roaches and Marauders.
const radius = 63;
/// Where the charging Leading Model stands.
const start: Point = .{ .x = 1000, .y = 1000 };

const Fight = struct {
    roaches: engine.UnitId,
    marauders: engine.UnitId,
};

/// Two Roaches (Speed 4) of player 0 facing one Marauder whose Base is `gap` away, in
/// player 0's turn of the Assault Phase.
fn begin(scenario: *GameScenario, gap: i32) !Fight {
    try scenario.phase(1, .assault);
    const roaches = try scenario.unit(0, .roach, 2, &.{});
    const marauders = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(roaches, &.{ start, .{ .x = start.x - 140, .y = start.y } });
    const x = start.x + 2 * radius + gap;
    try scenario.place(marauders, &.{.{ .x = x, .y = start.y }});
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    return .{ .roaches = roaches, .marauders = marauders };
}

fn declare(
    scenario: *GameScenario,
    unit: engine.UnitId,
    targets: []const engine.UnitId,
) !engine.StepResult {
    return scenario.command(0, .{ .declare_charge = .{ .unit = unit, .targets = targets } });
}

fn leaderOf(scenario: *const GameScenario, unit: engine.UnitId) Point {
    return scenario.unitOf(unit).models[0].position;
}

fn engaged(scenario: *GameScenario, unit: engine.UnitId) bool {
    return scenario.reader().engaged(unit);
}

/// Whether the action bar offers `unit` a Charge: never one the declaration would refuse.
fn offersCharge(scenario: *const GameScenario, unit: engine.UnitId) bool {
    const actions = engine.legalActions(scenario.view(), unit);
    return std.mem.findScalar(engine.ActionKind, actions, .charge) != null;
}

test "R-049 a declared Charge rolls a D6 onto Speed and asks the charger for the move" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    // Engagement Range is 1": 6.5" of travel is needed.
    const fight = try begin(&scenario, 750);
    try scenario.forceDice(&.{3});
    const events = (try declare(&scenario, fight.roaches, &.{fight.marauders})).accepted;

    try expectEqual(fight.roaches, events[0].unit_activated.unit);
    try expectEqual(fight.marauders, events[2].charge_declared.targets[0]);
    const asked = scenario.view().decisionTop().?.charge_move;
    try expectEqual(0, asked.player);
    try expectEqual(fight.roaches, asked.unit);
    try expectEqual(700, asked.distance);
}

test "the view tells the charger its declared Leading Model and the targets still standing" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 750);
    const second = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(second, &.{.{ .x = start.x + 2 * radius + 750, .y = start.y + 200 }});
    try scenario.forceDice(&.{6});
    _ = (try scenario.command(0, .{ .declare_charge = .{
        .unit = fight.roaches,
        .targets = &.{ fight.marauders, second },
        .leader = 1,
    } })).accepted;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const charger = try engine.view(arena.allocator(), &scenario.state, 0);
    try expectEqual(1, charger.charge.?.leader);
    try expectEqual(fight.roaches, charger.charge.?.unit);
    try expectEqual(2, charger.charge.?.targets.len);
    try expectEqual(fight.marauders, charger.charge.?.targets[0]);
    try expectEqual(second, charger.charge.?.targets[1]);
    // Only the charger is told.
    try expect((try engine.view(arena.allocator(), &scenario.state, 1)).charge == null);

    try scenario.destroy(fight.marauders, &.{0}, true);
    const left = try engine.view(arena.allocator(), &scenario.state, 0);
    try expectEqual(1, left.charge.?.targets.len);
    try expectEqual(second, left.charge.?.targets[0]);
}

test "R-050 a Charge whose roll falls short fails: the Unit stays and its Activation ends" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 750);
    try scenario.forceDice(&.{2});
    const events = (try declare(&scenario, fight.roaches, &.{fight.marauders})).accepted;

    var failed = false;
    for (events) |event| {
        if (event == .charge_failed) failed = true;
    }
    try expect(failed);
    try expectEqual(start, leaderOf(&scenario, fight.roaches));
    try expectEqual(.assault, scenario.unitOf(fight.roaches).activated_in.?);
    try expectEqual(1, scenario.view().decisions.len);
    try expectEqual(1, scenario.view().decisionTop().?.activation.player);
    try expectEqual(0, scenario.resolvingCount());
}

test "a Run naming a way to arrive is refused: only a Deploy arrives" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 750);
    const via: engine.Command = .{ .run = .{
        .unit = fight.roaches,
        .to = start,
        .via = .{ .faction_indicator = .{ .token = 1 } },
    } };
    try expectEqual(Rejection.not_eligible_now, (try scenario.command(0, via)).rejected);
}

test "charge_move takes the Leading Model into Engagement and brings the Followers" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 750);
    try scenario.forceDice(&.{3});
    _ = try declare(&scenario, fight.roaches, &.{fight.marauders});
    const to: Point = .{ .x = start.x + 700, .y = start.y };
    _ = (try scenario.command(0, .{ .charge_move = .{ .to = to } })).accepted;

    try expectEqual(to, leaderOf(&scenario, fight.roaches));
    try expect(engaged(&scenario, fight.roaches));
    const follower = scenario.unitOf(fight.roaches).models[1].position;
    try expect(follower.x > start.x);
    try expectEqual(.assault, scenario.unitOf(fight.roaches).activated_in.?);
    try expectEqual(0, scenario.resolvingCount());
}

test "charge_move is refused beyond the rolled distance, short of a target or off the table" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 750);
    try scenario.forceDice(&.{3});
    _ = try declare(&scenario, fight.roaches, &.{fight.marauders});
    const cases = [_]struct { to: Point, why: Rejection }{
        .{ .to = .{ .x = start.x + 701, .y = start.y }, .why = .path_too_long },
        .{ .to = .{ .x = start.x + 600, .y = start.y }, .why = .end_illegal },
        .{ .to = .{ .x = -5, .y = start.y }, .why = .end_illegal },
    };
    for (cases) |case| {
        const result = try scenario.command(0, .{ .charge_move = .{ .to = case.to } });
        try expectEqual(case.why, result.rejected);
    }
    try expectEqual(700, scenario.view().decisionTop().?.charge_move.distance);
}

test "charge_move may not end within Engagement Range of an undeclared enemy" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 750);
    const bystander = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(bystander, &.{.{ .x = start.x + 700, .y = start.y + 200 }});
    try scenario.forceDice(&.{3});
    _ = try declare(&scenario, fight.roaches, &.{fight.marauders});
    const to: Point = .{ .x = start.x + 700, .y = start.y };
    const result = try scenario.command(0, .{ .charge_move = .{ .to = to } });
    try expectEqual(Rejection.end_illegal, result.rejected);
}

test "a timeout at charge_move makes the engine's own Charge move" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 750);
    try scenario.forceDice(&.{3});
    _ = try declare(&scenario, fight.roaches, &.{fight.marauders});
    _ = (try scenario.command(0, .timeout)).accepted;

    try expect(engaged(&scenario, fight.roaches));
    try expectEqual(1, scenario.view().decisions.len);
    try expectEqual(0, scenario.resolvingCount());
}

test "a multi-Charge needs the Leading Model Engaged with every target" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 500);
    const second = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(second, &.{.{ .x = start.x + 626, .y = start.y + 250 }});
    try scenario.forceDice(&.{6});
    _ = (try declare(&scenario, fight.roaches, &.{ fight.marauders, second })).accepted;
    const one_only: Point = .{ .x = start.x + 500, .y = start.y - 100 };
    const short = try scenario.command(0, .{ .charge_move = .{ .to = one_only } });
    try expectEqual(Rejection.end_illegal, short.rejected);
    const both: Point = .{ .x = start.x + 500, .y = start.y + 125 };
    _ = (try scenario.command(0, .{ .charge_move = .{ .to = both } })).accepted;
    try expect(engaged(&scenario, second));
    try expect(engaged(&scenario, fight.marauders));
}

test "R-089 a Charge no roll could complete against every target is refused" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    // Speed 4 + 6 and 1" of Engagement Range reach 11".
    const fight = try begin(&scenario, 1150);
    const result = try declare(&scenario, fight.roaches, &.{fight.marauders});
    try expectEqual(Rejection.charge_targets_illegal, result.rejected);

    // Each of two near targets could be reached, but no one end Engages both.
    const behind = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(behind, &.{.{ .x = start.x - 800, .y = start.y }});
    try scenario.place(fight.marauders, &.{.{ .x = start.x + 626, .y = start.y }});
    const both = try declare(&scenario, fight.roaches, &.{ fight.marauders, behind });
    try expectEqual(Rejection.charge_targets_illegal, both.rejected);
}

test "a Charge declares at most 8 targets" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 500);
    var targets: [9]engine.UnitId = undefined;
    targets[0] = fight.marauders;
    for (targets[1..], 1..) |*target, index| {
        target.* = try scenario.unit(1, .marauder, 1, &.{});
        const y = start.y + 200 * @as(i32, @intCast(index));
        try scenario.place(target.*, &.{.{ .x = start.x + 626, .y = y }});
    }
    const over = try declare(&scenario, fight.roaches, &targets);
    try expectEqual(Rejection.target_illegal, over.rejected);
    // At the limit the targets are looked at: no one end Engages all of these.
    const at = try declare(&scenario, fight.roaches, targets[0..8]);
    try expectEqual(Rejection.charge_targets_illegal, at.rejected);
}

test "a BURROWED Unit cannot Charge and has no Charge targets" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 500);
    const roaches = fight.roaches;
    try scenario.apply(.{ .status_changed = .{
        .unit = roaches,
        .status = .burrowed,
        .on = true,
    } });
    try expect(!offersCharge(&scenario, roaches));
    const result = try declare(&scenario, roaches, &.{fight.marauders});
    try expectEqual(Rejection.not_eligible_now, result.rejected);
    const arena = scenario.arena.allocator();
    const found = try engine.query.chargeTargets(arena, scenario.view(), roaches);
    try expectEqual(0, found.len);
}

test "a Charge names enemy ground Units on the battlefield, each once" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 500);
    const flier = try scenario.unit(1, .raven, 1, &.{});
    try scenario.place(flier, &.{.{ .x = start.x, .y = start.y + 500 }});
    const reserves = try scenario.unit(1, .marauder, 1, &.{});
    const cases = [_][]const engine.UnitId{
        &.{},
        &.{flier},
        &.{reserves},
        &.{fight.roaches},
        &.{99},
        &.{ fight.marauders, fight.marauders },
    };
    for (cases) |targets| {
        const result = try declare(&scenario, fight.roaches, targets);
        try expectEqual(Rejection.charge_targets_illegal, result.rejected);
    }
}

test "a Flying Unit cannot Charge" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 500);
    const flier = try scenario.unit(0, .raven, 1, &.{});
    try scenario.place(flier, &.{.{ .x = start.x, .y = start.y + 500 }});
    try expect(!offersCharge(&scenario, flier));
    try expect(offersCharge(&scenario, fight.roaches));
    const result = try declare(&scenario, flier, &.{fight.marauders});
    try expectEqual(Rejection.not_eligible_now, result.rejected);
}

test "an Engaged Unit cannot Charge" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 50);
    try expect(!offersCharge(&scenario, fight.roaches));
    const result = try declare(&scenario, fight.roaches, &.{fight.marauders});
    try expectEqual(Rejection.unit_engaged, result.rejected);
}

test "chargeTargets leaves out Units no roll could reach" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 1050);
    const far = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(far, &.{.{ .x = start.x + 2500, .y = start.y }});
    const arena = scenario.arena.allocator();
    const found = try engine.query.chargeTargets(arena, scenario.view(), fight.roaches);
    try std.testing.expectEqualSlices(engine.UnitId, &.{fight.marauders}, found);
}

test "chargeOptions says the die face each Model needs to lead into a target" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    // Speed 4, 6.5" of travel from the front Roach: a 3. The back one must go round.
    const fight = try begin(&scenario, 750);
    const far = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(far, &.{.{ .x = start.x + 2500, .y = start.y }});
    const arena = scenario.arena.allocator();
    const found = try engine.query.chargeOptions(arena, scenario.view(), fight.roaches, &.{});

    try expectEqual(1, found.len);
    try expectEqual(fight.marauders, found[0].unit);
    try expectEqual(2, found[0].needs.len);
    try expectEqual(3, found[0].needs[0].?);
    try expect(found[0].needs[1] == null or found[0].needs[1].? > 3);
}

test "R-050 a Charge led by a Model further back fails on a roll the front one would make" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 750);
    try scenario.forceDice(&.{3});
    const events = (try scenario.command(0, .{ .declare_charge = .{
        .unit = fight.roaches,
        .targets = &.{fight.marauders},
        .leader = 1,
    } })).accepted;

    var failed = false;
    for (events) |event| {
        if (event == .charge_failed) failed = true;
    }
    try expect(failed);
}

test "chargeOptions gives the die face for one end Engaged with every chosen target" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario, 700);
    const second = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(second, &.{.{ .x = start.x + 2 * radius + 700, .y = start.y + 400 }});
    const arena = scenario.arena.allocator();
    const chosen: []const engine.UnitId = &.{fight.marauders};

    // Alone: a 2 for the first, a 3 for the second. One end Engaging both needs more.
    const alone = try engine.query.chargeOptions(arena, scenario.view(), fight.roaches, &.{});
    try expectEqual(2, alone[0].needs[0].?);
    try expectEqual(3, alone[1].needs[0].?);
    const added = try engine.query.chargeOptions(arena, scenario.view(), fight.roaches, chosen);
    try expectEqual(2, added[0].needs[0].?);
    try expectEqual(4, added[1].needs[0].?);
    const both: []const engine.UnitId = &.{ fight.marauders, second };
    const joint = try engine.query.chargeOptions(arena, scenario.view(), fight.roaches, both);
    try expectEqual(4, joint[0].needs[0].?);
    try expectEqual(4, joint[1].needs[0].?);

    try scenario.forceDice(&.{3});
    const events = (try declare(&scenario, fight.roaches, both)).accepted;
    var failed = false;
    for (events) |event| {
        if (event == .charge_failed) failed = true;
    }
    try expect(failed);
}
