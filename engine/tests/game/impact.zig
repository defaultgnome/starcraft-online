//! Game tests: the Charge Roll and IMPACT.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Event = engine.Event;
const Point = engine.geometry.Point;
const Rejection = engine.Rejection;

const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

/// Where the charging Leading Model stands.
const start: Point = .{ .x = 1000, .y = 1000 };
/// An end in Base contact with both Marauders.
const between: Point = .{ .x = 1610, .y = 1125 };
/// A Follower in Base contact with the Leading Model and the first Marauder only.
const behind: Point = .{ .x = 1509, .y = 1049 };

const Fight = struct {
    roaches: engine.UnitId,
    first: engine.UnitId,
    second: engine.UnitId,
};

/// Two Roaches (Speed 4, IMPACT (2) 4+) of player 0 and two Marauders of player 1 that one
/// end Engages both of, in player 0's turn of the Assault Phase.
fn begin(scenario: *GameScenario) !Fight {
    try scenario.phase(1, .assault);
    const roaches = try scenario.unit(0, .roach, 2, &.{});
    const first = try scenario.unit(1, .marauder, 1, &.{});
    const second = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(roaches, &.{ start, .{ .x = start.x - 140, .y = start.y } });
    try scenario.place(first, &.{.{ .x = 1626, .y = 1000 }});
    try scenario.place(second, &.{.{ .x = 1626, .y = 1250 }});
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    return .{ .roaches = roaches, .first = first, .second = second };
}

/// Declares the Charge on both Marauders with a roll of 6.
fn declareBoth(scenario: *GameScenario, fight: Fight) !void {
    try scenario.forceDice(&.{6});
    const declared = try scenario.command(0, .{ .declare_charge = .{
        .unit = fight.roaches,
        .targets = &.{ fight.first, fight.second },
    } });
    _ = declared.accepted;
}

fn moveBetween(scenario: *GameScenario, impact: []const u16) !engine.StepResult {
    return scenario.command(0, .{ .charge_move = .{
        .to = between,
        .followers = &.{behind},
        .impact = impact,
    } });
}

/// The IMPACT Hit Rolls among `events`.
fn impactRolls(events: []const Event) ![]const Event.DiceRolled {
    var found: std.ArrayList(Event.DiceRolled) = .empty;
    for (events) |event| {
        if (event != .dice_rolled or event.dice_rolled.purpose != .impact) continue;
        try found.append(std.testing.allocator, event.dice_rolled);
    }
    return found.toOwnedSlice(std.testing.allocator);
}

fn expectImpactDice(events: []const Event, counts: []const usize, target_number: u4) !void {
    const rolls = try impactRolls(events);
    defer std.testing.allocator.free(rolls);
    try expectEqual(counts.len, rolls.len);
    for (counts, rolls) |count, roll| {
        try expectEqual(count, roll.results.len);
        try expectEqual(target_number, roll.target_number.?);
    }
}

test "worked example p22: the charger splits IMPACT dice between the Units it Engaged" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario);
    try declareBoth(&scenario, fight);
    // Every IMPACT die misses: no Armour Roll follows.
    try scenario.forceDice(&.{ 1, 1, 1, 1 });
    // The Follower is in the ranks of the first Marauder only, so it takes at most 3 of the 4.
    const events = (try moveBetween(&scenario, &.{ 3, 1 })).accepted;
    try expectImpactDice(events, &.{ 3, 1 }, 4);
}

/// A Follower in Base contact with the Leading Model and the second Marauder only.
const beside_second: Point = .{ .x = 1509, .y = 1201 };

test "a Model in the ranks of one target gives it all its dice; a split that cannot be is refused" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario);
    try declareBoth(&scenario, fight);
    const refused = [_][]const u16{ &.{ 4, 0 }, &.{ 3, 1 }, &.{ 1, 1 }, &.{4}, &.{ 0, 5 } };
    for (refused) |split| {
        const result = try scenario.command(0, .{ .charge_move = .{
            .to = between,
            .followers = &.{beside_second},
            .impact = split,
        } });
        try expectEqual(Rejection.target_illegal, result.rejected);
    }
    try scenario.forceDice(&.{ 1, 1, 1, 1 });
    const events = (try scenario.command(0, .{ .charge_move = .{
        .to = between,
        .followers = &.{beside_second},
        .impact = &.{ 1, 3 },
    } })).accepted;
    try expectImpactDice(events, &.{ 1, 3 }, 4);
}

test "R-102 without a split, each Model's dice go to the first target it can give them to" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario);
    try declareBoth(&scenario, fight);
    try scenario.forceDice(&.{ 1, 1, 1, 1 });
    const behind_both = (try moveBetween(&scenario, &.{})).accepted;
    try expectImpactDice(behind_both, &.{4}, 4);

    var again = GameScenario.init(table);
    defer again.deinit();
    const second_fight = try begin(&again);
    try declareBoth(&again, second_fight);
    try again.forceDice(&.{ 1, 1, 1, 1 });
    const split = (try again.command(0, .{ .charge_move = .{
        .to = between,
        .followers = &.{beside_second},
    } })).accepted;
    try expectImpactDice(split, &.{ 2, 2 }, 4);
}

test "R-176 IMPACT reaches a Structure: only abilities cannot target it" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    try scenario.phase(1, .assault);
    const roaches = try scenario.unit(0, .roach, 2, &.{});
    const pylon = try scenario.unit(1, .pylon, 1, &.{});
    try scenario.place(roaches, &.{ start, .{ .x = start.x - 140, .y = start.y } });
    try scenario.place(pylon, &.{.{ .x = 1800, .y = 1000 }});
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const roach_radius = scenario.unitOf(roaches).models[0].base.circle.radius;
    const lead_x = 1800 - scenario.unitOf(pylon).models[0].base.circle.radius - roach_radius;
    try scenario.forceDice(&.{6});
    const declared = try scenario.command(0, .{ .declare_charge = .{
        .unit = roaches,
        .targets = &.{pylon},
    } });
    _ = declared.accepted;
    try scenario.forceDice(&.{ 1, 1, 1, 1 });
    // The Follower touches the Leading Model and the Pylon: the third corner of their triangle.
    const pylon_radius = scenario.unitOf(pylon).models[0].base.circle.radius;
    const apart: f64 = @floatFromInt(roach_radius + pylon_radius);
    const side: f64 = @floatFromInt(2 * roach_radius);
    const along = side * side / (2 * apart);
    const corner: Point = .{
        .x = lead_x + @as(i32, @intFromFloat(@ceil(along))) + 1,
        .y = 1000 - @as(i32, @intFromFloat(@ceil(@sqrt(side * side - along * along)))) - 1,
    };
    const moved = try scenario.command(0, .{ .charge_move = .{
        .to = .{ .x = lead_x, .y = 1000 },
        .followers = &.{corner},
        .impact = &.{4},
    } });
    try expectImpactDice(moved.accepted, &.{4}, 4);
}

test "IMPACT on a HIDDEN target is refused; it receives none" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario);
    const hidden: Event.StatusChanged = .{ .unit = fight.second, .status = .hidden, .on = true };
    try scenario.apply(.{ .status_changed = hidden });
    try declareBoth(&scenario, fight);
    for ([_][]const u16{ &.{ 2, 2 }, &.{ 0, 4 } }) |split| {
        try expectEqual(Rejection.target_illegal, (try moveBetween(&scenario, split)).rejected);
    }
    try scenario.forceDice(&.{ 1, 1, 1, 1 });
    const events = (try moveBetween(&scenario, &.{ 4, 0 })).accepted;
    try expectImpactDice(events, &.{4}, 4);
}

/// The Leading Model in Base contact with the second Marauder alone.
const alone_second: Point = .{ .x = 1500, .y = 1251 };

test "a split names every declared target: one destroyed since takes 0, and the rest keep place" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const fight = try begin(&scenario);
    try declareBoth(&scenario, fight);
    // As a Reaction might: the first Marauder is gone before the move.
    try scenario.apply(.{ .model_removed = .{ .unit = fight.first, .model = 0 } });
    const supporting: Point = .{ .x = 1562, .y = 1141 };
    for ([_][]const u16{ &.{ 4, 0 }, &.{4}, &.{ 2, 2 } }) |split| {
        const result = try scenario.command(0, .{ .charge_move = .{
            .to = alone_second,
            .followers = &.{supporting},
            .impact = split,
        } });
        try expectEqual(Rejection.target_illegal, result.rejected);
    }
    try scenario.forceDice(&.{ 1, 1, 1, 1 });
    const events = (try scenario.command(0, .{ .charge_move = .{
        .to = alone_second,
        .followers = &.{supporting},
        .impact = &.{ 0, 4 },
    } })).accepted;
    try expectImpactDice(events, &.{4}, 4);
}

test "a nominated Model is found again after a Model before it is removed" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    try scenario.phase(1, .assault);
    const roaches = try scenario.unit(0, .roach, 1, &.{});
    const marauders = try scenario.unit(1, .marauder, 3, &.{});
    try scenario.place(roaches, &.{start});
    const near: Point = .{ .x = 1500, .y = 1000 };
    const middle: Point = .{ .x = 1500, .y = 1150 };
    const far: Point = .{ .x = 1500, .y = 1300 };
    try scenario.place(marauders, &.{ near, middle, far });
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try scenario.forceDice(&.{6});
    _ = (try scenario.command(0, .{ .declare_charge = .{
        .unit = roaches,
        .targets = &.{marauders},
        .nominated = &.{2},
    } })).accepted;
    // The far Model is index 1 now.
    try scenario.apply(.{ .model_removed = .{ .unit = marauders, .model = 0 } });
    try scenario.forceDice(&.{ 1, 1 });
    _ = (try scenario.command(0, .timeout)).accepted;
    const end = scenario.unitOf(roaches).models[0].position;
    const squared = engine.geometry.int_math.distanceSquared;
    try expect(squared(end, far) < squared(end, middle));
}

test "a nominated Model is where the engine's own Charge end heads for" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    try scenario.phase(1, .assault);
    const roaches = try scenario.unit(0, .roach, 1, &.{});
    const marauders = try scenario.unit(1, .marauder, 2, &.{});
    try scenario.place(roaches, &.{start});
    const near: Point = .{ .x = 1500, .y = 1000 };
    const far: Point = .{ .x = 1500, .y = 1200 };
    try scenario.place(marauders, &.{ near, far });
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const wrong = [_][]const engine.ModelIndex{ &.{2}, &.{ 0, 1 } };
    for (wrong) |nominated| {
        const result = try scenario.command(0, .{ .declare_charge = .{
            .unit = roaches,
            .targets = &.{marauders},
            .nominated = nominated,
        } });
        try expectEqual(Rejection.target_illegal, result.rejected);
    }
    try scenario.forceDice(&.{6});
    _ = (try scenario.command(0, .{ .declare_charge = .{
        .unit = roaches,
        .targets = &.{marauders},
        .nominated = &.{1},
    } })).accepted;
    try scenario.forceDice(&.{ 1, 1 });
    _ = (try scenario.command(0, .timeout)).accepted;
    const end = scenario.unitOf(roaches).models[0].position;
    const squared = engine.geometry.int_math.distanceSquared;
    try expect(squared(end, far) < squared(end, near));
}

/// The Marauder a second Charge goes for, by Unit id in `begin`'s order.
const second_target: engine.UnitId = 3;

/// Regeneration, as a test's own, declares a second Charge after the first (Lightning Dash).
fn chargingAgain(id: data.AbilityId) engine.abilities.Ability {
    return switch (id) {
        .regeneration => .{
            .kind = .passive,
            .triggers = &.{.charge_succeeded},
            .on = chargeAgain,
        },
        else => engine.abilities.ability(id),
    };
}

fn chargeAgain(ctx: *engine.Ctx, occasion: engine.abilities.Occasion) engine.Ctx.Error!void {
    const charged = occasion.trigger.charge_succeeded;
    if (std.mem.findScalar(engine.UnitId, charged.targets, second_target) != null) return;
    // A refusal leaves no `charge_move` Decision, which the test looks for.
    try ctx.declareCharge(.{
        .unit = charged.unit,
        .targets = &.{second_target},
        .ignore_engaged = true,
        .impact = false,
    });
}

test "R-134 a second Charge declared while Engaged makes no IMPACT and leaves the first target" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    scenario.useAbilities(&chargingAgain);
    try scenario.phase(1, .assault);
    const roach = try scenario.unit(0, .roach, 1, &.{});
    const first = try scenario.unit(1, .marauder, 1, &.{});
    const second = try scenario.unit(1, .marauder, 1, &.{});
    try expectEqual(second_target, second);
    try scenario.place(roach, &.{start});
    try scenario.place(first, &.{.{ .x = 1626, .y = 1000 }});
    try scenario.place(second, &.{.{ .x = 1626, .y = 1250 }});
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try scenario.forceDice(&.{6});
    _ = (try scenario.command(0, .{ .declare_charge = .{
        .unit = roach,
        .targets = &.{first},
    } })).accepted;
    // Two IMPACT dice miss, then the second Charge rolls a 6.
    try scenario.forceDice(&.{ 1, 1, 6 });
    const contact: Point = .{ .x = 1500, .y = 1000 };
    const events = (try scenario.command(0, .{ .charge_move = .{ .to = contact } })).accepted;
    try expectImpactDice(events, &.{2}, 4);
    try expectEqual(roach, scenario.view().decisionTop().?.charge_move.unit);
    // R-134: out of the first Marauder's Engagement Range, as this Charge does not declare it.
    const both: Point = .{ .x = 1500, .y = 1124 };
    const staying = try scenario.command(0, .{ .charge_move = .{ .to = both } });
    try expectEqual(Rejection.end_illegal, staying.rejected);
    const again: Point = .{ .x = 1500, .y = 1250 };
    const dice = try scenario.command(0, .{ .charge_move = .{ .to = again, .impact = &.{1} } });
    try expectEqual(Rejection.target_illegal, dice.rejected);
    const second_move = (try scenario.command(0, .{ .charge_move = .{ .to = again } })).accepted;
    try expectImpactDice(second_move, &.{}, 4);
    try expect(scenario.reader().engaged(second));
}

test "chargeTargets and the Charge leave out a Unit only a path round a wall could reach" {
    const wall: []const Point = &.{
        .{ .x = 1380, .y = 100 },  .{ .x = 1420, .y = 100 },
        .{ .x = 1420, .y = 3500 }, .{ .x = 1380, .y = 3500 },
    };
    var map = table;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var scenario = GameScenario.init(map);
    defer scenario.deinit();
    try scenario.phase(1, .assault);
    const roaches = try scenario.unit(0, .roach, 1, &.{});
    const behind_wall = try scenario.unit(1, .marauder, 1, &.{});
    const open = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(roaches, &.{.{ .x = 1200, .y = 1800 }});
    try scenario.place(behind_wall, &.{.{ .x = 1700, .y = 1800 }});
    try scenario.place(open, &.{.{ .x = 1000, .y = 1300 }});
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const arena = scenario.arena.allocator();
    const found = try engine.query.chargeTargets(arena, scenario.view(), roaches);
    try std.testing.expectEqualSlices(engine.UnitId, &.{open}, found);
    const result = try scenario.command(0, .{ .declare_charge = .{
        .unit = roaches,
        .targets = &.{behind_wall},
    } });
    try expectEqual(Rejection.charge_targets_illegal, result.rejected);
}
