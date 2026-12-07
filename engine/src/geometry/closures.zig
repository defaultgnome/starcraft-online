//! Gap Clearance as segments: a segment shorter than `gapWidthMin` that joins two solid things
//! lies across a gap the mover cannot go through, so no leg or link crosses it. Only things on one
//! elevation layer make a gap, and a platform's edge counts on top of it as well as below.

const std = @import("std");
const Allocator = std.mem.Allocator;
const TerrainId = @import("../ids.zig").TerrainId;
const int_math = @import("int_math.zig");
const obstacle_types = @import("obstacles.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Layer = obstacle_types.Layer;
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;
const Segment = shapes.Segment;

/// A wall's or platform's edge, or a model: a segment (a point for a model) grown by `radius`.
const Solid = struct {
    segment: Segment,
    radius: i32,
    /// Null for a model.
    piece: ?TerrainId,
    layers: [2]Layer,
};

pub fn build(arena: Allocator, obstacles: *const Obstacles) Allocator.Error![]const Segment {
    const solids = try collect(arena, obstacles);
    const gap = obstacle_types.gapWidthMin(obstacles.mover);
    var result: std.ArrayList(Segment) = .empty;
    for (solids, 0..) |first, index| {
        for (solids[index + 1 ..]) |second| {
            if (!shareLayer(first, second)) continue;
            if (samePiece(obstacles, first, second)) continue;
            const reach = first.radius + second.radius + gap;
            if (!near(first.segment, second.segment, reach)) continue;
            try appendAcross(arena, &result, first.segment, second.segment, reach);
            try appendAcross(arena, &result, second.segment, first.segment, reach);
        }
    }
    return unique(result.items);
}

/// Cheap rejection: the segments' bounding boxes are under `reach` apart on both axes.
pub fn near(a: Segment, b: Segment, reach: i32) bool {
    if (@min(a.a.x, a.b.x) - @max(b.a.x, b.b.x) >= reach) return false;
    if (@min(b.a.x, b.b.x) - @max(a.a.x, a.b.x) >= reach) return false;
    if (@min(a.a.y, a.b.y) - @max(b.a.y, b.b.y) >= reach) return false;
    return @min(b.a.y, b.b.y) - @max(a.a.y, a.b.y) < reach;
}

/// Sorts and drops repeats, whichever way round: two models give one segment four times.
fn unique(segments: []Segment) []const Segment {
    if (segments.len == 0) return segments;
    for (segments) |*s| {
        if (order(s.b, s.a) == .lt) std.mem.swap(Point, &s.a, &s.b);
    }
    std.mem.sort(Segment, segments, {}, lessThan);
    var count: usize = 1;
    for (segments[1..]) |s| {
        if (std.meta.eql(s, segments[count - 1])) continue;
        segments[count] = s;
        count += 1;
    }
    return segments[0..count];
}

fn lessThan(_: void, first: Segment, second: Segment) bool {
    const start = order(first.a, second.a);
    if (start != .eq) return start == .lt;
    return order(first.b, second.b) == .lt;
}

fn order(a: Point, b: Point) std.math.Order {
    if (a.x != b.x) return std.math.order(a.x, b.x);
    return std.math.order(a.y, b.y);
}

fn collect(arena: Allocator, obstacles: *const Obstacles) Allocator.Error![]const Solid {
    const board = obstacles.board;
    const terrain = board.battlefield.terrain;
    var solids: std.ArrayList(Solid) = .empty;
    for (terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (piece.kind != .wall or !terrain_rules.blocksPassage(piece)) continue;
        if (!board.isPresent(id)) continue;
        for (piece.footprint, 0..) |a, corner| {
            const b = piece.footprint[(corner + 1) % piece.footprint.len];
            try solids.append(arena, .{
                .segment = .{ .a = a, .b = b },
                .radius = 0,
                .piece = id,
                .layers = .{ piece.on, piece.on },
            });
        }
    }
    for (obstacles.edges) |edge| {
        try solids.append(arena, .{
            .segment = edge.segment,
            .radius = 0,
            .piece = edge.piece,
            .layers = .{ terrain[edge.piece].on, edge.piece },
        });
    }
    for (obstacles.models) |model| {
        const layer = obstacles.layerAt(model.centre);
        try solids.append(arena, .{
            .segment = .{ .a = model.centre, .b = model.centre },
            .radius = model.radius,
            .piece = null,
            .layers = .{ layer, layer },
        });
    }
    return solids.items;
}

fn shareLayer(first: Solid, second: Solid) bool {
    for (first.layers) |a| {
        for (second.layers) |b| {
            if (a == b) return true;
        }
    }
    return false;
}

/// One physical piece has no gap in itself, nor have two of its parts that touch. Parts that
/// stand apart leave an opening like any other.
fn samePiece(obstacles: *const Obstacles, first: Solid, second: Solid) bool {
    const a = first.piece orelse return false;
    const b = second.piece orelse return false;
    if (a == b) return true;
    const terrain = obstacles.board.battlefield.terrain;
    if (!terrain_rules.sameGroup(terrain, a, b)) return false;
    return touching(terrain[a].footprint, terrain[b].footprint);
}

fn touching(first: []const Point, second: []const Point) bool {
    // One inside the other, or an edge of one meeting the other.
    if (polygon.containsPoint(second, first[0])) return true;
    for (second, 0..) |a, corner| {
        const b = second[(corner + 1) % second.len];
        if (polygon.segmentTouches(first, .{ .a = a, .b = b })) return true;
    }
    return false;
}

/// From each end of `from` to the closest point of `to`, where that is under `reach`.
fn appendAcross(
    arena: Allocator,
    result: *std.ArrayList(Segment),
    from: Segment,
    to: Segment,
    reach: i32,
) Allocator.Error!void {
    for ([_]Point{ from.a, from.b }) |end| {
        if (!int_math.pointSegmentCloser(end, to, reach)) continue;
        const closest = project(end, to);
        // Touching things leave no gap to cross.
        if (std.meta.eql(end, closest)) continue;
        try result.append(arena, .{ .a = end, .b = closest });
    }
}

/// The point of the segment closest to `p`, rounded to the grid.
fn project(p: Point, s: Segment) Point {
    const length_squared = int_math.distanceSquared(s.a, s.b);
    const along = int_math.dot(s.a, s.b, p);
    if (along <= 0) return s.a;
    if (along >= length_squared) return s.b;
    return .{
        .x = s.a.x + rounded(@as(i64, s.b.x - s.a.x) * along, length_squared),
        .y = s.a.y + rounded(@as(i64, s.b.y - s.a.y) * along, length_squared),
    };
}

fn rounded(numerator: i64, denominator: i64) i32 {
    return @intCast(@divFloor(2 * numerator + denominator, 2 * denominator));
}
