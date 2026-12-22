//! Game tests: PLACE, returns to Reserves and RESPAWN.

const std = @import("std");
const engine = @import("engine");
const run = GameScenario.refusal;
const data = @import("data");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn carry(s: *GameScenario, unit: engine.UnitId) !void {
    s.marker(0, .{ .position = at(0, 0), .on_battlefield = false });
    try s.apply(.{ .marker_carried = .{ .unit = unit, .marker = 0 } });
}

fn expectDroppedAt(s: *GameScenario, unit: engine.UnitId, spot: Point) !void {
    try expectEqual(null, s.unitOf(unit).carrying_marker);
    try expect(s.view().markers[0].on_battlefield);
    try expectEqual(spot, s.view().markers[0].position);
}

test "PLACE (6) reaches 6.00 inches and not 6.01" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    var ctx = s.ctx(0, .blink);
    const far = try run(
        &ctx,
        ctx.place(stalker, .{ .to = at(1601, 1000) }, 600, .{}),
    );
    try expectEqual(.target_out_of_range, far.?);
    try expectEqual(.target_out_of_range, ctx.rejected.?);
    try expectEqual(0, s.emitted().len);
    const near = try run(
        &ctx,
        ctx.place(stalker, .{ .to = at(1600, 1000) }, 600, .{}),
    );
    try expectEqual(null, near);
    try expectEqual(at(1600, 1000), s.unitOf(stalker).models[0].position);
}

test "PLACE crosses walls, sets the other Models In Coherency and ends STATIONARY" {
    const wall: []const Point = &.{
        at(1200, 0), at(1240, 0), at(1240, 3000), at(1200, 3000),
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 4, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(1000, 1000), at(1000, 1150) } });
    try s.apply(.{ .status_changed = .{ .unit = zealots, .status = .stationary, .on = true } });
    try s.apply(.{ .status_changed = .{ .unit = zealots, .status = .burrowed, .on = true } });
    var ctx = s.ctx(0, .blink);
    try expectEqual(null, try run(
        &ctx,
        ctx.place(zealots, .{ .to = at(1500, 1000) }, 600, .{}),
    ));
    const placed = s.unitOf(zealots);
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
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1700, 1000)} });
    var ctx = s.ctx(0, .blink);
    const beside = at(1520, 1000);
    const early = try run(&ctx, ctx.place(stalker, .{ .to = beside }, 600, .{}));
    try expectEqual(.end_illegal, early.?);
    try s.phase(1, .assault);
    const kept_out = try run(&ctx, ctx.place(
        stalker,
        .{ .to = beside },
        600,
        .{ .keeps_out_of_engagement = true },
    ));
    try expectEqual(.end_illegal, kept_out.?);
    try expectEqual(0, s.emitted().len);
    try expectEqual(null, try run(
        &ctx,
        ctx.place(stalker, .{ .to = beside }, 600, .{}),
    ));
    try expect(s.reader().engaged(stalker));
}

test "R-110 a carrier that is PLACED drops the Marker where it stood" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    try carry(&s, stalker);
    var ctx = s.ctx(0, .blink);
    try expectEqual(null, try run(
        &ctx,
        ctx.place(stalker, .{ .to = at(1500, 1000) }, 600, .{}),
    ));
    try expectDroppedAt(&s, stalker, at(1000, 1000));
}

test "a PLACE refuses what a client could send, and emits nothing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    const reserves = try s.unit(0, .stalker, 1, &.{});
    var ctx = s.ctx(0, .blink);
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
        const why = try run(&ctx, ctx.place(case.unit, case.path, 600, .{}));
        try expectEqual(case.why, why.?);
    }
    try expectEqual(0, s.emitted().len);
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
    const adepts = try s.put(0, .adept, .{ .at = &.{ at(500, 500), at(650, 500) } });
    const marine = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try s.apply(.{ .token_added = shade(0, at(1850, 1000)) });
    try carry(&s, adepts);
    var ctx = s.ctx(0, .blink);
    try expectEqual(.target_illegal, (try run(&ctx, ctx.setAtToken(adepts, 7))).?);
    ctx.rejected = null;
    try expectEqual(null, try run(&ctx, ctx.setAtToken(adepts, 0)));
    try expectEqual(at(1850, 1000), s.unitOf(adepts).models[0].position);
    try expect(s.unitOf(adepts).in_coherency);
    try expect(s.reader().engaged(marine));
    try expectEqual(0, s.view().tokens.len);
    try expectDroppedAt(&s, adepts, at(500, 500));
}

test "a Unit returned to Reserves keeps Damage and Activation, and leaves its tokens" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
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
    var ctx = s.ctx(0, .blink);
    try ctx.returnToReserves(tank);
    const back = s.unitOf(tank);
    try expect(!back.onBattlefield());
    try expectEqual(3, back.damage);
    try expectEqual(.movement, back.activated_in.?);
    try expect(!back.statuses.siege_mode);
    try expectEqual(1, s.view().tokens.len);
    try expectEqual(1, s.view().tokens[0].id);
    try expectDroppedAt(&s, tank, at(1000, 1000));
    // Already there: nothing more happens.
    const events = s.emitted().len;
    try ctx.returnToReserves(tank);
    try expectEqual(events, s.emitted().len);
}

test "R-111 a Biological Structure is not returned to Reserves" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try s.put(0, .bile_launcher, .{ .at = &.{at(1000, 1000)} });
    var ctx = s.ctx(0, .blink);
    try ctx.returnToReserves(launcher);
    try expect(s.unitOf(launcher).onBattlefield());
    try expectEqual(0, s.emitted().len);
}

/// `count` Zerglings in a row, of a Unit that started with 12.
fn zerglings(s: *GameScenario, count: u8) !engine.UnitId {
    const id = try s.unit(0, .zergling, count, &.{});
    var positions: [12]Point = undefined;
    for (positions[0..count], 0..) |*position, index| {
        position.* = at(1000 + @as(i32, @intCast(index)) * 120, 1000);
    }
    try s.place(id, positions[0..count]);
    var started = s.unitOf(id).*;
    started.model_count_starting = 12;
    try s.replaceUnit(started);
    return id;
}

test "RESPAWN (3) stops at the Supply bracket" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const brood = try zerglings(&s, 5);
    var ctx = s.ctx(0, .blink);
    try ctx.respawn(brood, 3);
    try expectEqual(6, s.unitOf(brood).models.len);
}

test "R-133 RESPAWN sets each Model in base contact, outside every enemy's Engagement Range" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const brood = try zerglings(&s, 7);
    const marine = try s.put(1, .marine, .{ .at = &.{at(1000, 1260)} });
    try expect(!s.reader().engaged(marine));
    var ctx = s.ctx(0, .blink);
    try ctx.respawn(brood, 2);
    const models = s.unitOf(brood).models;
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
    var ctx = s.ctx(0, .blink);
    try ctx.respawn(brood, 3);
    try expectEqual(12, s.unitOf(brood).models.len);
}

test "R-095 a PLACED carrier drops the Marker under its first Model, whichever leads" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(1000, 1000), at(1000, 1150) } });
    try carry(&s, zealots);
    var ctx = s.ctx(0, .blink);
    const path: engine.LeaderPath = .{ .leader = 1, .to = at(1500, 1150) };
    try expectEqual(null, try run(&ctx, ctx.place(zealots, path, 600, .{})));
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
        _ = try s.put(0, .zergling, .{ .at = &positions });
    }
    var ctx = s.ctx(0, .blink);
    try ctx.respawn(brood, 2);
    try expectEqual(8, s.unitOf(brood).models.len);
}

test "PLACE ends wholly on one elevation, not half over a platform's edge" {
    // The big platform holds a Base; the small one does not.
    const big: []const Point = &.{ at(2000, 0), at(3000, 0), at(3000, 3000), at(2000, 3000) };
    const small: []const Point = &.{ at(3480, 980), at(3520, 980), at(3520, 1020), at(3480, 1020) };
    var map = open_ground;
    map.terrain = &.{
        .{
            .kind = .platform,
            .size = 3,
            .footprint = big,
            .access_points = &.{.{ .a = at(2000, 900), .b = at(2000, 1100) }},
        },
        .{
            .kind = .platform,
            .size = 3,
            .footprint = small,
            .access_points = &.{.{ .a = at(3480, 980), .b = at(3480, 1020) }},
        },
    };
    var s = GameScenario.init(map);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(2500, 1000)} });
    var ctx = s.ctx(0, .blink);
    // The centre is on the small platform: most of the Base would hang in the air.
    const hanging = try run(&ctx, ctx.place(stalker, .{ .to = at(3500, 1000) }, 1500, .{}));
    try expectEqual(.end_illegal, hanging.?);
    try expectEqual(at(2500, 1000), s.unitOf(stalker).models[0].position);
    // Wholly down on the ground, and wholly up on the big platform, are both fine.
    try expectEqual(null, try run(&ctx, ctx.place(stalker, .{ .to = at(1500, 1000) }, 1800, .{})));
    try expectEqual(null, try run(&ctx, ctx.place(stalker, .{ .to = at(2500, 1000) }, 1800, .{})));
}

test "PLACE on a grouped platform may straddle the seam, not hang off its outer edge" {
    const left: []const Point = &.{ at(2000, 500), at(2500, 500), at(2500, 1500), at(2000, 1500) };
    const right: []const Point = &.{ at(2500, 500), at(3000, 500), at(3000, 1500), at(2500, 1500) };
    var map = open_ground;
    map.terrain = &.{
        .{
            .kind = .platform,
            .size = 3,
            .group = 1,
            .footprint = left,
            .access_points = &.{.{ .a = at(2000, 900), .b = at(2000, 1100) }},
        },
        .{ .kind = .platform, .size = 3, .group = 1, .footprint = right },
    };
    var s = GameScenario.init(map);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1500, 1000)} });
    var ctx = s.ctx(0, .blink);
    const hanging = try run(&ctx, ctx.place(stalker, .{ .to = at(2995, 1000) }, 1800, .{}));
    try expectEqual(.end_illegal, hanging.?);
    try expectEqual(null, try run(&ctx, ctx.place(stalker, .{ .to = at(2500, 1000) }, 1800, .{})));
}

/// Ground to x 1800, a ramp 1800 to 2000 (Size 1), and a platform 2000 to 3000 (Size 3).
const ramp_map: engine.Battlefield = .{
    .width = 4400,
    .height = 3000,
    .terrain = &.{
        .{
            .kind = .ramp,
            .size = 1,
            .footprint = &.{ at(1800, 500), at(2000, 500), at(2000, 1500), at(1800, 1500) },
            .access_points = &.{
                .{ .a = at(1800, 900), .b = at(1800, 1100) },
                .{ .a = at(2000, 900), .b = at(2000, 1100) },
            },
        },
        .{
            .kind = .platform,
            .size = 3,
            .footprint = &.{ at(2000, 500), at(3000, 500), at(3000, 1500), at(2000, 1500) },
            .access_points = &.{.{ .a = at(2000, 900), .b = at(2000, 1100) }},
        },
    },
};

test "R-217 PLACE puts a Base wholly on the ramp, not over its ground or platform edge" {
    var s = GameScenario.init(ramp_map);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    var ctx = s.ctx(0, .blink);
    const over_ground = try run(&ctx, ctx.place(stalker, .{ .to = at(1805, 1000) }, 1800, .{}));
    try expectEqual(.end_illegal, over_ground.?);
    const over_platform = try run(&ctx, ctx.place(stalker, .{ .to = at(1995, 1000) }, 1800, .{}));
    try expectEqual(.end_illegal, over_platform.?);
    try expectEqual(null, try run(&ctx, ctx.place(stalker, .{ .to = at(1900, 1000) }, 1800, .{})));
}

fn placeThree(s: *GameScenario, leader: Point, followers: []const Point) !?engine.Rejection {
    const id = try zerglings(s, 3);
    var ctx = s.ctx(0, .blink);
    return run(&ctx, ctx.place(id, .{ .to = leader, .followers = followers }, 2400, .{}));
}

test "R-217 a PLACED Unit with its Leader on the platform may reach the ramp, not the ground" {
    var s = GameScenario.init(ramp_map);
    defer s.deinit();
    const ground: []const Point = &.{ at(1900, 1000), at(1720, 1000) };
    try expectEqual(.end_illegal, (try placeThree(&s, at(2080, 1000), ground)).?);
    const ramp: []const Point = &.{ at(1900, 1000), at(2260, 1000) };
    try expectEqual(null, try placeThree(&s, at(2080, 1000), ramp));
}

test "R-217 a PLACED Unit with its Leader on the ramp may not split ground and platform" {
    var s = GameScenario.init(ramp_map);
    defer s.deinit();
    const split: []const Point = &.{ at(1720, 1000), at(2080, 1000) };
    try expectEqual(.end_illegal, (try placeThree(&s, at(1900, 1000), split)).?);
    const ground: []const Point = &.{ at(1720, 1000), at(1600, 1000) };
    try expectEqual(null, try placeThree(&s, at(1900, 1000), ground));
}

test "R-217 auto placement keeps every Model on the platform or the ramp" {
    var s = GameScenario.init(ramp_map);
    defer s.deinit();
    const id = try zerglings(&s, 12);
    var ctx = s.ctx(0, .blink);
    try expectEqual(null, try run(&ctx, ctx.place(id, .{ .to = at(2080, 1000) }, 2400, .{})));
    for (s.unitOf(id).models) |model| try expect(model.position.x >= 1800 + 40);
}

test "R-217 a SUMMONed Unit's Models are not set on the ground beside a platform one" {
    var big = ramp_map;
    big.width = 5400;
    big.height = 3600;
    var s = GameScenario.init(big);
    defer s.deinit();
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    _ = try s.put(1, .marine, .{ .at = &.{at(4300, 2800)} });
    var ctx = s.ctx(0, .roachling_infestation);
    const rule: engine.Ctx.SetRule = .{};
    const split: []const Point = &.{ at(1900, 1000), at(1720, 1000) };
    const path: engine.LeaderPath = .{ .to = at(2080, 1000), .followers = split };
    const refused = try run(&ctx, ctx.setUnit(.roach, path, rule));
    try expectEqual(.end_illegal, refused.?);
}

test "R-217 a Confirm with hand-placed Followers split ground and platform is refused" {
    var s = GameScenario.init(ramp_map);
    defer s.deinit();
    // The Leader on the platform, one Follower wholly on the ground, the other on the ramp.
    const ground: []const Point = &.{ at(1720, 1000), at(1900, 1000) };
    try expectEqual(.end_illegal, (try placeThree(&s, at(2080, 1000), ground)).?);
    try expectEqual(0, s.emitted().len);
}

test "R-217 a Unit set aside by DISPLACEMENT ends wholly on the ground, a ramp or a platform" {
    var s = GameScenario.init(ramp_map);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    const glider = try s.put(1, .point_defense_drone, .{ .at = &.{at(1740, 1000)} });
    try s.decide(.{ .activation = .{ .player = 0 } });
    const move: engine.Command = .{ .move = .{ .unit = marine, .to = at(1700, 1000) } };
    try expect((try s.command(0, move)) == .accepted);
    while (s.view().decisionTop()) |top| {
        if (top != .displacement) break;
        try expect((try s.command(top.displacement.player, .timeout)) == .accepted);
    }
    const model = s.unitOf(glider).models[0];
    const reach = model.base.circle.radius;
    const x = model.position.x;
    const on_ground = x + reach <= 1800;
    const on_ramp = x - reach >= 1800 and x + reach <= 2000;
    const wholly = on_ground or on_ramp or x - reach >= 2000;
    try expect(wholly);
}

fn box(x0: i32, y0: i32, x1: i32, y1: i32) [4]Point {
    return .{ at(x0, y0), at(x1, y0), at(x1, y1), at(x0, y1) };
}

const pocket_ground: engine.Battlefield = .{
    .width = 4400,
    .height = 3000,
    .terrain = &.{
        .{
            .kind = .ramp,
            .size = 1,
            .footprint = &.{ at(1800, 950), at(2000, 950), at(2000, 1050), at(1800, 1050) },
            .access_points = &.{
                .{ .a = at(1800, 975), .b = at(1800, 1025) },
                .{ .a = at(2000, 975), .b = at(2000, 1025) },
            },
        },
        .{
            .kind = .platform,
            .size = 3,
            .footprint = &.{ at(2000, 300), at(3600, 300), at(3600, 1700), at(2000, 1700) },
            .access_points = &.{.{ .a = at(2000, 975), .b = at(2000, 1025) }},
        },
        // Walls leave the ground by the ramp room for one Model.
        .{ .kind = .wall, .size = 4, .footprint = &box(1600, 0, 2000, 950) },
        .{ .kind = .wall, .size = 4, .footprint = &box(1600, 1050, 2000, 3000) },
        .{ .kind = .wall, .size = 4, .footprint = &box(1550, 950, 1600, 1050) },
    },
};

const pocket_platform: engine.Battlefield = .{
    .width = 4400,
    .height = 3000,
    .terrain = &.{
        .{
            .kind = .ramp,
            .size = 1,
            .footprint = &.{ at(1800, 950), at(2000, 950), at(2000, 1050), at(1800, 1050) },
            .access_points = &.{
                .{ .a = at(1800, 975), .b = at(1800, 1025) },
                .{ .a = at(2000, 975), .b = at(2000, 1025) },
            },
        },
        .{
            .kind = .platform,
            .size = 3,
            .footprint = &.{ at(2000, 950), at(2150, 950), at(2150, 1050), at(2000, 1050) },
            .access_points = &.{.{ .a = at(2000, 975), .b = at(2000, 1025) }},
        },
    },
};

const Rect = struct { x0: i32, y0: i32, x1: i32, y1: i32 };

fn inside(rect: Rect, point: Point) bool {
    return point.x >= rect.x0 and point.x <= rect.x1 and point.y >= rect.y0 and point.y <= rect.y1;
}

/// A Leader on a ramp beside a pocket too small for the Unit: every Model is still set, and those
/// off the ramp share one level (on `platform` or not).
fn expectLevelSet(map: engine.Battlefield, platform: Rect, leader: Point) !void {
    const ramp: Rect = .{ .x0 = 1800, .y0 = 950, .x1 = 2000, .y1 = 1050 };
    var s = GameScenario.init(map);
    defer s.deinit();
    const id = try zerglings(&s, 12);
    var ctx = s.ctx(0, .blink);
    try expectEqual(null, try run(&ctx, ctx.place(id, .{ .to = leader }, 2400, .{})));
    const models = s.unitOf(id).models;
    try expectEqual(12, models.len);
    var up: ?bool = null;
    for (models) |model| {
        if (inside(ramp, model.position)) continue;
        const here = inside(platform, model.position);
        try expectEqual(up orelse here, here);
        up = here;
    }
}

test "R-217 a Leader on a ramp beside a cramped ground pocket sets the Unit on the platform" {
    const platform: Rect = .{ .x0 = 2000, .y0 = 300, .x1 = 3600, .y1 = 1700 };
    try expectLevelSet(pocket_ground, platform, at(1850, 1000));
}

test "R-217 a Leader on a ramp beside a cramped platform pocket sets the Unit on the ground" {
    const platform: Rect = .{ .x0 = 2000, .y0 = 950, .x1 = 2150, .y1 = 1050 };
    try expectLevelSet(pocket_platform, platform, at(1950, 1000));
}

fn rectangle(x0: i32, y0: i32, x1: i32, y1: i32) [4]Point {
    return .{ at(x0, y0), at(x1, y0), at(x1, y1), at(x0, y1) };
}

const pocket_west = rectangle(1500, 0, 1560, 3000);
const pocket_north = rectangle(1560, 0, 2000, 920);
const pocket_south = rectangle(1560, 1080, 2000, 3000);
const pocket_ramp = rectangle(1800, 920, 2000, 1080);
const pocket_platform_shape = rectangle(2000, 500, 3000, 1500);

/// A ramp between a walled ground pocket (too small for the whole Unit) and a roomy platform.
const pocket_map: engine.Battlefield = .{
    .width = 4400,
    .height = 3000,
    .terrain = &.{
        .{ .kind = .wall, .size = 1, .footprint = &pocket_west },
        .{ .kind = .wall, .size = 1, .footprint = &pocket_north },
        .{ .kind = .wall, .size = 1, .footprint = &pocket_south },
        .{
            .kind = .ramp,
            .size = 1,
            .footprint = &pocket_ramp,
            .access_points = &.{
                .{ .a = at(1800, 960), .b = at(1800, 1040) },
                .{ .a = at(2000, 960), .b = at(2000, 1040) },
            },
        },
        .{
            .kind = .platform,
            .size = 3,
            .footprint = &pocket_platform_shape,
            .access_points = &.{.{ .a = at(2000, 960), .b = at(2000, 1040) }},
        },
    },
};

test "R-217 a ramp Leader's Unit goes to the platform when the ground side cannot hold it" {
    var s = GameScenario.init(pocket_map);
    defer s.deinit();
    // Five zerglings in a row to the west of their Leader: the nearest spot of each is the pocket.
    const id = try s.unit(0, .zergling, 5, &.{});
    var row: [5]Point = undefined;
    for (&row, 0..) |*position, index| {
        position.* = at(1000 - @as(i32, @intCast(index)) * 120, 2000);
    }
    try s.place(id, &row);
    var started = s.unitOf(id).*;
    started.model_count_starting = 5;
    try s.replaceUnit(started);
    var ctx = s.ctx(0, .blink);
    try expectEqual(null, try run(&ctx, ctx.place(id, .{ .to = at(1900, 1000) }, 2400, .{})));
    var on_platform: u32 = 0;
    for (s.unitOf(id).models) |model| {
        try expect(model.position.x >= 1800);
        if (model.position.x >= 2000) on_platform += 1;
    }
    try expect(on_platform >= 3);
}
