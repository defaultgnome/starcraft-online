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

    /// The load check, saying which piece is at fault: null when the battlefield passes.
    pub fn check(battlefield: *const Battlefield) ?Problem {
        validateSide(battlefield.width) catch |err| return problemOf(err, null);
        validateSide(battlefield.height) catch |err| return problemOf(err, null);
        if (battlefield.terrain.len > limits.terrain_count_max) {
            return .{ .fault = .too_many_terrain, .piece = null };
        }
        for (battlefield.terrain, 0..) |piece, index| {
            checkPiece(piece) catch |err| return problemOf(err, index);
        }
        for (0..battlefield.terrain.len) |index| {
            validateStack(battlefield.terrain, index) catch |err| return problemOf(err, index);
        }
        return null;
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

        pub fn of(err: ValidateError) Fault {
            return switch (err) {
                error.SideOutOfRange => .side_out_of_range,
                error.TooManyTerrain => .too_many_terrain,
                error.TooManyVertices => .too_many_vertices,
                error.CoordinateOutOfRange => .coordinate_out_of_range,
                error.NotConvex => .not_convex,
                error.WrongWinding => .wrong_winding,
                error.TooManyAccessPoints => .too_many_access_points,
                error.AccessPointOffEdge => .access_point_off_edge,
                error.UnknownParent => .unknown_parent,
                error.StackTooDeep => .stack_too_deep,
                error.EffectiveSizeTooLarge => .effective_size_too_large,
                error.GrassSize => .grass_size,
            };
        }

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
        piece: ?TerrainId,
    };
};

fn problemOf(err: Battlefield.ValidateError, index: ?usize) Battlefield.Problem {
    // The piece count is at most `terrain_count_max` by now, so an index fits.
    return .{ .fault = .of(err), .piece = if (index) |at| @intCast(at) else null };
}

fn checkPiece(piece: Terrain) Battlefield.ValidateError!void {
    try validateFootprint(piece.footprint);
    try validateAccessPoints(piece);
    // R-043: Grass is always Size 2 (rules Part 11).
    if (piece.kind == .grass and piece.size != 2) return error.GrassSize;
}

fn validateSide(side: i32) Battlefield.ValidateError!void {
    if (side <= 0) return error.SideOutOfRange;
    if (side > limits.battlefield_side_max) return error.SideOutOfRange;
}

fn validatePoint(p: geometry.Point) Battlefield.ValidateError!void {
    if (@abs(p.x) > limits.terrain_coordinate_abs_max) return error.CoordinateOutOfRange;
    if (@abs(p.y) > limits.terrain_coordinate_abs_max) return error.CoordinateOutOfRange;
}

fn validateFootprint(footprint: []const geometry.Point) Battlefield.ValidateError!void {
    if (footprint.len > limits.footprint_vertex_count_max) return error.TooManyVertices;
    // Before the convexity check, whose arithmetic asserts the range.
    for (footprint) |vertex| try validatePoint(vertex);
    if (!geometry.polygon.isConvex(footprint)) return error.NotConvex;
    if (!geometry.polygon.hasPositiveWinding(footprint)) return error.WrongWinding;
}

fn validateAccessPoints(piece: Terrain) Battlefield.ValidateError!void {
    if (piece.access_points.len > limits.access_point_count_max) return error.TooManyAccessPoints;
    for (piece.access_points) |access| {
        try validatePoint(access.a);
        try validatePoint(access.b);
        if (!liesOnOneEdge(piece.footprint, access)) return error.AccessPointOffEdge;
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
fn validateStack(terrain: []const Terrain, index: usize) Battlefield.ValidateError!void {
    var current: ?usize = index;
    var size_sum: u32 = 0;
    for (0..limits.terrain_stack_depth_max) |_| {
        const piece = terrain[current orelse break];
        size_sum += piece.size;
        current = if (piece.on) |parent| parent else null;
        if (current) |parent| {
            if (parent >= terrain.len) return error.UnknownParent;
        }
    }
    if (current != null) return error.StackTooDeep;
    if (size_sum > std.math.maxInt(u8)) return error.EffectiveSizeTooLarge;
}

fn square(origin: i32, side: i32) [4]geometry.Point {
    return .{
        .{ .x = origin, .y = origin },
        .{ .x = origin + side, .y = origin },
        .{ .x = origin + side, .y = origin + side },
        .{ .x = origin, .y = origin + side },
    };
}

test "Fault and ValidateError convert both ways" {
    for (std.enums.values(Battlefield.Fault)) |fault| {
        try std.testing.expectEqual(fault, Battlefield.Fault.of(fault.toError()));
    }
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
