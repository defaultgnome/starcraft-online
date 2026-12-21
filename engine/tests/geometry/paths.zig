//! Shortest paths (G0 §6).

const std = @import("std");
const engine = @import("engine");
const geometry = engine.geometry;
const Scenario = @import("../scenario.zig").Scenario;
const Point = geometry.Point;
const Mover = geometry.obstacles.Mover;
const Obstacles = geometry.obstacles.Obstacles;
const paths = geometry.paths;
const reach = geometry.reach;
const traverse = geometry.traverse;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

const zergling: Mover = .{ .unit = 1, .owner = 0, .radius = 49, .size = 1, .flying = false };
const marine: Mover = .{ .unit = 1, .owner = 0, .radius = 63, .size = 2, .flying = false };
const stalker: Mover = .{ .unit = 1, .owner = 0, .radius = 98, .size = 3, .flying = false };
const raven: Mover = .{ .unit = 1, .owner = 0, .radius = 79, .size = 2, .flying = true };

/// The length of the shortest path, which must also pass `checkPath`; null when there is none.
fn shortest(s: *const Scenario, mover: Mover, start: Point, end: Point, budget: u32) !?u32 {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const board = s.board();
    const obstacles = try Obstacles.build(arena.allocator(), &board, mover, &.{});
    const found = try paths.shortestPath(arena.allocator(), &obstacles, start, end, budget);
    const path = found orelse return null;
    try expectEqual(start, path.points[0]);
    try expectEqual(end, path.points[path.points.len - 1]);
    const between = path.points[1 .. path.points.len - 1];
    const walked = traverse.checkPath(&obstacles, start, between, end);
    try expectEqual(traverse.PathCheck{ .ok = path.length }, walked);
    return path.length;
}

fn expectLength(low: u32, high: u32, found: ?u32) !void {
    const length = found orelse return error.NoPath;
    errdefer std.debug.print("length {d}\n", .{length});
    try expect(length >= low);
    try expect(length <= high);
}

test "P01 the path goes round a wall, and is measured along it" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 800, 1200, 1200, 1300);
    // The true path with round corners is 842.6.
    try expectLength(842, 870, try shortest(&s, marine, at(1000, 1000), at(1000, 1600), 2000));
    try expectEqual(null, try shortest(&s, marine, at(1000, 1000), at(1000, 1600), 830));
}

/// A HIGH GROUND platform and a ramp of the given right side up to it.
fn rampLength(ramp_right: i32) !?u32 {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    const ramp = s.rectangle(.ramp, 1, 400, 1000, ramp_right, 1600);
    s.accessPoint(ramp, at(400, 1000), at(ramp_right, 1000));
    s.accessPoint(ramp, at(400, 1600), at(ramp_right, 1600));
    return shortest(&s, stalker, at(550, 1800), at(550, 700), 2000);
}

test "E18b a Size 3 model takes a ramp only when it is wide enough" {
    try expectEqual(1100, try rampLength(700));
    try expectEqual(null, try rampLength(690));
}

fn betweenPlatforms(second_access: bool) !?u32 {
    var s = Scenario.init(5400, 3600);
    const first = s.rectangle(.platform, 3, 0, 0, 800, 800);
    s.accessPoint(first, at(300, 800), at(600, 800));
    const second = s.rectangle(.platform, 3, 900, 0, 1700, 800);
    if (second_access) s.accessPoint(second, at(1100, 800), at(1400, 800));
    return shortest(&s, marine, at(700, 400), at(1000, 400), 3000);
}

test "E19 unconnected HIGH GROUND is reached down one access point and up the other" {
    try expectEqual(null, try betweenPlatforms(false));
    try expectLength(1490, 1700, try betweenPlatforms(true));
}

test "R-035 E20 the shortest path ends hanging over a narrow platform" {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 1000, 1000, 1200, 1100);
    s.accessPoint(high, at(1000, 1100), at(1200, 1100));
    try expectEqual(250, try shortest(&s, marine, at(1100, 1300), at(1100, 1050), 600));
    try expectEqual(null, try shortest(&s, marine, at(1100, 1300), at(1100, 990), 600));
}

/// F09: a wall on HIGH GROUND that stops `gap` short of the platform's edge.
fn pastWall(gap: i32) !?u32 {
    var s = Scenario.init(5400, 3600);
    const high = s.rectangle(.platform, 3, 0, 0, 2000, 2000);
    s.accessPoint(high, at(0, 500), at(0, 700));
    _ = s.rectangleOn(high, .wall, 2, 1000, 0, 1050, 2000 - gap);
    return shortest(&s, zergling, at(500, 1000), at(1500, 1000), 4000);
}

test "F09b no way past a wall that leaves less than the Gap Clearance to the edge" {
    try expectEqual(null, try pastWall(99));
    try expectLength(2195, 2290, try pastWall(100));
}

test "the path goes round another Unit's model and through its own" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1150, 32, 2, false);
    _ = s.model(2, 1, 1000, 1300, 32, 2, false);
    // Straight is 600; clearing a 126 radius half way takes at least 632.
    try expectLength(626, 660, try shortest(&s, marine, at(1000, 1000), at(1000, 1600), 900));
}

test "a Flying path is straight over everything" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 5, 800, 1200, 1200, 1300);
    try expectEqual(600, try shortest(&s, raven, at(1000, 1000), at(1000, 1600), 600));
    try expectEqual(null, try shortest(&s, raven, at(1000, 1000), at(1000, 1600), 599));
}

test "R-033 P11 a Deploy is measured from the Entry Edge, onto a platform that touches it" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const board = s.board();
    const entry: geometry.Segment = .{ .a = at(0, 0), .b = at(5400, 0) };
    const obstacles = try Obstacles.buildFromEntryEdge(arena.allocator(), &board, marine, entry);
    const found = try reach.reachFromEntryEdge(arena.allocator(), &obstacles, 400);
    try expectEqual(363, reach.reachDistance(&found, at(500, 300)));
    try expectEqual(null, reach.reachDistance(&found, at(500, 500)));
    try expectEqual(363, reach.reachDistance(&found, at(1500, 300)));
    // Over the platform's side edge, which only the entry stretch opens.
    try expectEqual(null, reach.reachDistance(&found, at(1000, 300)));
}

test "R-033 a Deploy goes round what stands behind the Entry Edge, on every side" {
    for ([_]geometry.Segment{
        .{ .a = at(0, 0), .b = at(5400, 0) },
        .{ .a = at(5400, 3600), .b = at(0, 3600) },
        .{ .a = at(0, 3600), .b = at(0, 0) },
        .{ .a = at(5400, 0), .b = at(5400, 3600) },
    }) |entry| {
        var s = Scenario.init(5400, 3600);
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const board = s.board();
        const a = arena.allocator();
        const obstacles = try Obstacles.buildFromEntryEdge(a, &board, marine, entry);
        const found = try reach.reachFromEntryEdge(a, &obstacles, 600);
        const middle = at(
            @divTrunc(entry.a.x + entry.b.x, 2),
            @divTrunc(entry.a.y + entry.b.y, 2),
        );
        const inwards = at(
            std.math.clamp(2700, middle.x - 300, middle.x + 300),
            std.math.clamp(1800, middle.y - 300, middle.y + 300),
        );
        try expectEqual(363, reach.reachDistance(&found, inwards));
    }
}

test "R-033 a Deploy walks round a wall by the Entry Edge" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 800, 200, 1200, 300);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const board = s.board();
    const a = arena.allocator();
    const entry: geometry.Segment = .{ .a = at(0, 0), .b = at(5400, 0) };
    const obstacles = try Obstacles.buildFromEntryEdge(a, &board, marine, entry);
    const found = try reach.reachFromEntryEdge(a, &obstacles, 900);
    // Straight would be 563. Down beside the wall to its far corner, then across, is about 696.
    try expectLength(690, 710, reach.reachDistance(&found, at(1000, 500)));
}

test "R-033 a Deploy that goes round a wall starts at the Entry Edge spot that reaches the end" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 800, 200, 1200, 300);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const board = s.board();
    const a = arena.allocator();
    const entry: geometry.Segment = .{ .a = at(0, 0), .b = at(5400, 0) };
    const obstacles = try Obstacles.buildFromEntryEdge(a, &board, marine, entry);
    const found = try reach.reachFromEntryEdge(a, &obstacles, 900);
    const end = at(1000, 500);
    const start = reach.reachStart(&found, end).?;
    // On the line the Base's centre travels along, and not straight above the end.
    try expectEqual(found.graph.source.line.a.y, start.y);
    try std.testing.expect(start.x != end.x);
    const from_start = try paths.shortestPath(a, &obstacles, start, end, 900);
    try std.testing.expect(from_start != null);
    try expectEqual(reach.reachDistance(&found, end).?, from_start.?.length);
    // Past the budget there is no start.
    const short = try reach.reachFromEntryEdge(a, &obstacles, 600);
    try expectEqual(null, reach.reachStart(&short, end));
    // A straight way starts straight above the end.
    const open = reach.reachStart(&found, at(2000, 300)).?;
    try expectEqual(2000, open.x);
}

test "reach agrees with the shortest path" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 800, 1200, 1200, 1300);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const board = s.board();
    const a = arena.allocator();
    const obstacles = try Obstacles.build(a, &board, marine, &.{});
    const found = try reach.reachFrom(a, &obstacles, at(1000, 1000), 900);
    for ([_]Point{ at(1000, 1600), at(1300, 1400), at(700, 1000), at(1000, 1000) }) |end| {
        const path = (try paths.shortestPath(a, &obstacles, at(1000, 1000), end, 900)).?;
        try expectEqual(path.length, reach.reachDistance(&found, end));
    }
    // Inside the wall, and too far.
    try expectEqual(null, reach.reachDistance(&found, at(1000, 1250)));
    try expectEqual(null, reach.reachDistance(&found, at(1000, 2000)));
}

/// Walls, a platform with a ramp and models, none placed with care.
fn scatter(s: *Scenario, random: std.Random) void {
    const high = s.rectangle(.platform, 3, 1200, 200, 1800, 700);
    const ramp = s.rectangle(.ramp, 1, 1350, 700, 1650, 1100);
    s.accessPoint(ramp, at(1350, 700), at(1650, 700));
    s.accessPoint(ramp, at(1350, 1100), at(1650, 1100));
    s.accessPoint(high, at(1200, 300), at(1200, 650));
    for (0..4) |_| {
        const x = random.intRangeAtMost(i32, 100, 1800);
        const y = random.intRangeAtMost(i32, 1200, 1800);
        _ = s.rectangle(.wall, 2, x, y, x + random.intRangeAtMost(i32, 40, 300), y + 60);
    }
    for (0..20) |_| {
        const x = random.intRangeAtMost(i32, 100, 1900);
        const y = random.intRangeAtMost(i32, 100, 1900);
        _ = s.model(2, 1, x, y, 32, 2, false);
    }
}

test "on scattered boards every shortest path walks, and reach gives its length" {
    var random: std.Random.DefaultPrng = .init(4);
    var found_count: u32 = 0;
    for (0..40) |_| {
        var s = Scenario.init(2000, 2000);
        scatter(&s, random.random());
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const board = s.board();
        const mover = ([_]Mover{ zergling, marine, stalker })[random.random().uintLessThan(u8, 3)];
        const obstacles = try Obstacles.build(a, &board, mover, &.{});
        const start = at(600, 900);
        const found = try reach.reachFrom(a, &obstacles, start, 1200);
        for (0..40) |_| {
            const end = at(
                random.random().intRangeAtMost(i32, 0, 2000),
                random.random().intRangeAtMost(i32, 0, 2000),
            );
            const path = try paths.shortestPath(a, &obstacles, start, end, 1200);
            const length = if (path) |p| p.length else null;
            try expectEqual(length, reach.reachDistance(&found, end));
            try expectEqual(length != null, reach.reachable(&found, end));
            const p = path orelse continue;
            const between = p.points[1 .. p.points.len - 1];
            const walked = traverse.checkPath(&obstacles, start, between, end);
            try expectEqual(traverse.PathCheck{ .ok = p.length }, walked);
            found_count += 1;
        }
    }
    try expect(found_count > 100);
}

/// A passage of the given width between two long walls, entered and left at a slant.
fn throughPassage(mover: Mover, width: i32) !?u32 {
    var s = Scenario.init(2000, 2000);
    _ = s.rectangle(.wall, 2, 0, 600, 800, 1000);
    _ = s.rectangle(.wall, 2, 800 + width, 600, 2000, 1000);
    return shortest(&s, mover, at(400, 300), at(1200, 1300), 2000);
}

test "R-028 a passage just as wide as the Base or the Gap Clearance is found" {
    for ([_]i32{ 126, 127, 128, 129, 130 }) |width| {
        try expectLength(1400, 1520, try throughPassage(marine, width));
    }
    for ([_]i32{ 100, 101, 102, 103 }) |width| {
        try expectLength(1400, 1520, try throughPassage(zergling, width));
    }
    try expectEqual(null, try throughPassage(marine, 125));
}

test "a passage as wide as the Base between a wall and the battlefield's side is found" {
    var s = Scenario.init(2000, 2000);
    _ = s.rectangle(.wall, 2, 126, 600, 2000, 1000);
    try expectLength(1460, 1540, try shortest(&s, marine, at(500, 300), at(500, 1300), 3000));
}

test "an access point just wide enough is found from a slant" {
    for ([_]i32{ 126, 127, 128, 130 }) |width| {
        var s = Scenario.init(2000, 2000);
        const high = s.rectangle(.platform, 3, 600, 200, 1400, 800);
        s.accessPoint(high, at(900, 800), at(900 + width, 800));
        try expectLength(860, 950, try shortest(&s, marine, at(600, 1100), at(700, 500), 2000));
    }
}

test "TC a board too crowded to search is refused" {
    var s = Scenario.init(5400, 5400);
    for (0..256) |index| {
        const column: i32 = @intCast(index % 16);
        const row: i32 = @intCast(index / 16);
        const unit: engine.UnitId = @intCast(2 + index / 16);
        _ = s.model(unit, 1, 300 + 300 * column, 300 + 300 * row, 32, 2, false);
    }
    const far = shortest(&s, marine, at(100, 100), at(5200, 5200), 8000);
    try std.testing.expectError(error.TooComplex, far);
}
