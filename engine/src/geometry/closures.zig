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
const TerrainMask = @import("board.zig").TerrainMask;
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
    /// A platform's or ramp's edge, which a centre on top may run along.
    edge: bool,
};

pub const Closures = struct {
    segments: []const Segment,
    /// Where a closure across a gap on top of a platform meets its edge. A centre running along
    /// the edge only touches the closure there, so it must keep off these points (R-035).
    edge_ends: []const Point,
};

pub fn build(arena: Allocator, obstacles: *const Obstacles) Allocator.Error!Closures {
    const solids = try collect(arena, obstacles);
    const gap = obstacle_types.gapWidthMin(obstacles.mover);
    var found: Found = .{ .terrain = obstacles.board.battlefield.terrain };
    for (solids, 0..) |first, index| {
        for (solids[index + 1 ..]) |second| {
            if (!shareLayer(first, second)) continue;
            if (samePiece(obstacles, first, second)) continue;
            const reach = first.radius + second.radius + gap;
            if (!near(first.segment, second.segment, reach)) continue;
            try found.across(arena, first, second, reach);
            try found.across(arena, second, first, reach);
        }
    }
    return .{
        .segments = unique(found.segments.items),
        .edge_ends = uniquePoints(found.edge_ends.items),
    };
}

/// Cheap rejection: the segments' bounding boxes are under `reach` apart on both axes.
pub fn near(a: Segment, b: Segment, reach: i32) bool {
    if (@min(a.a.x, a.b.x) - @max(b.a.x, b.b.x) >= reach) return false;
    if (@min(b.a.x, b.b.x) - @max(a.a.x, a.b.x) >= reach) return false;
    if (@min(a.a.y, a.b.y) - @max(b.a.y, b.b.y) >= reach) return false;
    return @min(b.a.y, b.b.y) - @max(a.a.y, a.b.y) < reach;
}

fn uniquePoints(points: []Point) []const Point {
    if (points.len == 0) return points;
    std.mem.sort(Point, points, {}, pointLess);
    var count: usize = 1;
    for (points[1..]) |p| {
        if (std.meta.eql(p, points[count - 1])) continue;
        points[count] = p;
        count += 1;
    }
    return points[0..count];
}

fn pointLess(_: void, a: Point, b: Point) bool {
    return order(a, b) == .lt;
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
        if (obstacles.passable & (@as(TerrainMask, 1) << @intCast(id)) != 0) continue;
        for (piece.footprint, 0..) |a, corner| {
            const b = piece.footprint[(corner + 1) % piece.footprint.len];
            try solids.append(arena, .{
                .segment = .{ .a = a, .b = b },
                .radius = 0,
                .piece = id,
                .layers = .{ piece.on, piece.on },
                .edge = false,
            });
        }
    }
    for (obstacles.edges) |edge| {
        try solids.append(arena, .{
            .segment = edge.segment,
            .radius = 0,
            .piece = edge.piece,
            .layers = .{ terrain[edge.piece].on, edge.piece },
            .edge = true,
        });
    }
    for (obstacles.models) |model| {
        const layer = obstacles.layerAt(model.centre);
        var arms: [2]Segment = undefined;
        for (shapes.spines(model, &arms)) |arm| {
            try solids.append(arena, .{
                .segment = arm,
                .radius = model.radius,
                .piece = null,
                .layers = .{ layer, layer },
                .edge = false,
            });
        }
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

const Found = struct {
    terrain: []const terrain_rules.Terrain,
    segments: std.ArrayList(Segment) = .empty,
    edge_ends: std.ArrayList(Point) = .empty,

    /// From each end of `from` to the closest point of `to`, where that is under `reach`.
    fn across(found: *Found, arena: Allocator, from: Solid, to: Solid, reach: i32) !void {
        for ([_]Point{ from.segment.a, from.segment.b }) |end| {
            if (!int_math.pointSegmentCloser(end, to.segment, reach)) continue;
            const closest = project(end, to.segment);
            // Touching things leave no gap to cross.
            if (std.meta.eql(end, closest)) continue;
            try found.segments.append(arena, .{ .a = end, .b = closest });
            if (found.onTop(to, end)) try found.edge_ends.append(arena, closest);
            if (found.onTop(from, closest)) try found.edge_ends.append(arena, end);
        }
    }

    /// `solid` is an edge and `other`, the closure's far end, is on its piece.
    fn onTop(found: *const Found, solid: Solid, other: Point) bool {
        if (!solid.edge) return false;
        return polygon.containsPoint(found.terrain[solid.piece.?].footprint, other);
    }
};

/// The point of the segment closest to `p`, rounded to the grid.
pub fn project(p: Point, s: Segment) Point {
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
