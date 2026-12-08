//! Game tests: Summoned Units, MORPH and the order of Activations. No card data names a Summoned
//! Unit yet (D12): the Units summoned here are other cards standing in for them.

const std = @import("std");
const engine = @import("engine");
const run = engine.use.run;
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

/// Acropolis: Red enters at the top from 0 to 18 inches, Blue at the top from 36 to 54; each
/// Zone of Influence is 6" deep.
const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
/// A 32 mm Base, as the Marine's and the Roach's.
const radius = 63;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

/// Player 0 on Red, player 1 on Blue, with the Deployment Card set.
fn begin(s: *GameScenario) !void {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), &.{});
    try s.place(id, positions);
    return id;
}

/// A Ctx as an ability being resolved has one, over its own Exec.
const Running = struct {
    exec: engine.Exec,
    ctx: engine.Ctx,

    fn init(running: *Running, s: *GameScenario, player: engine.PlayerId) void {
        running.exec = engine.Exec.init(s.arena.allocator(), &s.state);
        running.ctx = .{
            .exec = &running.exec,
            .reader = s.reader(),
            .player = player,
            .ability = .roachling_infestation,
            .resolving_floor = @intCast(s.state.resolving.len),
        };
    }
};

fn unitOf(s: *GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.state.public.findUnit(id).?;
}

/// The Unit with the highest id, the one last brought into the game.
fn newest(s: *GameScenario) *const engine.Unit {
    const units = s.state.public.units;
    return &units[units.len - 1];
}

test "R-161 SUMMON is no Deploy: no Reaction Window opens for it" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const parent = try put(&s, 0, .marine, &.{at(2700, 1800)});
    _ = try put(&s, 1, .marine, &.{at(4500, 1800)});
    var running: Running = undefined;
    running.init(&s, 0);
    const touching = at(2700 + 2 * radius, 1800);
    try expectEqual(null, try run(
        &running.ctx,
        running.ctx.summon(.roach, parent, .{ .to = touching }),
    ));
    for (running.exec.events.items) |event| try expect(event != .decision_pushed);
    try expectEqual(null, s.state.public.decisionTop());
}

test "SUMMON sets the Leading Model in Base contact with the parent, under a new id, marked" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const parent = try put(&s, 0, .marine, &.{at(2700, 1800)});
    _ = try put(&s, 1, .marine, &.{at(4500, 1800)});
    var running: Running = undefined;
    running.init(&s, 0);
    const touching = at(2700 + 2 * radius, 1800);
    try expectEqual(null, try run(
        &running.ctx,
        running.ctx.summon(.roach, parent, .{ .to = touching }),
    ));
    const summoned = newest(&s);
    try expectEqual(3, summoned.id);
    try expectEqual(parent, summoned.summoned_by.?);
    try expectEqual(0, summoned.owner);
    try expect(summoned.onBattlefield());
    try expectEqual(3, summoned.models.len);
    try expectEqual(touching, summoned.models[0].position);
    try expect(summoned.in_coherency);
    try expectEqual(engine.Phase.movement, summoned.activated_in.?);
}

fn hold(unit: engine.UnitId) engine.Command {
    return .{ .hold = .{ .unit = unit } };
}

fn expectAccepted(result: engine.StepResult) !void {
    switch (result) {
        .accepted => {},
        .rejected => |why| {
            std.debug.print("refused: {t}\n", .{why});
            return error.TestUnexpectedResult;
        },
    }
}

/// Player 0's Marine (Unit 1) has summoned Roaches (Unit 3) in the Movement Phase; player 1's
/// Marine (Unit 2) stands far off. Returns the Summoned Unit.
fn summonBeside(s: *GameScenario) !engine.UnitId {
    try begin(s);
    const parent = try put(s, 0, .marine, &.{at(2700, 1800)});
    _ = try put(s, 1, .marine, &.{at(2700, 3000)});
    var running: Running = undefined;
    running.init(s, 0);
    const beside = at(2700 + 2 * radius, 1800);
    try expectEqual(null, try run(
        &running.ctx,
        running.ctx.summon(.roach, parent, .{ .to = beside }),
    ));
    return newest(s).id;
}

test "R-114 a Summoned Unit waits out its Phase, then activates right after its parent" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const roaches = try summonBeside(&s);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.already_activated, (try s.command(0, hold(roaches))).rejected);
    s.state.public.decisions = &.{};
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    // Not on its own, while its parent is on the battlefield.
    try expectEqual(.not_eligible_now, (try s.command(0, hold(roaches))).rejected);
    try expectAccepted(try s.command(0, hold(1)));
    try expectEqual(roaches, s.state.public.next_activation.?);
    try expectEqual(0, s.state.public.decisionTop().?.activation.player);
    try expectEqual(.pass_not_allowed, (try s.command(0, .pass)).rejected);
    try expectAccepted(try s.command(0, hold(roaches)));
    try expectEqual(null, s.state.public.next_activation);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "R-159 a Unit an ability names comes before the parent's Summoned Unit" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const roaches = try summonBeside(&s);
    const named = try put(&s, 0, .marine, &.{at(1000, 1000)});
    s.state.public.decisions = &.{};
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try s.apply(.{ .unit_activated = .{ .unit = 1 } });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = 1, .stage = .before_action } });
    var running: Running = undefined;
    running.init(&s, 0);
    try running.ctx.forceNextActivation(named);
    try expectAccepted(try s.command(0, hold(1)));
    try expectEqual(named, s.state.public.next_activation.?);
    try expectAccepted(try s.command(0, hold(named)));
    // Its parent has activated: the Summoned Unit has missed its turn this Phase.
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.not_eligible_now, (try s.command(0, hold(roaches))).rejected);
}

test "with its parent off the battlefield, a Summoned Unit activates as any other" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const roaches = try summonBeside(&s);
    try s.apply(.{ .model_removed = .{ .unit = 1, .model = 0 } });
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectAccepted(try s.command(0, hold(roaches)));
}

test "R-127 a Unit set by a card's text has no parent, and activates on its own next Phase" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    _ = try put(&s, 0, .marine, &.{at(2700, 1800)});
    _ = try put(&s, 1, .marine, &.{at(2700, 3000)});
    var running: Running = undefined;
    running.init(&s, 0);
    try expectEqual(null, try run(
        &running.ctx,
        running.ctx.setUnit(.roach, .{ .to = at(1500, 1800) }, .{}),
    ));
    const set = newest(&s);
    try expectEqual(set.id, set.summoned_by.?);
    try expectEqual(engine.Phase.movement, set.activated_in.?);
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectAccepted(try s.command(0, hold(set.id)));
}

test "a set Unit kept more than 10 inches from enemies is refused nearer, emitting nothing" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    _ = try put(&s, 1, .marine, &.{at(2700, 1800)});
    var running: Running = undefined;
    running.init(&s, 0);
    const rule: engine.Ctx.SetRule = .{ .enemy_distance_more_than = 1000 };
    // The Leading Model 10.5" off, and another Roach 1.3" nearer.
    const leader = at(2700, 1800 - 1050 - 2 * radius);
    const nearer: []const Point = &.{ at(2700, leader.y + 130), at(2700 + 130, leader.y) };
    const near = try run(
        &running.ctx,
        running.ctx.setUnit(.roach, .{ .to = leader, .followers = nearer }, rule),
    );
    try expectEqual(.end_illegal, near.?);
    try expectEqual(0, running.exec.events.items.len);
    try expectEqual(1, s.state.public.units.len);
    const farther: []const Point = &.{ at(2700, leader.y - 130), at(2700 + 130, leader.y) };
    const far = try run(
        &running.ctx,
        running.ctx.setUnit(.roach, .{ .to = leader, .followers = farther }, rule),
    );
    try expectEqual(null, far);
}

/// Player 0's Marines (Units 1 to 3) and player 1's (Unit 4), with Unit 1's Unit Turn open in
/// the Movement Phase.
fn turnOpen(s: *GameScenario) !void {
    try begin(s);
    _ = try put(s, 0, .marine, &.{at(1000, 1800)});
    _ = try put(s, 0, .marine, &.{at(2000, 1800)});
    _ = try put(s, 0, .marine, &.{at(3000, 1800)});
    _ = try put(s, 1, .marine, &.{at(2000, 3000)});
    try s.decide(.{ .activation = .{ .player = 0 } });
    try s.apply(.{ .unit_activated = .{ .unit = 1 } });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = 1, .stage = .before_action } });
}

test "R-115 the Unit an ability names activates once the active Unit's Activation ends" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try turnOpen(&s);
    var running: Running = undefined;
    running.init(&s, 0);
    try running.ctx.forceNextActivation(3);
    try expectAccepted(try s.command(0, hold(1)));
    try expectEqual(3, s.state.public.next_activation.?);
    try expectEqual(0, s.state.public.decisionTop().?.activation.player);
    try expectEqual(.not_eligible_now, (try s.command(0, hold(2))).rejected);
    try expectAccepted(try s.command(0, hold(3)));
    try expectEqual(null, s.state.public.next_activation);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "R-115 a named Unit no longer eligible when the Activation ends does not activate" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try turnOpen(&s);
    var running: Running = undefined;
    running.init(&s, 0);
    try running.ctx.forceNextActivation(3);
    try s.apply(.{ .activation_marked = .{ .unit = 3, .phase = .movement } });
    try expectAccepted(try s.command(0, hold(1)));
    try expectEqual(null, s.state.public.next_activation);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "the clock activates the forced Unit, which Holds" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try turnOpen(&s);
    var running: Running = undefined;
    running.init(&s, 0);
    try running.ctx.forceNextActivation(3);
    try expectAccepted(try s.command(0, hold(1)));
    try expectAccepted(try s.command(0, .timeout));
    try expectEqual(engine.Phase.movement, unitOf(&s, 3).activated_in.?);
    try expectEqual(null, s.state.public.next_activation);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "no Unit is forced to activate past the end of the Phase" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try turnOpen(&s);
    s.state.public.decisions = s.state.public.decisions[0..1];
    // Named, then no longer eligible: nothing holds the players to it.
    try s.apply(.{ .next_activation_set = .{ .unit = 3 } });
    try s.apply(.{ .activation_marked = .{ .unit = 3, .phase = .movement } });
    try expectAccepted(try s.command(0, .pass));
    try expectAccepted(try s.command(1, .pass));
    try expectEqual(engine.Phase.assault, s.state.public.phase);
    try expectEqual(null, s.state.public.next_activation);
}

/// The Ravager's 50 mm Base.
const ravager_radius = engine.geometry.baseRadiusFromMillimetres(50);

test "MORPH scores the Supply the Roaches lose, and the Ravager waits out the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    // Two Roaches are 1 Supply, one is none.
    const roaches = try put(&s, 0, .roach, &.{ at(2700, 1800), at(2700, 1930) });
    _ = try put(&s, 1, .marine, &.{at(2700, 3000)});
    var running: Running = undefined;
    running.init(&s, 0);
    const beside = at(2700 - radius - ravager_radius, 1800);
    try expectEqual(null, try run(&running.ctx, running.ctx.morph(.{
        .unit = roaches,
        .profile = .ravager,
        .removed = &.{1},
        .at = .{ .to = beside },
    })));
    try expectEqual(1, unitOf(&s, roaches).models.len);
    try expectEqual(1, s.state.public.players[0].supply_lost_round);
    // R-160: nothing was destroyed, so no Reaction Window opened.
    for (running.exec.events.items) |event| try expect(event != .decision_pushed);
    const ravager = newest(&s);
    try expectEqual(data.UnitProfileId.ravager, ravager.profile);
    try expectEqual(1, ravager.models.len);
    try expectEqual(beside, ravager.models[0].position);
    const id = ravager.id;
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.not_eligible_now, (try s.command(0, hold(id))).rejected);
    s.state.public.decisions = &.{};
    try s.apply(.round_cleaned_up);
    try s.phase(2, .movement);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectAccepted(try s.command(0, hold(id)));
}

test "R-160 MORPH is refused within 1 inch of an enemy and past the Available Supply" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const roaches = try put(&s, 0, .roach, &.{ at(2700, 1800), at(2700, 1930) });
    const beside = at(2700 - radius - ravager_radius, 1800);
    _ = try put(&s, 1, .marine, &.{at(beside.x - ravager_radius - radius - 90, 1800)});
    var running: Running = undefined;
    running.init(&s, 0);
    var morphed: engine.Ctx.Morph = .{
        .unit = roaches,
        .profile = .ravager,
        .removed = &.{1},
        .at = .{ .to = beside },
    };
    try expectEqual(.end_illegal, (try run(&running.ctx, running.ctx.morph(morphed))).?);
    morphed.at.to = at(2700 + radius + ravager_radius, 1800);
    // Fire in the Sky's 5 Supply, all taken: the Roaches 1, two Units of seven Marines 4. The
    // Roach the MORPH removes still counts (R-160).
    try s.apply(.{ .mission_set = .fire_in_the_sky });
    var column: [7]Point = undefined;
    for (&column, 0..) |*point, index| point.* = at(500, 500 + 150 * @as(i32, @intCast(index)));
    _ = try put(&s, 0, .marine, &column);
    for (&column) |*point| point.x += 300;
    _ = try put(&s, 0, .marine, &column);
    try expectEqual(.not_enough_supply, (try run(&running.ctx, running.ctx.morph(morphed))).?);
    try expectEqual(0, running.exec.events.items.len);
}

test "SUMMON is refused away from the parent, near an enemy and in the enemy's Zone" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const parent = try put(&s, 0, .marine, &.{at(2700, 1800)});
    _ = try put(&s, 1, .marine, &.{at(2700 + 4 * radius + 50, 1800)});
    const watcher = try put(&s, 0, .marine, &.{at(4500, 200)});
    var running: Running = undefined;
    running.init(&s, 0);
    const Case = struct { parent: engine.UnitId, to: Point, refused: engine.Rejection };
    const cases = [_]Case{
        // A Base's width short of contact.
        .{ .parent = parent, .to = at(2700, 1800 + 4 * radius), .refused = .end_illegal },
        // In contact, and within 1" of the enemy Marine.
        .{ .parent = parent, .to = at(2700 + 2 * radius, 1800), .refused = .end_illegal },
        // In contact, inside Blue's Zone of Influence at the top right.
        .{ .parent = watcher, .to = at(4500 + 2 * radius, 200), .refused = .in_zone_of_influence },
    };
    for (cases) |case| {
        const refused = try run(
            &running.ctx,
            running.ctx.summon(.roach, case.parent, .{ .to = case.to }),
        );
        try expectEqual(case.refused, refused.?);
        try expectEqual(case.refused, running.ctx.rejected.?);
    }
    try expectEqual(0, running.exec.events.items.len);
}

test "SUMMON is refused past the Available Supply" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    try s.apply(.{ .mission_set = .artefact_hunt });
    // Three Units of seven Marines take the 6 Supply of Round 1.
    var column: [7]Point = undefined;
    for (&column, 0..) |*point, index| point.* = at(1000, 1000 + 150 * @as(i32, @intCast(index)));
    const parent = try put(&s, 0, .marine, &column);
    for (&column) |*point| point.x += 300;
    _ = try put(&s, 0, .marine, &column);
    for (&column) |*point| point.x += 300;
    _ = try put(&s, 0, .marine, &column);
    var running: Running = undefined;
    running.init(&s, 0);
    const beside = at(1000 - 2 * radius, 1000);
    const refused = try run(&running.ctx, running.ctx.summon(.roach, parent, .{ .to = beside }));
    try expectEqual(.not_enough_supply, refused.?);
    try expectEqual(0, running.exec.events.items.len);
}

test "SUMMON and MORPH refuse a point off the battlefield before measuring to it" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const parent = try put(&s, 0, .roach, &.{ at(2700, 1800), at(2700, 1930) });
    _ = try put(&s, 1, .marine, &.{at(2700, 3000)});
    var running: Running = undefined;
    running.init(&s, 0);
    const far = at(std.math.maxInt(i32), std.math.minInt(i32));
    try expectEqual(.end_illegal, (try run(
        &running.ctx,
        running.ctx.summon(.roach, parent, .{ .to = far }),
    )).?);
    const morphed: engine.Ctx.Morph = .{
        .unit = parent,
        .profile = .ravager,
        .removed = &.{1},
        .at = .{ .to = far },
    };
    try expectEqual(.end_illegal, (try run(&running.ctx, running.ctx.morph(morphed))).?);
    try expectEqual(0, running.exec.events.items.len);
}

test "SUMMON is refused once the game holds as many Units as it may" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const parent = try put(&s, 0, .marine, &.{at(2700, 1800)});
    // Destroyed Units stay in the game: with the parent, 512 Units.
    for (0..511) |_| {
        const gone = try put(&s, 0, .marine, &.{at(5000, 3000)});
        try s.apply(.{ .model_removed = .{ .unit = gone, .model = 0 } });
    }
    var running: Running = undefined;
    running.init(&s, 0);
    const beside = at(2700 + 2 * radius, 1800);
    const refused = try run(&running.ctx, running.ctx.summon(.roach, parent, .{ .to = beside }));
    try expectEqual(.board_full, refused.?);
    try expectEqual(0, running.exec.events.items.len);
}

test "R-162 the Unit an ability names may be the opponent's, who then takes the turn" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try turnOpen(&s);
    var running: Running = undefined;
    running.init(&s, 0);
    try running.ctx.forceNextActivation(4);
    try expectAccepted(try s.command(0, hold(1)));
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
    try expectAccepted(try s.command(1, hold(4)));
    try expectEqual(0, s.state.public.decisionTop().?.activation.player);
}

test "a MORPHED Unit in Reserves scores at the end as any other Unit, not as a Summoned one" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const roaches = try put(&s, 0, .roach, &.{ at(2700, 1800), at(2700, 1930) });
    _ = try put(&s, 1, .marine, &.{at(2700, 3000)});
    var running: Running = undefined;
    running.init(&s, 0);
    const beside = at(2700 - radius - ravager_radius, 1800);
    try expectEqual(null, try run(&running.ctx, running.ctx.morph(.{
        .unit = roaches,
        .profile = .ravager,
        .removed = &.{1},
        .at = .{ .to = beside },
    })));
    const ravager = newest(&s);
    try expectEqual(null, ravager.summoned_by);
    try expect(ravager.morphed);
}

test "SUMMON is refused once the board holds as many Models as it may" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const parent = try put(&s, 0, .marine, &.{at(2700, 1800)});
    const pile: [32]Point = @splat(at(5000, 3000));
    // With the parent, 512 Models.
    for (0..15) |_| _ = try put(&s, 0, .marine, &pile);
    _ = try put(&s, 0, .marine, pile[0..31]);
    var running: Running = undefined;
    running.init(&s, 0);
    const beside = at(2700 + 2 * radius, 1800);
    const refused = try run(&running.ctx, running.ctx.summon(.roach, parent, .{ .to = beside }));
    try expectEqual(.board_full, refused.?);
    try expectEqual(0, running.exec.events.items.len);
}
