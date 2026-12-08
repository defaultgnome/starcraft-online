//! Game tests: PLACE, returns to Reserves and RESPAWN.

const std = @import("std");
const engine = @import("engine");
const run = engine.use.run;
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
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

    fn init(running: *Running, s: *GameScenario) void {
        running.exec = engine.Exec.init(s.arena.allocator(), &s.state);
        running.ctx = .{
            .exec = &running.exec,
            .reader = s.reader(),
            .player = 0,
            .ability = .blink,
            .resolving_floor = @intCast(s.state.resolving.len),
        };
    }
};

fn unitOf(s: *GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.state.public.findUnit(id).?;
}

fn carry(s: *GameScenario, unit: engine.UnitId) !void {
    s.state.public.markers[0] = .{ .position = at(0, 0), .on_battlefield = false };
    try s.apply(.{ .marker_carried = .{ .unit = unit, .marker = 0 } });
}

fn expectDroppedAt(s: *GameScenario, unit: engine.UnitId, spot: Point) !void {
    try expectEqual(null, unitOf(s, unit).carrying_marker);
    try expect(s.state.public.markers[0].on_battlefield);
    try expectEqual(spot, s.state.public.markers[0].position);
}

test "PLACE (6) reaches 6.00 inches and not 6.01" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{at(1000, 1000)});
    var running: Running = undefined;
    running.init(&s);
    const far = try run(
        &running.ctx,
        running.ctx.place(stalker, .{ .to = at(1601, 1000) }, 600, .{}),
    );
    try expectEqual(.target_out_of_range, far.?);
    try expectEqual(.target_out_of_range, running.ctx.rejected.?);
    try expectEqual(0, running.exec.events.items.len);
    const near = try run(
        &running.ctx,
        running.ctx.place(stalker, .{ .to = at(1600, 1000) }, 600, .{}),
    );
    try expectEqual(null, near);
    try expectEqual(at(1600, 1000), unitOf(&s, stalker).models[0].position);
}

test "PLACE crosses walls, sets the other Models In Coherency and ends STATIONARY" {
    const wall: []const Point = &.{
        at(1200, 0), at(1240, 0), at(1240, 3000), at(1200, 3000),
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 4, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const zealots = try put(&s, 0, .zealot, &.{ at(1000, 1000), at(1000, 1150) });
    try s.apply(.{ .status_changed = .{ .unit = zealots, .status = .stationary, .on = true } });
    try s.apply(.{ .status_changed = .{ .unit = zealots, .status = .burrowed, .on = true } });
    var running: Running = undefined;
    running.init(&s);
    try expectEqual(null, try run(
        &running.ctx,
        running.ctx.place(zealots, .{ .to = at(1500, 1000) }, 600, .{}),
    ));
    const placed = unitOf(&s, zealots);
    try expectEqual(at(1500, 1000), placed.models[0].position);
    try expect(placed.models[1].position.x > 1240);
    try expect(placed.in_coherency);
    try expect(!placed.statuses.stationary);
    // A PLACE is no Action, so BURROWED stays.
    try expect(placed.statuses.burrowed);
}

test "PLACE into Engagement Range engages in Assault and is refused in Movement" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{at(1700, 1000)});
    var running: Running = undefined;
    running.init(&s);
    const beside = at(1520, 1000);
    const early = try run(&running.ctx, running.ctx.place(stalker, .{ .to = beside }, 600, .{}));
    try expectEqual(.end_illegal, early.?);
    try s.phase(1, .assault);
    const kept_out = try run(&running.ctx, running.ctx.place(
        stalker,
        .{ .to = beside },
        600,
        .{ .keeps_out_of_engagement = true },
    ));
    try expectEqual(.end_illegal, kept_out.?);
    try expectEqual(0, running.exec.events.items.len);
    try expectEqual(null, try run(
        &running.ctx,
        running.ctx.place(stalker, .{ .to = beside }, 600, .{}),
    ));
    try expect(s.reader().engaged(stalker));
}

test "R-110 a carrier that is PLACED drops the Marker where it stood" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{at(1000, 1000)});
    try carry(&s, stalker);
    var running: Running = undefined;
    running.init(&s);
    try expectEqual(null, try run(
        &running.ctx,
        running.ctx.place(stalker, .{ .to = at(1500, 1000) }, 600, .{}),
    ));
    try expectDroppedAt(&s, stalker, at(1000, 1000));
}

test "a PLACE refuses what a client could send, and emits nothing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{at(1000, 1000)});
    const reserves = try s.unit(0, .stalker, 1, &.{});
    var running: Running = undefined;
    running.init(&s);
    const near = at(1100, 1000);
    const cases = [_]struct {
        unit: engine.UnitId,
        path: engine.LeaderPath,
        why: engine.Rejection,
    }{
        .{ .unit = 99, .path = .{ .to = near }, .why = .unit_not_found },
        .{ .unit = reserves, .path = .{ .to = near }, .why = .unit_in_reserves },
        .{ .unit = stalker, .path = .{ .to = near, .leader = 1 }, .why = .end_illegal },
        .{ .unit = stalker, .path = .{ .to = at(-5, 1000) }, .why = .end_illegal },
        .{ .unit = stalker, .path = .{ .to = near, .waypoints = &.{near} }, .why = .end_illegal },
        .{ .unit = stalker, .path = .{ .to = near, .followers = &.{near} }, .why = .end_illegal },
    };
    for (cases) |case| {
        const why = try run(&running.ctx, running.ctx.place(case.unit, case.path, 600, .{}));
        try expectEqual(case.why, why.?);
    }
    try expectEqual(0, running.exec.events.items.len);
}

fn shade(id: u16, centre: Point) engine.Token {
    return .{
        .id = id,
        .kind = .shade,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = centre, .radius = 50 },
    };
}

test "R-106 a Unit set at a token may end Engaged, and the token goes" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const adepts = try put(&s, 0, .adept, &.{ at(500, 500), at(650, 500) });
    const marine = try put(&s, 1, .marine, &.{at(2000, 1000)});
    try s.apply(.{ .token_added = shade(0, at(1850, 1000)) });
    try carry(&s, adepts);
    var running: Running = undefined;
    running.init(&s);
    try expectEqual(.target_illegal, (try run(&running.ctx, running.ctx.setAtToken(adepts, 7))).?);
    running.ctx.rejected = null;
    try expectEqual(null, try run(&running.ctx, running.ctx.setAtToken(adepts, 0)));
    try expectEqual(at(1850, 1000), unitOf(&s, adepts).models[0].position);
    try expect(unitOf(&s, adepts).in_coherency);
    try expect(s.reader().engaged(marine));
    try expectEqual(0, s.state.public.tokens.len);
    try expectDroppedAt(&s, adepts, at(500, 500));
}

test "a Unit returned to Reserves keeps Damage and Activation, and leaves its tokens" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try put(&s, 0, .siege_tank, &.{at(1000, 1000)});
    try s.apply(.{ .damage_added = .{ .unit = tank, .amount = 3, .non_lethal = true } });
    try s.apply(.{ .activation_marked = .{ .unit = tank, .phase = .movement } });
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    var left = shade(0, at(2000, 1000));
    left.from_unit = tank;
    left.survives_destruction = true;
    try s.apply(.{ .token_added = left });
    left.id = 1;
    left.stay_in_play = true;
    try s.apply(.{ .token_added = left });
    try carry(&s, tank);
    var running: Running = undefined;
    running.init(&s);
    try running.ctx.returnToReserves(tank);
    const back = unitOf(&s, tank);
    try expect(!back.onBattlefield());
    try expectEqual(3, back.damage);
    try expectEqual(.movement, back.activated_in.?);
    try expect(!back.statuses.siege_mode);
    try expectEqual(1, s.state.public.tokens.len);
    try expectEqual(1, s.state.public.tokens[0].id);
    try expectDroppedAt(&s, tank, at(1000, 1000));
    // Already there: nothing more happens.
    const events = running.exec.events.items.len;
    try running.ctx.returnToReserves(tank);
    try expectEqual(events, running.exec.events.items.len);
}

test "R-111 a Biological Structure is not returned to Reserves" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try put(&s, 0, .bile_launcher, &.{at(1000, 1000)});
    var running: Running = undefined;
    running.init(&s);
    try running.ctx.returnToReserves(launcher);
    try expect(unitOf(&s, launcher).onBattlefield());
    try expectEqual(0, running.exec.events.items.len);
}

/// `count` Zerglings in a row, of a Unit that started with 12.
fn zerglings(s: *GameScenario, count: u8) !engine.UnitId {
    const id = try s.unit(0, .zergling, count, &.{});
    var positions: [12]Point = undefined;
    for (positions[0..count], 0..) |*position, index| {
        position.* = at(1000 + @as(i32, @intCast(index)) * 120, 1000);
    }
    try s.place(id, positions[0..count]);
    const units = try s.arena.allocator().dupe(engine.Unit, s.state.public.units);
    units[units.len - 1].model_count_starting = 12;
    s.state.public.units = units;
    return id;
}

test "RESPAWN (3) stops at the Supply bracket" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const brood = try zerglings(&s, 5);
    var running: Running = undefined;
    running.init(&s);
    try running.ctx.respawn(brood, 3);
    try expectEqual(6, unitOf(&s, brood).models.len);
}

test "R-133 RESPAWN sets each Model in base contact, outside every enemy's Engagement Range" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const brood = try zerglings(&s, 7);
    const marine = try put(&s, 1, .marine, &.{at(1000, 1260)});
    try expect(!s.reader().engaged(marine));
    var running: Running = undefined;
    running.init(&s);
    try running.ctx.respawn(brood, 2);
    const models = unitOf(&s, brood).models;
    try expectEqual(9, models.len);
    for (models[7..]) |added| {
        const base: engine.geometry.Circle = .{
            .centre = added.position,
            .radius = added.base.circle.radius,
        };
        var touching = false;
        for (models[0..7]) |other| {
            const circle: engine.geometry.Circle = .{
                .centre = other.position,
                .radius = other.base.circle.radius,
            };
            try expect(!engine.geometry.circlesOverlap(base, circle));
            touching = touching or engine.geometry.inBaseContact(base, circle);
        }
        try expect(touching);
    }
    try expect(!s.reader().engaged(marine));
}

test "RESPAWN returns no more than the Unit started with" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const brood = try zerglings(&s, 11);
    var running: Running = undefined;
    running.init(&s);
    try running.ctx.respawn(brood, 3);
    try expectEqual(12, unitOf(&s, brood).models.len);
}

test "R-095 a PLACED carrier drops the Marker under its first Model, whichever leads" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try put(&s, 0, .zealot, &.{ at(1000, 1000), at(1000, 1150) });
    try carry(&s, zealots);
    var running: Running = undefined;
    running.init(&s);
    const path: engine.LeaderPath = .{ .leader = 1, .to = at(1500, 1150) };
    try expectEqual(null, try run(&running.ctx, running.ctx.place(zealots, path, 600, .{})));
    try expectDroppedAt(&s, zealots, at(1000, 1000));
}

test "RESPAWN stops when the battlefield holds all the Models it can" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const brood = try zerglings(&s, 7);
    // 7 and 42 times 12 are 511 of the 512.
    for (0..42) |unit| {
        var positions: [12]Point = undefined;
        for (&positions, 0..) |*position, model| {
            const index: i32 = @intCast(unit * 12 + model);
            position.* = at(200 + @mod(index, 40) * 100, 1500 + @divTrunc(index, 40) * 100);
        }
        _ = try put(&s, 0, .zergling, &positions);
    }
    var running: Running = undefined;
    running.init(&s);
    try running.ctx.respawn(brood, 2);
    try expectEqual(8, unitOf(&s, brood).models.len);
}
