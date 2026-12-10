//! What the map builder asks of the engine: the load check, line of sight and the obstacles of
//! Gap Clearance, on a bare battlefield (no Units). Answers come from the same geometry the game
//! uses (ADR-0009, ADR-0010).

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Battlefield = @import("battlefield.zig").Battlefield;
const geometry = @import("geometry.zig");
const ids = @import("ids.zig");
const scene = @import("query/scene.zig");
const limits = geometry.limits;
const obstacles_mod = geometry.obstacles;
const Segment = geometry.Segment;
const TerrainId = ids.TerrainId;
const Viewpoint = geometry.Viewpoint;

/// A subset of `wasm_abi.RunError`, so a refused call has a message.
pub const Error = Allocator.Error || error{ InvalidMap, InvalidBase, OutsideBattlefield };

/// The smallest Base (25 mm), so a probe's gap width is the Gap Clearance itself.
const probe_radius = geometry.baseRadiusFromMillimetres(25);

pub const BattlefieldCheck = struct {
    /// Every problem of the load check, in check order; empty when the battlefield passes.
    problems: []const Battlefield.Problem,
};

pub const LineOfSight = struct {
    visible: bool,
    /// One model is hidden at the foot of the HIGH GROUND the other stands on (R-039).
    dead_zone: bool,
    /// Pieces whose cover applies to this pair: a line through one is blocked.
    blockers: []const TerrainId,
    /// A clear line between the bases (centre to centre first); null when not visible.
    line: ?Segment,
};

pub const Clearance = struct {
    /// The narrowest gap passed, in 1/100 inch.
    gap_width: i32,
    /// Segments across gaps narrower than `gap_width`: no move crosses one.
    closures: []const Segment,
    /// Platform and ramp edges with no way through.
    edges: []const obstacles_mod.Edge,
    /// Access points; an unusable one is narrower than `gap_width` and as solid as the edge.
    portals: []const obstacles_mod.Portal,
};

pub const ClearanceObstacles = struct {
    /// Walls a ground model never crosses (Size 2 and above).
    walls: []const TerrainId,
    /// Gap Clearance of Size 2 and below.
    small: Clearance,
    /// Gap Clearance of Size 3 and above.
    large: Clearance,
};

pub fn checkBattlefield(
    arena: Allocator,
    map: *const Battlefield,
) Allocator.Error!BattlefieldCheck {
    return .{ .problems = try map.checkAll(arena) };
}

pub fn lineOfSight(
    arena: Allocator,
    map: *const Battlefield,
    a: Viewpoint,
    b: Viewpoint,
) Error!LineOfSight {
    map.validate() catch return error.InvalidMap;
    try checkViewpoint(map, a);
    try checkViewpoint(map, b);
    const board = geometry.Board.init(map, geometry.allPresent(map.terrain.len), &.{});
    const sight = geometry.line_of_sight;
    const dead_zone = sight.inDeadZone(&board, a, b);
    const mask = sight.coverBlockers(&board, a, b);
    var line: ?Segment = null;
    if (!dead_zone) {
        line = if (mask == 0)
            Segment{ .a = a.circle.centre, .b = b.circle.centre }
        else
            sight.clearLine(&board, mask, a.circle, b.circle);
    }
    return .{
        .visible = line != null,
        .dead_zone = dead_zone,
        .blockers = try maskIds(arena, mask),
        .line = line,
    };
}

pub fn clearanceObstacles(arena: Allocator, map: *const Battlefield) Error!ClearanceObstacles {
    map.validate() catch return error.InvalidMap;
    const board = try arena.create(geometry.Board);
    board.* = geometry.Board.init(map, geometry.allPresent(map.terrain.len), &.{});
    return .{
        .walls = try walls(arena, map),
        .small = try clearanceOf(arena, board, 1, limits.gap_clearance_small),
        .large = try clearanceOf(arena, board, 3, limits.gap_clearance_large),
    };
}

/// The trust check for a viewpoint from the browser: the geometry only asserts these.
fn checkViewpoint(map: *const Battlefield, viewpoint: Viewpoint) Error!void {
    const radius = viewpoint.circle.radius;
    if (radius < 1 or radius > limits.base_radius_max) return error.InvalidBase;
    if (!scene.onBattlefield(map, viewpoint.circle.centre)) return error.OutsideBattlefield;
    if (viewpoint.footing) |footing| {
        if (!scene.onBattlefield(map, footing)) return error.OutsideBattlefield;
    }
}

fn maskIds(arena: Allocator, mask: geometry.TerrainMask) Allocator.Error![]const TerrainId {
    const found = try arena.alloc(TerrainId, @popCount(mask));
    var left = mask;
    // One turn per set bit.
    for (found) |*slot| {
        slot.* = @intCast(@ctz(left));
        left &= left - 1;
    }
    assert(left == 0);
    return found;
}

fn walls(arena: Allocator, map: *const Battlefield) Allocator.Error![]const TerrainId {
    var found: std.ArrayList(TerrainId) = .empty;
    for (map.terrain, 0..) |piece, index| {
        if (piece.kind != .wall or !geometry.blocksPassage(piece)) continue;
        try found.append(arena, @intCast(index));
    }
    return found.items;
}

/// What a probe mover of `size` finds in its way, the narrowest it fits through being `gap`.
fn clearanceOf(
    arena: Allocator,
    board: *const geometry.Board,
    size: u8,
    gap: i32,
) Allocator.Error!Clearance {
    const mover: obstacles_mod.Mover = .{
        .unit = 0,
        .owner = 0,
        .radius = probe_radius,
        .size = size,
        .flying = false,
    };
    assert(obstacles_mod.gapWidthMin(mover) == gap);
    const built = try obstacles_mod.Obstacles.build(arena, board, mover, &.{});
    return .{
        .gap_width = gap,
        .closures = built.closures,
        .edges = built.edges,
        .portals = built.portals,
    };
}

fn square(origin: geometry.Point, side: i32) [4]geometry.Point {
    return .{
        origin,
        .{ .x = origin.x + side, .y = origin.y },
        .{ .x = origin.x + side, .y = origin.y + side },
        .{ .x = origin.x, .y = origin.y + side },
    };
}

fn viewpointAt(x: i32, y: i32, size: u8) Viewpoint {
    const circle: geometry.Circle = .{ .centre = .{ .x = x, .y = y }, .radius = 63 };
    return .{ .circle = circle, .size = size, .flying = false };
}

test "checkBattlefield passes a valid battlefield and names the piece at fault" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const empty: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
    try std.testing.expectEqual(@as(usize, 0), (try checkBattlefield(arena, &empty)).problems.len);

    const footprint = square(.{ .x = 0, .y = 0 }, 200);
    const loop = [_]geometry.Terrain{
        .{ .footprint = &footprint, .size = 1, .kind = .platform, .on = 1 },
        .{ .footprint = &footprint, .size = 1, .kind = .platform, .on = 0 },
    };
    const cyclic: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &loop };
    const both = [_]Battlefield.Problem{
        .{ .fault = .stack_too_deep, .piece = 0 },
        .{ .fault = .stack_too_deep, .piece = 1 },
    };
    const looped = try checkBattlefield(arena, &cyclic);
    try std.testing.expectEqualSlices(Battlefield.Problem, &both, looped.problems);

    const big = square(.{ .x = 0, .y = 0 }, 400);
    const stray = [_]geometry.Terrain{.{
        .footprint = &big,
        .size = 1,
        .kind = .platform,
        .access_points = &.{.{ .a = .{ .x = 50, .y = 50 }, .b = .{ .x = 150, .y = 50 } }},
    }};
    const off_edge: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &stray };
    const off = (try checkBattlefield(arena, &off_edge)).problems;
    const expected: Battlefield.Problem = .{
        .fault = .access_point_off_edge,
        .piece = 0,
        .access_point = 0,
    };
    try std.testing.expectEqualSlices(Battlefield.Problem, &.{expected}, off);
}

test "lineOfSight on an empty battlefield is clear centre to centre" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const map: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
    const a = viewpointAt(500, 500, 1);
    const b = viewpointAt(2500, 500, 1);
    const sight = try lineOfSight(arena_state.allocator(), &map, a, b);
    try std.testing.expect(sight.visible);
    try std.testing.expect(!sight.dead_zone);
    try std.testing.expectEqual(@as(usize, 0), sight.blockers.len);
    const centres: Segment = .{ .a = a.circle.centre, .b = b.circle.centre };
    try std.testing.expectEqual(centres, sight.line.?);
}

test "lineOfSight is blocked by a piece as tall as the models" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const footprint = [_]geometry.Point{
        .{ .x = 1000, .y = 0 },
        .{ .x = 1200, .y = 0 },
        .{ .x = 1200, .y = 3600 },
        .{ .x = 1000, .y = 3600 },
    };
    const wall = [_]geometry.Terrain{.{ .footprint = &footprint, .size = 3, .kind = .wall }};
    const map: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &wall };
    const sight = try lineOfSight(
        arena_state.allocator(),
        &map,
        viewpointAt(300, 1800, 1),
        viewpointAt(2000, 1800, 1),
    );
    try std.testing.expect(!sight.visible);
    try std.testing.expectEqualSlices(TerrainId, &.{0}, sight.blockers);
    try std.testing.expectEqual(@as(?Segment, null), sight.line);
}

test "lineOfSight finds a clear line past a narrow piece, and agrees with the geometry" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // Hides the centres, but the bases are wide enough to see round either end.
    const post = [_]geometry.Point{
        .{ .x = 1000, .y = 1790 },
        .{ .x = 1020, .y = 1790 },
        .{ .x = 1020, .y = 1810 },
        .{ .x = 1000, .y = 1810 },
    };
    const terrain = [_]geometry.Terrain{.{ .footprint = &post, .size = 3, .kind = .wall }};
    const map: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &terrain };
    const a = viewpointAt(500, 1800, 1);
    const b = viewpointAt(1500, 1800, 1);
    const sight = try lineOfSight(arena, &map, a, b);
    try std.testing.expect(sight.visible);
    try std.testing.expectEqualSlices(TerrainId, &.{0}, sight.blockers);
    try std.testing.expect(!geometry.polygon.segmentTouches(&post, sight.line.?));
    const board = geometry.Board.init(&map, geometry.allPresent(1), &.{});
    try std.testing.expectEqual(
        geometry.line_of_sight.visible(&board, a, b),
        sight.visible,
    );
}

test "lineOfSight refuses what the geometry would only assert" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const map: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
    const good = viewpointAt(500, 500, 1);
    var point = good;
    point.circle.radius = 0;
    try std.testing.expectError(error.InvalidBase, lineOfSight(arena, &map, point, good));
    var outside = good;
    outside.circle.centre.x = map.width + 1;
    try std.testing.expectError(error.OutsideBattlefield, lineOfSight(arena, &map, good, outside));
    var off_footing = good;
    off_footing.footing = .{ .x = -1, .y = 0 };
    try std.testing.expectError(
        error.OutsideBattlefield,
        lineOfSight(arena, &map, off_footing, good),
    );
    const concave = [_]geometry.Point{
        .{ .x = 0, .y = 0 },
        .{ .x = 400, .y = 0 },
        .{ .x = 200, .y = 100 },
        .{ .x = 400, .y = 400 },
        .{ .x = 0, .y = 400 },
    };
    const terrain = [_]geometry.Terrain{.{ .footprint = &concave, .size = 2, .kind = .wall }};
    const bad: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &terrain };
    try std.testing.expectError(error.InvalidMap, lineOfSight(arena, &bad, good, good));
    try std.testing.expectError(error.InvalidMap, clearanceObstacles(arena, &bad));
}

test "clearanceObstacles closes a 2 inch gap only for Large movers" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const first = square(.{ .x = 1000, .y = 1000 }, 400);
    const second = square(.{ .x = 1000, .y = 1600 }, 400);
    const terrain = [_]geometry.Terrain{
        .{ .footprint = &first, .size = 2, .kind = .wall },
        .{ .footprint = &second, .size = 2, .kind = .wall },
    };
    const map: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &terrain };
    const found = try clearanceObstacles(arena_state.allocator(), &map);
    try std.testing.expectEqualSlices(TerrainId, &.{ 0, 1 }, found.walls);
    try std.testing.expectEqual(@as(i32, 100), found.small.gap_width);
    try std.testing.expectEqual(@as(i32, 300), found.large.gap_width);
    try std.testing.expectEqual(@as(usize, 0), found.small.closures.len);
    try std.testing.expect(found.large.closures.len > 0);
}

test "clearanceObstacles marks a narrow access point unusable for Large movers" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const footprint = square(.{ .x = 1000, .y = 1000 }, 800);
    const gate: Segment = .{ .a = .{ .x = 1000, .y = 1300 }, .b = .{ .x = 1000, .y = 1500 } };
    const terrain = [_]geometry.Terrain{.{
        .footprint = &footprint,
        .size = 1,
        .kind = .platform,
        .access_points = &.{gate},
    }};
    const map: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &terrain };
    const found = try clearanceObstacles(arena_state.allocator(), &map);
    try std.testing.expectEqual(@as(usize, 1), found.small.portals.len);
    try std.testing.expect(found.small.portals[0].usable);
    try std.testing.expect(!found.large.portals[0].usable);
    try std.testing.expect(found.large.edges.len > 0);
}
