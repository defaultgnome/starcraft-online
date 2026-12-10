//! The battlefield (a game's map): a rectangle from (0, 0) to (width, height) in 1/100 inch,
//! plus terrain. Not called `Map`, which would shadow JavaScript's `Map` in the generated types.

const std = @import("std");
const data = @import("data");
const geometry = @import("geometry.zig");
const TerrainId = @import("ids.zig").TerrainId;
const limits = geometry.limits;
const Terrain = geometry.Terrain;
const Allocator = std.mem.Allocator;
const MapPiece = std.meta.Child(@FieldType(data.Map, "terrain"));

pub const Battlefield = struct {
    width: i32,
    height: i32,
    terrain: []const Terrain,

    pub const ValidateError = error{
        SideOutOfRange,
        TooManyTerrain,
        TooManyVertices,
        CoordinateOutOfRange,
        NotConvex,
        WrongWinding,
        TooManyAccessPoints,
        AccessPointOffEdge,
        UnknownParent,
        StackTooDeep,
        EffectiveSizeTooLarge,
        GrassSize,
    };

    /// A shipped map as a battlefield, in `arena`.
    pub fn fromMap(arena: Allocator, map: data.Map) Allocator.Error!Battlefield {
        const terrain = try arena.alloc(Terrain, map.terrain.len);
        for (map.terrain, terrain) |source, *piece| piece.* = try pieceOf(arena, source);
        return .{ .width = map.width, .height = map.height, .terrain = terrain };
    }

    fn pieceOf(arena: Allocator, source: MapPiece) Allocator.Error!Terrain {
        const footprint = try arena.alloc(geometry.Point, source.footprint.len);
        for (source.footprint, footprint) |from, *to| to.* = .{ .x = from.x, .y = from.y };
        const access = try arena.alloc(geometry.Segment, source.access_points.len);
        for (source.access_points, access) |from, *to| to.* = .{
            .a = .{ .x = from.a.x, .y = from.a.y },
            .b = .{ .x = from.b.x, .y = from.b.y },
        };
        return .{
            .footprint = footprint,
            .size = source.size,
            // Same names on both sides: the switch fails to compile if data gains a kind.
            .kind = switch (source.kind) {
                inline else => |kind| @field(Terrain.Kind, @tagName(kind)),
            },
            .on = source.on,
            .access_points = access,
            .group = source.group,
        };
    }

    /// The load check: the geometry assumes a battlefield that passes it.
    pub fn validate(battlefield: *const Battlefield) ValidateError!void {
        const problem = battlefield.check() orelse return;
        return problem.fault.toError();
    }

    /// The load check's first problem, saying which piece is at fault: null when it passes.
    pub fn check(battlefield: *const Battlefield) ?Problem {
        var report: Report = .{ .arena = null };
        walk(battlefield, &report) catch |err| switch (err) {
            error.Stop => return report.first,
            error.OutOfMemory => unreachable, // No arena, so nothing is allocated.
        };
        return null;
    }

    /// Every problem of the load check, in check order, in `arena`: empty when it passes. The
    /// map builder shows them all.
    pub fn checkAll(
        battlefield: *const Battlefield,
        arena: Allocator,
    ) Allocator.Error![]const Problem {
        var report: Report = .{ .arena = arena };
        walk(battlefield, &report) catch |err| switch (err) {
            error.Stop => unreachable, // Only a report without an arena stops.
            error.OutOfMemory => |out_of_memory| return out_of_memory,
        };
        return report.problems.items;
    }

    /// `ValidateError` as data, for JSON, which has no error sets.
    pub const Fault = enum {
        side_out_of_range,
        too_many_terrain,
        too_many_vertices,
        coordinate_out_of_range,
        not_convex,
        wrong_winding,
        too_many_access_points,
        access_point_off_edge,
        unknown_parent,
        stack_too_deep,
        effective_size_too_large,
        grass_size,

        pub fn toError(fault: Fault) ValidateError {
            return switch (fault) {
                .side_out_of_range => error.SideOutOfRange,
                .too_many_terrain => error.TooManyTerrain,
                .too_many_vertices => error.TooManyVertices,
                .coordinate_out_of_range => error.CoordinateOutOfRange,
                .not_convex => error.NotConvex,
                .wrong_winding => error.WrongWinding,
                .too_many_access_points => error.TooManyAccessPoints,
                .access_point_off_edge => error.AccessPointOffEdge,
                .unknown_parent => error.UnknownParent,
                .stack_too_deep => error.StackTooDeep,
                .effective_size_too_large => error.EffectiveSizeTooLarge,
                .grass_size => error.GrassSize,
            };
        }
    };

    /// What the load check refused.
    pub const Problem = struct {
        fault: Fault,
        /// Null when the sides or the piece count are at fault.
        piece: ?TerrainId = null,
        /// The access point at fault, by its index in the piece's list; null when it is not one.
        access_point: ?u32 = null,
    };
};

const WalkError = Allocator.Error || error{Stop};

/// Where the load check puts what it finds. Without an arena it keeps the first and stops.
const Report = struct {
    arena: ?Allocator,
    problems: std.ArrayList(Battlefield.Problem) = .empty,
    first: ?Battlefield.Problem = null,

    fn add(report: *Report, problem: Battlefield.Problem) WalkError!void {
        const arena = report.arena orelse {
            report.first = problem;
            return error.Stop;
        };
        try report.problems.append(arena, problem);
    }

    fn addPiece(report: *Report, fault: Battlefield.Fault, piece: TerrainId) WalkError!void {
        try report.add(.{ .fault = fault, .piece = piece });
    }
};

fn walk(battlefield: *const Battlefield, report: *Report) WalkError!void {
    if (!sideInRange(battlefield.width)) try report.add(.{ .fault = .side_out_of_range });
    if (!sideInRange(battlefield.height)) try report.add(.{ .fault = .side_out_of_range });
    const terrain = battlefield.terrain;
    if (terrain.len > limits.terrain_count_max) {
        try report.add(.{ .fault = .too_many_terrain });
        // Past this a piece's index is no `TerrainId`.
        if (terrain.len > std.math.maxInt(TerrainId)) return;
    }
    for (terrain, 0..) |piece, index| try checkPiece(report, piece, @intCast(index));
    for (0..terrain.len) |index| try checkStack(report, terrain, @intCast(index));
}

fn checkPiece(report: *Report, piece: Terrain, index: TerrainId) WalkError!void {
    const corners_in_range = try checkFootprint(report, piece.footprint, index);
    try checkAccessPoints(report, piece, index, corners_in_range);
    // R-043: Grass is always Size 2 (rules Part 11).
    if (piece.kind == .grass and piece.size != limits.grass_size) {
        try report.addPiece(.grass_size, index);
    }
}

fn sideInRange(side: i32) bool {
    return side > 0 and side <= limits.battlefield_side_max;
}

fn pointInRange(p: geometry.Point) bool {
    if (@abs(p.x) > limits.terrain_coordinate_abs_max) return false;
    return @abs(p.y) <= limits.terrain_coordinate_abs_max;
}

/// Whether every corner is in range: the arithmetic of the shape checks asserts it.
fn checkFootprint(
    report: *Report,
    footprint: []const geometry.Point,
    index: TerrainId,
) WalkError!bool {
    if (footprint.len > limits.footprint_vertex_count_max) {
        try report.addPiece(.too_many_vertices, index);
    }
    for (footprint) |vertex| {
        if (pointInRange(vertex)) continue;
        try report.addPiece(.coordinate_out_of_range, index);
        return false;
    }
    if (!geometry.polygon.isConvex(footprint)) {
        try report.addPiece(.not_convex, index);
    } else if (!geometry.polygon.hasPositiveWinding(footprint)) {
        try report.addPiece(.wrong_winding, index);
    }
    return true;
}

fn checkAccessPoints(
    report: *Report,
    piece: Terrain,
    index: TerrainId,
    corners_in_range: bool,
) WalkError!void {
    if (piece.access_points.len > limits.access_point_count_max) {
        try report.addPiece(.too_many_access_points, index);
    }
    for (piece.access_points, 0..) |access, at| {
        const access_point: u32 = @intCast(at);
        if (!pointInRange(access.a) or !pointInRange(access.b)) {
            try report.add(.{
                .fault = .coordinate_out_of_range,
                .piece = index,
                .access_point = access_point,
            });
        } else if (corners_in_range and !liesOnOneEdge(piece.footprint, access)) {
            try report.add(.{
                .fault = .access_point_off_edge,
                .piece = index,
                .access_point = access_point,
            });
        }
    }
}

fn liesOnOneEdge(footprint: []const geometry.Point, access: geometry.Segment) bool {
    if (std.meta.eql(access.a, access.b)) return false;
    for (footprint, 0..) |vertex, index| {
        const side: geometry.Segment = .{
            .a = vertex,
            .b = footprint[(index + 1) % footprint.len],
        };
        if (!geometry.int_math.pointSegmentWithin(access.a, side, 0)) continue;
        if (geometry.int_math.pointSegmentWithin(access.b, side, 0)) return true;
    }
    return false;
}

/// The `on` chain from `index` reaches the ground within the limit (so it has no cycle).
fn checkStack(report: *Report, terrain: []const Terrain, index: TerrainId) WalkError!void {
    var current: ?usize = index;
    var size_sum: u32 = 0;
    for (0..limits.terrain_stack_depth_max) |_| {
        const piece = terrain[current orelse break];
        size_sum += piece.size;
        current = if (piece.on) |parent| parent else null;
        if (current) |parent| {
            if (parent >= terrain.len) return report.addPiece(.unknown_parent, index);
        }
    }
    if (current != null) return report.addPiece(.stack_too_deep, index);
    if (size_sum > limits.effective_size_max) try report.addPiece(.effective_size_too_large, index);
}

fn square(origin: i32, side: i32) [4]geometry.Point {
    return .{
        .{ .x = origin, .y = origin },
        .{ .x = origin + side, .y = origin },
        .{ .x = origin + side, .y = origin + side },
        .{ .x = origin, .y = origin + side },
    };
}

test "check names the piece at fault" {
    const good = square(100, 200);
    const concave = [_]geometry.Point{
        .{ .x = 0, .y = 0 },
        .{ .x = 400, .y = 0 },
        .{ .x = 200, .y = 100 },
        .{ .x = 400, .y = 400 },
        .{ .x = 0, .y = 400 },
    };
    const terrain = [_]Terrain{
        .{ .footprint = &good, .size = 2, .kind = .wall },
        .{ .footprint = &concave, .size = 2, .kind = .wall },
    };
    const field: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &terrain };
    const problem = field.check().?;
    try std.testing.expectEqual(Battlefield.Fault.not_convex, problem.fault);
    try std.testing.expectEqual(@as(?TerrainId, 1), problem.piece);
    try std.testing.expectError(error.NotConvex, field.validate());
}

test "check blames the sides without a piece, and passes a valid battlefield" {
    const flat: Battlefield = .{ .width = 0, .height = 3600, .terrain = &.{} };
    const problem = flat.check().?;
    try std.testing.expectEqual(Battlefield.Fault.side_out_of_range, problem.fault);
    try std.testing.expectEqual(@as(?TerrainId, null), problem.piece);
    const good: Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
    try std.testing.expectEqual(@as(?Battlefield.Problem, null), good.check());
    try good.validate();
}

test "checkAll reports every problem, each with its piece and access point" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const reversed = [_]geometry.Point{
        .{ .x = 0, .y = 0 },
        .{ .x = 0, .y = 100 },
        .{ .x = 100, .y = 100 },
        .{ .x = 100, .y = 0 },
    };
    const good = square(0, 100);
    const stray: geometry.Segment = .{ .a = .{ .x = 50, .y = 50 }, .b = .{ .x = 60, .y = 60 } };
    const on_edge: geometry.Segment = .{ .a = .{ .x = 0, .y = 0 }, .b = .{ .x = 50, .y = 0 } };
    const terrain = [_]Terrain{
        .{ .footprint = &reversed, .size = 2, .kind = .wall },
        .{
            .footprint = &good,
            .size = 3,
            .kind = .grass,
            .access_points = &.{ on_edge, stray },
            .on = 1,
        },
    };
    const field: Battlefield = .{ .width = 0, .height = 3600, .terrain = &terrain };
    const found = try field.checkAll(arena_state.allocator());
    const expected = [_]Battlefield.Problem{
        .{ .fault = .side_out_of_range },
        .{ .fault = .wrong_winding, .piece = 0 },
        .{ .fault = .access_point_off_edge, .piece = 1, .access_point = 1 },
        .{ .fault = .grass_size, .piece = 1 },
        .{ .fault = .stack_too_deep, .piece = 1 },
    };
    try std.testing.expectEqualSlices(Battlefield.Problem, &expected, found);
    // The first-problem path stops at the same first one.
    try std.testing.expectEqual(expected[0], field.check().?);
    const passes: Battlefield = .{ .width = 5400, .height = 3600, .terrain = terrain[0..0] };
    try std.testing.expectEqual(@as(usize, 0), (try passes.checkAll(arena_state.allocator())).len);
}
