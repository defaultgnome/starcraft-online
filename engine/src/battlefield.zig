//! The battlefield (a game's map): a rectangle from (0, 0) to (width, height) in 1/100 inch,
//! plus terrain. Not called `Map`, which would shadow JavaScript's `Map` in the generated types.

const std = @import("std");
const geometry = @import("geometry.zig");
const limits = geometry.limits;
const Terrain = geometry.Terrain;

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

    /// The load check: the geometry assumes a battlefield that passes it.
    pub fn validate(battlefield: *const Battlefield) ValidateError!void {
        try validateSide(battlefield.width);
        try validateSide(battlefield.height);
        if (battlefield.terrain.len > limits.terrain_count_max) return error.TooManyTerrain;
        for (battlefield.terrain) |piece| {
            try validateFootprint(piece.footprint);
            try validateAccessPoints(piece);
            // R-043: Grass is always Size 2 (rules Part 11).
            if (piece.kind == .grass and piece.size != 2) return error.GrassSize;
        }
        for (0..battlefield.terrain.len) |index| try validateStack(battlefield.terrain, index);
    }
};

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
