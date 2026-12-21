//! Traversal: legs, links, Gap Clearance and access points (G0 §6).

const std = @import("std");
const engine = @import("engine");
const geometry = engine.geometry;
const Scenario = @import("../scenario.zig").Scenario;
const Point = geometry.Point;
const Mover = geometry.obstacles.Mover;
const Obstacles = geometry.obstacles.Obstacles;
const traverse = geometry.traverse;
const expect = std.testing.expect;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

const zergling: Mover = .{ .unit = 1, .owner = 0, .radius = 49, .size = 1, .flying = false };
const marine: Mover = .{ .unit = 1, .owner = 0, .radius = 63, .size = 2, .flying = false };
const stalker: Mover = .{ .unit = 1, .owner = 0, .radius = 98, .size = 3, .flying = false };
const raven: Mover = .{ .unit = 1, .owner = 0, .radius = 79, .size = 2, .flying = true };

/// A board's obstacles, kept in an arena for the length of one test.
const Built = struct {
    arena: std.heap.ArenaAllocator,
    board: geometry.Board,

    fn init(s: *const Scenario) Built {
        return .{ .arena = .init(std.testing.allocator), .board = s.board() };
    }

    fn deinit(built: *Built) void {
        built.arena.deinit();
    }

    fn obstacles(built: *Built, mover: Mover, pass_through: []const engine.UnitId) !Obstacles {
        return .build(built.arena.allocator(), &built.board, mover, pass_through);
    }
};

/// Two walls with a gap of `gap` between them, and a leg through its middle.
fn throughWalls(mover: Mover, gap: i32) !bool {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 1000, 1500, 1100);
    _ = s.rectangle(.wall, 2, 1500 + gap, 1000, 2000 + gap, 1100);
    var built = Built.init(&s);
    defer built.deinit();
    const x = 1500 + @divTrunc(gap, 2);
    return traverse.legClear(&try built.obstacles(mover, &.{}), at(x, 800), at(x, 1300));
}

test "R-028 E13 a gap must be as wide as the Gap Clearance and the Base" {
    try expect(try throughWalls(zergling, 100));
    try expect(!try throughWalls(zergling, 98));
    try expect(try throughWalls(marine, 126));
    try expect(!try throughWalls(marine, 124));
    try expect(try throughWalls(stalker, 300));
    try expect(!try throughWalls(stalker, 298));
}

test "E16 a Flying mover ignores Gap Clearance" {
    try expect(try throughWalls(raven, 50));
}

fn betweenModels(gap: i32) !bool {
    var s = Scenario.init(5400, 3600);
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    _ = s.model(3, 1, 1126 + gap, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const x = 1063 + @divTrunc(gap, 2);
    return traverse.legClear(&try built.obstacles(zergling, &.{}), at(x, 700), at(x, 1300));
}

test "E14 Gap Clearance applies between models" {
    try expect(try betweenModels(100));
    try expect(!try betweenModels(98));
}

const Other = enum { own_unit, other_friend, flying, burrowed_enemy };

fn passes(other: Other) !bool {
    var s = Scenario.init(5400, 3600);
    const unit: engine.UnitId = if (other == .own_unit) 1 else 2;
    const owner: engine.PlayerId = if (other == .burrowed_enemy) 1 else 0;
    _ = s.model(unit, owner, 1000, 1300, 32, 2, other == .flying);
    s.bodies[0].burrowed = other == .burrowed_enemy;
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    return traverse.legClear(&obstacles, at(1000, 1000), at(1000, 1600));
}

test "P02 which models a move passes through" {
    try expect(try passes(.own_unit));
    try expect(!try passes(.other_friend));
    try expect(try passes(.flying));
    try expect(try passes(.burrowed_enemy));
}

fn acrossPiece(kind: geometry.Terrain.Kind, size: u8) !bool {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(kind, size, 1000, 500, 1050, 1500);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    return traverse.legClear(&obstacles, at(500, 1000), at(1600, 1000));
}

test "R-040 P03 low walls and grass are crossed, but a move cannot end on a wall" {
    try expect(try acrossPiece(.wall, 1));
    try expect(!try acrossPiece(.wall, 2));
    try expect(try acrossPiece(.grass, 2));

    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 1, 1000, 500, 1050, 1500);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(!traverse.endpointFits(&obstacles, at(1020, 1000)));
    try expect(traverse.endpointFits(&obstacles, at(937, 1000)));
}

test "R-029 E17 stopping needs room for the Base only" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 1000, 1500, 1100);
    _ = s.model(2, 1, 3000, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(!traverse.endpointFits(&obstacles, at(1050, 1130)));
    try expect(traverse.endpointFits(&obstacles, at(1050, 1163)));
    // Bases touch but never overlap, and the whole Base stays on the battlefield.
    try expect(traverse.endpointFits(&obstacles, at(3126, 1000)));
    try expect(!traverse.endpointFits(&obstacles, at(3125, 1000)));
    try expect(traverse.endpointFits(&obstacles, at(63, 500)));
    try expect(!traverse.endpointFits(&obstacles, at(62, 500)));
}

/// E07's wall between the leader and one marine of its Unit.
fn linkWall(s: *Scenario) void {
    _ = s.rectangle(.wall, 2, 880, 800, 920, 1100);
    _ = s.model(1, 0, 1000, 1000, 32, 2, false);
    _ = s.model(1, 0, 800, 1000, 32, 2, false);
    _ = s.model(1, 0, 900, 1200, 32, 2, false);
}

test "R-030 E07 a Coherency Link goes round a wall through another model" {
    var s = Scenario.init(5400, 3600);
    linkWall(&s);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(!traverse.linkClear(&obstacles, at(800, 1000), at(1000, 1000)));
    try expect(traverse.linkClear(&obstacles, at(800, 1000), at(900, 1200)));
    try expect(traverse.linkClear(&obstacles, at(900, 1200), at(1000, 1000)));
    // E10: Flying Units link over anything.
    const flying = try built.obstacles(raven, &.{});
    try expect(traverse.linkClear(&flying, at(800, 1000), at(1000, 1000)));
}

test "R-030 E09 a link runs through an enemy only when it may be passed through" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(2, 1, 1112, 1000, 25, 1, false);
    var built = Built.init(&s);
    defer built.deinit();
    const blocked = try built.obstacles(marine, &.{});
    try expect(!traverse.linkClear(&blocked, at(1236, 1000), at(1000, 1000)));
    const engaged = try built.obstacles(marine, &.{2});
    try expect(traverse.linkClear(&engaged, at(1236, 1000), at(1000, 1000)));
}

test "E12 a link onto HIGH GROUND goes through the access point" {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 0, 0, 800, 800);
    s.accessPoint(high, at(800, 300), at(800, 500));
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(traverse.linkClear(&obstacles, at(700, 400), at(900, 400)));
    try expect(!traverse.linkClear(&obstacles, at(720, 620), at(900, 400)));
    try std.testing.expectEqual(high, obstacles.layerAt(at(700, 400)).?);
    try std.testing.expectEqual(null, obstacles.layerAt(at(900, 400)));
}

/// A HIGH GROUND platform with no access point of its own, and a ramp up to it.
fn rampPath(ramp_right: i32) !traverse.PathCheck {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    const ramp = s.rectangle(.ramp, 1, 400, 1000, ramp_right, 1600);
    s.accessPoint(ramp, at(400, 1000), at(ramp_right, 1000));
    s.accessPoint(ramp, at(400, 1600), at(ramp_right, 1600));
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(stalker, &.{});
    return traverse.checkPath(&obstacles, at(550, 1800), &.{}, at(550, 700));
}

test "E18a a Size 3 model climbs a ramp wide enough for it" {
    try std.testing.expectEqual(traverse.PathCheck{ .ok = 1100 }, try rampPath(700));
    try std.testing.expectEqual(traverse.PathCheck{ .blocked_leg = 0 }, try rampPath(690));
}

test "R-034 without the ramp's upper access point the platform stays shut" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    const ramp = s.rectangle(.ramp, 1, 400, 1000, 700, 1600);
    s.accessPoint(ramp, at(400, 1600), at(700, 1600));
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(stalker, &.{});
    const walked = traverse.checkPath(&obstacles, at(550, 1800), &.{}, at(550, 700));
    try std.testing.expectEqual(traverse.PathCheck{ .blocked_leg = 0 }, walked);
}

test "R-035 E20 a model may end hanging over a platform's edge" {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 1000, 1000, 1200, 1100);
    s.accessPoint(high, at(1000, 1100), at(1200, 1100));
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    const up = traverse.checkPath(&obstacles, at(1100, 1300), &.{}, at(1100, 1050));
    try std.testing.expectEqual(traverse.PathCheck{ .ok = 250 }, up);
    // The centre off the platform, the Base still over it.
    try expect(!traverse.endpointFits(&obstacles, at(1100, 990)));
    // On the way the same holds: hanging over from on top, never from below.
    try expect(traverse.positionClear(&obstacles, at(1100, 1050)));
    try expect(!traverse.positionClear(&obstacles, at(1230, 1050)));
    const through = traverse.checkPath(&obstacles, at(1100, 1300), &.{at(1100, 1050)}, at(
        1150,
        1050,
    ));
    try std.testing.expectEqual(traverse.PathCheck{ .ok = 300 }, through);
}

test "R-035 a model moves along a platform narrower than its Base" {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 1000, 1000, 1400, 1100);
    s.accessPoint(high, at(1000, 1100), at(1400, 1100));
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(traverse.endpointFits(&obstacles, at(1070, 1050)));
    const along = traverse.checkPath(&obstacles, at(1070, 1050), &.{}, at(1330, 1050));
    try std.testing.expectEqual(traverse.PathCheck{ .ok = 260 }, along);
}

test "R-034 a platform's edge is solid away from its access points" {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 1000, 1000, 2000, 2000);
    s.accessPoint(high, at(1000, 1300), at(1000, 1700));
    _ = s.rectangle(.platform, 3, 3000, 1000, 4000, 2000);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(traverse.legClear(&obstacles, at(700, 1500), at(1500, 1500)));
    // From the other side, past the corner, and past the end of the access point.
    try expect(!traverse.legClear(&obstacles, at(2300, 1500), at(1500, 1500)));
    try expect(!traverse.legClear(&obstacles, at(900, 900), at(1500, 940)));
    try expect(!traverse.legClear(&obstacles, at(700, 1340), at(1500, 1340)));
    try expect(!traverse.endpointFits(&obstacles, at(3500, 1500)));
}

/// F09a: a wall on HIGH GROUND that stops `gap` short of the platform's edge.
fn alongEdge(gap: i32) !bool {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 0, 0, 2000, 2000);
    s.accessPoint(high, at(0, 500), at(0, 700));
    _ = s.rectangleOn(high, .wall, 2, 1000, 0, 1050, 2000 - gap);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(zergling, &.{});
    try expect(!traverse.legClear(&obstacles, at(500, 1000), at(1500, 1000)));
    // Far enough from the wall and the edge for the Base, so only the clearance can stop it.
    const y = 2000 - gap + 50;
    return traverse.legClear(&obstacles, at(500, y), at(1500, y));
}

test "F09a the HIGH GROUND edge counts for Gap Clearance" {
    try expect(!try alongEdge(99));
    try expect(try alongEdge(100));
}

test "R-023 the parts of one platform have no edge between them" {
    var s = Scenario.init(5400, 3600);
    const left = s.rectangle(.platform, 1, 1000, 1000, 1500, 2000);
    const right = s.rectangle(.platform, 1, 1500, 1000, 2000, 2000);
    s.group(left, 1);
    s.group(right, 1);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(traverse.legClear(&obstacles, at(1200, 1500), at(1800, 1500)));
    try expect(traverse.positionClear(&obstacles, at(1500, 1500)));
}

test "R-033 a Deploy comes in over the entry edge, onto a platform that touches it" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    var built = Built.init(&s);
    defer built.deinit();
    const entry: geometry.Segment = .{ .a = at(0, 0), .b = at(5400, 0) };
    const deploying = try Obstacles.buildFromEntryEdge(
        built.arena.allocator(),
        &built.board,
        marine,
        entry,
    );
    try expect(traverse.legClear(&deploying, at(500, -63), at(500, 300)));
    try expect(traverse.endpointFits(&deploying, at(500, 300)));
    try expect(traverse.legClear(&deploying, at(1500, -63), at(1500, 300)));
    const moving = try built.obstacles(marine, &.{});
    try expect(!traverse.legClear(&moving, at(1500, -63), at(1500, 300)));
    try expect(!traverse.endpointFits(&moving, at(500, 300)));
}

test "a path is walked leg by leg" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 800, 1200, 1200, 1300);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    const around = [_]Point{ at(700, 1100), at(700, 1400) };
    // 316 + 300 + 360, each rounded down.
    const walked = traverse.checkPath(&obstacles, at(1000, 1000), &around, at(1000, 1600));
    try std.testing.expectEqual(traverse.PathCheck{ .ok = 976 }, walked);
    const short = [_]Point{at(700, 1100)};
    const blocked = traverse.checkPath(&obstacles, at(1000, 1000), &short, at(1000, 1600));
    try std.testing.expectEqual(traverse.PathCheck{ .blocked_leg = 1 }, blocked);
}

test "R-031 P09 grass is passed through when the moving Base overlaps it" {
    var s = Scenario.init(5400, 3600);
    const grass = s.rectangle(.grass, 2, 1000, 900, 1300, 1100);
    const board = s.board();
    const only = @as(geometry.TerrainMask, 1) << @intCast(grass);
    for ([_]struct { y: i32, crossed: geometry.TerrainMask }{
        .{ .y = 1000, .crossed = only },
        .{ .y = 1140, .crossed = only },
        .{ .y = 1200, .crossed = 0 },
    }) |case| {
        const points = [_]Point{ at(500, case.y), at(1800, case.y) };
        const crossed = traverse.grassCrossed(&board, zergling, &points);
        try std.testing.expectEqual(case.crossed, crossed);
    }
    const over = [_]Point{ at(500, 1000), at(1800, 1000) };
    try std.testing.expectEqual(0, traverse.grassCrossed(&board, raven, &over));
    const end: geometry.Circle = .{ .centre = at(1150, 1000), .radius = 79 };
    try std.testing.expectEqual(only, traverse.grassUnder(&board, end));
}

fn blockedAt(leg: u8) traverse.PathCheck {
    return .{ .blocked_leg = leg };
}

test "R-028 a waypoint on a gap closure does not carry a path through it" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    _ = s.model(3, 1, 1224, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(zergling, &.{});
    const on_it = [_]Point{at(1112, 1000)};
    const walked = traverse.checkPath(&obstacles, at(1112, 700), &on_it, at(1112, 1300));
    try std.testing.expectEqual(blockedAt(0), walked);
    // The same closure for both models, listed once.
    try std.testing.expectEqual(1, obstacles.closures.len);
}

test "R-028 two waypoints do not carry a path between two walls" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 1000, 1500, 1100);
    _ = s.rectangle(.wall, 2, 1599, 1000, 2099, 1100);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(zergling, &.{});
    const on_both = [_]Point{ at(1550, 1000), at(1550, 1100) };
    const walked = traverse.checkPath(&obstacles, at(1550, 800), &on_both, at(1550, 1300));
    try std.testing.expectEqual(blockedAt(0), walked);
}

test "a waypoint does not carry a path past the end of an access point" {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 1000, 1000, 2000, 2000);
    s.accessPoint(high, at(1000, 1300), at(1000, 1700));
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(stalker, &.{});
    const on_guard = [_]Point{at(1000, 1400)};
    const walked = traverse.checkPath(&obstacles, at(700, 1400), &on_guard, at(1300, 1400));
    try std.testing.expectEqual(blockedAt(0), walked);
    // Where the margin ends is still a way through.
    const at_margin = [_]Point{at(1000, 1450)};
    const entered = traverse.checkPath(&obstacles, at(700, 1450), &at_margin, at(1300, 1450));
    try std.testing.expectEqual(traverse.PathCheck{ .ok = 600 }, entered);
}

test "R-023 an opening between the parts of one piece needs Gap Clearance" {
    var s = Scenario.init(5400, 3600);
    const left = s.rectangle(.wall, 2, 1000, 1000, 1500, 1100);
    const right = s.rectangle(.wall, 2, 1700, 1000, 2200, 1100);
    s.group(left, 1);
    s.group(right, 1);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(stalker, &.{});
    try expect(!traverse.legClear(&obstacles, at(1600, 700), at(1600, 1400)));
}

test "R-035 a model may stop near the top of a ramp" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    const ramp = s.rectangle(.ramp, 1, 400, 1000, 700, 1600);
    s.accessPoint(ramp, at(400, 1000), at(700, 1000));
    s.accessPoint(ramp, at(400, 1600), at(700, 1600));
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    const walked = traverse.checkPath(&obstacles, at(550, 1800), &.{}, at(550, 1040));
    try std.testing.expectEqual(traverse.PathCheck{ .ok = 760 }, walked);
}

test "R-035 a Base hangs over an edge from on top all along a leg, never from below" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 1000, 1000, 2000, 2000);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(traverse.legClear(&obstacles, at(1100, 1005), at(1900, 1005)));
    try expect(traverse.legClear(&obstacles, at(1100, 1063), at(1900, 1000)));
    try expect(traverse.legClear(&obstacles, at(1100, 1005), at(1500, 1500)));
    // The centre never leaves over the edge, and a Base below keeps off it.
    try expect(!traverse.legClear(&obstacles, at(1500, 1500), at(1500, 960)));
    try expect(!traverse.legClear(&obstacles, at(1100, 950), at(1900, 950)));
    try expect(traverse.legClear(&obstacles, at(1100, 937), at(1900, 937)));
}

/// A HIGH GROUND platform with a wall on it that stops `gap` short of its bottom edge.
fn wallNearEdge(s: *Scenario, gap: i32) void {
    const high = s.rectangle(.platform, 3, 0, 0, 2000, 2000);
    s.accessPoint(high, at(0, 500), at(0, 700));
    _ = s.rectangleOn(high, .wall, 2, 1000, 0, 1050, 2000 - gap);
}

test "R-028 a centre running along a platform's edge does not slip past a gap" {
    var s = Scenario.init(5400, 3600);
    wallNearEdge(&s, 50);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(zergling, &.{});
    try expect(!traverse.legClear(&obstacles, at(500, 2000), at(1500, 2000)));
    const along = [_]Point{ at(900, 2000), at(1150, 2000) };
    const walked = traverse.checkPath(&obstacles, at(500, 1500), &along, at(1500, 1500));
    try std.testing.expectEqual(blockedAt(1), walked);
    // A waypoint at the gap's end on the edge is no stop either.
    try expect(traverse.positionClear(&obstacles, at(900, 2000)));
    try expect(!traverse.positionClear(&obstacles, at(1000, 2000)));
    try expect(!traverse.positionClear(&obstacles, at(1050, 2000)));

    var wide = Scenario.init(5400, 3600);
    wallNearEdge(&wide, 100);
    var built_wide = Built.init(&wide);
    defer built_wide.deinit();
    const open = try built_wide.obstacles(zergling, &.{});
    try expect(traverse.legClear(&open, at(500, 2000), at(1500, 2000)));
}

fn alongEdgePastModel(model_y: i32) !bool {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 1000, 1000, 2000, 2000);
    _ = s.model(2, 1, 1500, model_y, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    return traverse.legClear(&obstacles, at(1300, 1000), at(1700, 1000));
}

test "R-028 a gap between a model and a platform's edge holds on the edge itself" {
    try expect(!try alongEdgePastModel(1150));
    try expect(try alongEdgePastModel(1200));
}

test "R-035 a move ends with the Base wholly on a platform that can hold it" {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 1000, 1000, 2000, 2000);
    s.accessPoint(high, at(1000, 1300), at(1000, 1700));
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(!traverse.endpointFits(&obstacles, at(1500, 1030)));
    try expect(!traverse.endpointFits(&obstacles, at(1500, 1000)));
    try expect(traverse.endpointFits(&obstacles, at(1500, 1063)));
    const hanging = traverse.checkPath(&obstacles, at(1500, 1500), &.{}, at(1900, 1005));
    try std.testing.expectEqual(blockedAt(0), hanging);
}

/// A HIGH GROUND platform and a ramp of the given width up to it.
fn rampEnd(ramp_width: i32, end: Point) !bool {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    const ramp = s.rectangle(.ramp, 1, 400, 1000, 400 + ramp_width, 1600);
    s.accessPoint(ramp, at(400, 1000), at(400 + ramp_width, 1000));
    s.accessPoint(ramp, at(400, 1600), at(400 + ramp_width, 1600));
    var built = Built.init(&s);
    defer built.deinit();
    return traverse.endpointFits(&try built.obstacles(stalker, &.{}), end);
}

test "R-035 on a ramp the Base hangs over a side only when the ramp is too narrow" {
    try expect(!try rampEnd(300, at(450, 1300)));
    try expect(try rampEnd(300, at(498, 1300)));
    try expect(try rampEnd(190, at(495, 1300)));
    // Over an access point the Base is not hanging: it stands across both levels.
    try expect(try rampEnd(300, at(550, 1040)));
}

test "R-030 a link reaches a centre on a platform's edge from on top" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 1000, 1000, 2000, 2000);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(traverse.linkClear(&obstacles, at(1500, 1500), at(1500, 2000)));
    try expect(traverse.linkClear(&obstacles, at(1500, 2000), at(1500, 1500)));
    try expect(!traverse.linkClear(&obstacles, at(1500, 2000), at(1500, 2200)));
}

// Movement rules: tokens, and the abilities that change how a Unit moves.

const movement_rules = geometry.movement_rules;
const TokenBody = geometry.board.TokenBody;

const siege_tank: Mover = .{
    .unit = 1,
    .owner = 0,
    .radius = 63,
    .size = 2,
    .flying = false,
    .gap_clearance = 300,
};

fn bitOf(id: engine.TerrainId) geometry.TerrainMask {
    return @as(geometry.TerrainMask, 1) << @intCast(id);
}

test "Large: a 3 inch Gap Clearance whatever the Size" {
    try expect(try throughWalls(marine, 250));
    try expect(!try throughWalls(siege_tank, 250));
    try expect(try throughWalls(siege_tank, 300));
}

test "7.3.1 a move crosses a token, but no Model ends on one unless DISPLACEMENT lets it" {
    var s = Scenario.init(5400, 3600);
    var built = Built.init(&s);
    defer built.deinit();
    const centre = at(1500, 1000);
    built.board.tokens = &.{.{ .id = 1, .circle = .{ .centre = centre, .radius = 50 } }};
    const obstacles = try built.obstacles(marine, &.{});
    try expect(traverse.legClear(&obstacles, at(1000, 1000), at(2000, 1000)));
    try expect(!traverse.endpointFits(&obstacles, at(1550, 1000)));
    try expect(traverse.endpointFits(&obstacles, at(1614, 1000)));
    try expect(!movement_rules.followerEndpointLegal(&obstacles, .move, at(1550, 1000)));

    built.board.tokens = &.{.{
        .id = 1,
        .circle = .{ .centre = centre, .radius = 50 },
        .displacement = true,
    }};
    const loose = try built.obstacles(marine, &.{});
    // The Leading Model only: the rest of DISPLACEMENT is missing from the rules.
    try expect(movement_rules.moveEndpointLegal(&loose, at(1550, 1000)));
    try expect(!movement_rules.followerEndpointLegal(&loose, .move, at(1550, 1000)));
}

test "a Force Field stops Size 2 and smaller; Size 3 crosses it and takes it away" {
    var s = Scenario.init(5400, 3600);
    var built = Built.init(&s);
    defer built.deinit();
    built.board.tokens = &.{
        .{ .id = 3, .circle = .{ .centre = at(1500, 3000), .radius = 100 } },
        .{ .id = 7, .circle = .{ .centre = at(1500, 1000), .radius = 100 }, .force_field = true },
    };
    const small = try built.obstacles(marine, &.{});
    try expect(!traverse.legClear(&small, at(1000, 1000), at(2000, 1000)));
    const large = try built.obstacles(stalker, &.{});
    try expect(traverse.legClear(&large, at(1000, 1000), at(2000, 1000)));
    const across: []const Point = &.{ at(1000, 1000), at(2000, 1000) };
    const crossed = movement_rules.forceFieldsCrossed(&built.board, stalker, across);
    try std.testing.expectEqual(0b10, crossed);
    const beside: []const Point = &.{ at(1000, 1300), at(2000, 1300) };
    const missed = movement_rules.forceFieldsCrossed(&built.board, stalker, beside);
    try std.testing.expectEqual(0, missed);
    // A Size 2 mover never gets across, so takes nothing away.
    try std.testing.expectEqual(0, movement_rules.forceFieldsCrossed(&built.board, marine, across));
}

fn raptorsOver(size: u8) !bool {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, size, 1000, 500, 1400, 1500);
    var built = Built.init(&s);
    defer built.deinit();
    var raptor = zergling;
    raptor.passes_size_max = 4;
    raptor.ignores_access_points = true;
    const obstacles = try built.obstacles(raptor, &.{});
    if (!traverse.endpointFits(&obstacles, at(1200, 1000))) return false;
    return traverse.legClear(&obstacles, at(500, 1000), at(1900, 1000));
}

test "Raptor Strain: over IMPASSABLE terrain of Size 4, not Size 5" {
    try expect(try raptorsOver(4));
    try expect(!try raptorsOver(5));
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 4, 1000, 500, 1050, 1500);
    var built = Built.init(&s);
    defer built.deinit();
    var raptor = zergling;
    raptor.passes_size_max = 4;
    const obstacles = try built.obstacles(raptor, &.{});
    try expect(traverse.legClear(&obstacles, at(500, 1000), at(1600, 1000)));
    // Through it, but not ending in it.
    try expect(!traverse.endpointFits(&obstacles, at(1020, 1000)));
}

test "Raptor Strain: onto a platform away from its access point" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 6, 1000, 500, 1400, 1500);
    s.accessPoint(platform, at(1000, 500), at(1000, 700));
    var built = Built.init(&s);
    defer built.deinit();
    const plain = try built.obstacles(zergling, &.{});
    try expect(!traverse.legClear(&plain, at(500, 1000), at(1200, 1000)));
    var raptor = zergling;
    raptor.ignores_access_points = true;
    const climbing = try built.obstacles(raptor, &.{});
    try expect(traverse.legClear(&climbing, at(500, 1000), at(1200, 1000)));
}

test "Tunneling Claws: through other Units' bases, not onto them nor across a Force Field" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(2, 1, 1000, 1300, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    built.board.tokens = &.{
        .{ .id = 1, .circle = .{ .centre = at(3000, 1000), .radius = 100 }, .force_field = true },
    };
    var roach = marine;
    roach.through_units = true;
    const obstacles = try built.obstacles(roach, &.{});
    try expect(traverse.legClear(&obstacles, at(1000, 1000), at(1000, 1600)));
    try expect(!traverse.endpointFits(&obstacles, at(1000, 1300)));
    try expect(!traverse.legClear(&obstacles, at(2500, 1000), at(3500, 1000)));
}

test "Large: Size 0 and 1 IMPASSABLE terrain and low walls are crushed, not ramps" {
    var s = Scenario.init(5400, 3600);
    const low_wall = s.rectangle(.wall, 1, 1000, 500, 1050, 1500);
    const high_wall = s.rectangle(.wall, 2, 2000, 500, 2050, 1500);
    const block = s.rectangle(.platform, 1, 3000, 500, 3100, 1500);
    _ = s.rectangle(.ramp, 1, 4000, 500, 4100, 1500);
    const board = s.board();
    const removable = movement_rules.removableTerrain(&board, 1);
    try std.testing.expectEqual(bitOf(low_wall) | bitOf(block), removable);
    try expect(removable & bitOf(high_wall) == 0);
    const path: []const Point = &.{ at(500, 1000), at(2600, 1000) };
    const crossed = movement_rules.piecesCrossed(&board, siege_tank, removable, path);
    try std.testing.expectEqual(bitOf(low_wall), crossed);
    const end: geometry.Circle = .{ .centre = at(3050, 1000), .radius = 63 };
    try std.testing.expectEqual(bitOf(block), movement_rules.piecesUnder(&board, removable, end));
}

test "an oval Base fits where its turned shape does, not where its tip would hit" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 1, 1000, 500, 1050, 1500);
    var built = Built.init(&s);
    defer built.deinit();
    var hydralisk: Mover = marine;
    hydralisk.radius = 50;
    hydralisk.base = .{ .oval = .{ .radius = 50, .half_spine = 100 } };
    for ([_]struct { facing: geometry.Facing, fits: bool }{
        .{ .facing = 0, .fits = false },
        .{ .facing = 16, .fits = true },
    }) |turn| {
        hydralisk.facing = turn.facing;
        const obstacles = try built.obstacles(hydralisk, &.{});
        try expect(traverse.endpointFits(&obstacles, at(860, 1000)) == turn.fits);
    }
}

test "R-035 an oval's tip may not hang over a platform's edge its width clears" {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 1000, 1000, 2000, 2000);
    s.accessPoint(high, at(1000, 1800), at(1000, 1900));
    var built = Built.init(&s);
    defer built.deinit();
    var hydralisk: Mover = marine;
    hydralisk.radius = 40;
    hydralisk.base = .{ .oval = .{ .radius = 40, .half_spine = 100 } };
    for ([_]struct { facing: geometry.Facing, fits: bool }{
        .{ .facing = 0, .fits = true },
        .{ .facing = 16, .fits = false },
    }) |turn| {
        hydralisk.facing = turn.facing;
        const obstacles = try built.obstacles(hydralisk, &.{});
        try std.testing.expectEqual(turn.fits, traverse.endpointFits(&obstacles, at(1500, 1090)));
    }
}
