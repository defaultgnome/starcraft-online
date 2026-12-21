//! The load checks of a battlefield, and the test map.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const geometry = engine.geometry;
const Terrain = geometry.Terrain;
const Point = geometry.Point;
const proving_ground = @import("../maps/proving_ground.zig");

const square = [_]Point{
    .{ .x = 0, .y = 0 },     .{ .x = 100, .y = 0 },
    .{ .x = 100, .y = 100 }, .{ .x = 0, .y = 100 },
};
const wall: Terrain = .{ .footprint = &square, .size = 2, .kind = .wall };

fn expectLoad(expected: engine.Battlefield.ValidateError!void, terrain: []const Terrain) !void {
    const battlefield: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = terrain };
    try std.testing.expectEqual(expected, battlefield.validate());
}

test "the proving ground loads" {
    try proving_ground.battlefield.validate();
}

test "every shipped map loads" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for (data.maps) |map| {
        const battlefield = try engine.Battlefield.fromMap(arena.allocator(), map);
        try std.testing.expectEqual(map.width, battlefield.width);
        try std.testing.expectEqual(map.terrain.len, battlefield.terrain.len);
        try battlefield.validate();
    }
}

test "shipped maps put access points only on ramps, and every platform has a way in" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const mover: geometry.obstacles.Mover = .{
        .unit = 1,
        .owner = 0,
        .radius = geometry.limits.base_radius_max,
        .size = 1,
        .flying = false,
    };
    for (data.maps) |map| {
        const battlefield = try engine.Battlefield.fromMap(arena.allocator(), map);
        const terrain = battlefield.terrain;
        for (terrain, 0..) |piece, id| {
            if (piece.kind != .ramp) try std.testing.expectEqual(0, piece.access_points.len);
            if (piece.kind != .platform) continue;
            try std.testing.expect(!geometry.isImpassable(terrain, @intCast(id)));
        }
        const present = geometry.allPresent(terrain.len);
        const board: geometry.Board = .init(&battlefield, present, &.{});
        const built: geometry.obstacles.Obstacles =
            try .build(arena.allocator(), &board, mover, &.{});
        // The largest Base steps onto the platform beside the access point, else what the ramp
        // stands on.
        for (built.portals) |portal| {
            const ramp = terrain[portal.inner.?];
            try std.testing.expectEqual(besides(terrain, ramp, portal.segment), portal.outer);
        }
    }
}

fn besides(terrain: []const Terrain, ramp: Terrain, access: geometry.Segment) ?engine.TerrainId {
    var one_way = ramp;
    one_way.access_points = &.{access};
    for (terrain, 0..) |piece, id| {
        if (piece.kind != .platform) continue;
        if (!geometry.isImpassable(&.{ piece, one_way }, 0)) return @intCast(id);
    }
    return ramp.on;
}

test "sides are positive and at most the limit" {
    const side_max = geometry.limits.battlefield_side_max;
    var battlefield: engine.Battlefield = .{ .width = side_max, .height = 1, .terrain = &.{} };
    try battlefield.validate();
    battlefield.width = side_max + 1;
    try std.testing.expectError(error.SideOutOfRange, battlefield.validate());
    battlefield.width = 1;
    battlefield.height = 0;
    try std.testing.expectError(error.SideOutOfRange, battlefield.validate());
}

test "terrain count" {
    const pieces: [geometry.limits.terrain_count_max + 1]Terrain = @splat(wall);
    try expectLoad({}, pieces[0..geometry.limits.terrain_count_max]);
    try expectLoad(error.TooManyTerrain, &pieces);
}

test "footprints are convex, positively wound, small and in range" {
    var piece = wall;
    const many: [geometry.limits.footprint_vertex_count_max + 1]Point = @splat(square[0]);
    piece.footprint = &many;
    try expectLoad(error.TooManyVertices, &.{piece});
    piece.footprint = square[0..2];
    try expectLoad(error.NotConvex, &.{piece});
    piece.footprint = &.{ square[3], square[2], square[1], square[0] };
    try expectLoad(error.WrongWinding, &.{piece});
    const edge_of_range = geometry.limits.terrain_coordinate_abs_max;
    piece.footprint = &.{ square[0], square[1], .{ .x = 0, .y = edge_of_range } };
    try expectLoad({}, &.{piece});
    const far = geometry.limits.terrain_coordinate_abs_max + 1;
    piece.footprint = &.{ square[0], square[1], .{ .x = 0, .y = far } };
    try expectLoad(error.CoordinateOutOfRange, &.{piece});
}

test "access points lie along one footprint edge" {
    var piece: Terrain = .{ .footprint = &square, .size = 1, .kind = .platform };
    piece.access_points = &.{.{ .a = .{ .x = 100, .y = 20 }, .b = .{ .x = 100, .y = 80 } }};
    try expectLoad({}, &.{piece});
    // Across two edges, inside, and a single point.
    for ([_]geometry.Segment{
        .{ .a = .{ .x = 100, .y = 20 }, .b = .{ .x = 20, .y = 100 } },
        .{ .a = .{ .x = 50, .y = 20 }, .b = .{ .x = 50, .y = 80 } },
        .{ .a = .{ .x = 100, .y = 20 }, .b = .{ .x = 100, .y = 20 } },
    }) |bad| {
        piece.access_points = &.{bad};
        try expectLoad(error.AccessPointOffEdge, &.{piece});
    }
    const five: [geometry.limits.access_point_count_max + 1]geometry.Segment =
        @splat(.{ .a = square[0], .b = square[1] });
    piece.access_points = &five;
    try expectLoad(error.TooManyAccessPoints, &.{piece});
    const far = geometry.limits.terrain_coordinate_abs_max + 1;
    piece.access_points = &.{.{ .a = square[0], .b = .{ .x = far, .y = 0 } }};
    try expectLoad(error.CoordinateOutOfRange, &.{piece});
}

test "stacks are bounded and end on the ground" {
    var pieces: [5]Terrain = @splat(wall);
    for (pieces[1..], 0..) |*piece, parent| piece.on = @intCast(parent);
    try expectLoad({}, pieces[0..geometry.limits.terrain_stack_depth_max]);
    try expectLoad(error.StackTooDeep, &pieces);
    pieces[0].on = 1;
    try expectLoad(error.StackTooDeep, pieces[0..2]);
    pieces[0].on = 9;
    try expectLoad(error.UnknownParent, pieces[0..1]);
}

test "an Effective Size fits a byte" {
    var pieces: [2]Terrain = @splat(wall);
    pieces[0].size = 200;
    pieces[1].size = 100;
    pieces[1].on = 0;
    try expectLoad(error.EffectiveSizeTooLarge, &pieces);
}

test "R-043 grass is Size 2" {
    var piece = wall;
    piece.kind = .grass;
    try expectLoad({}, &.{piece});
    piece.size = 1;
    try expectLoad(error.GrassSize, &.{piece});
}
