//! Where a shortest path may turn: the corners of the solid shapes grown by the Base's radius,
//! points along and either side of the access points, and the tight spots (ADR-0010).

const std = @import("std");
const Allocator = std.mem.Allocator;
const closures = @import("closures.zig");
const directions = @import("directions.zig");
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const obstacle_types = @import("obstacles.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const tight_spots = @import("tight_spots.zig");
const traverse = @import("traverse.zig");
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;
const Segment = shapes.Segment;

/// The widest spacing of the nodes along an access point, in 1/100 inch; wider on one long
/// enough to need more than `portal_node_count_max`.
const portal_node_spacing = 100;
/// Hard limit, in vertices: a footprint's corners, each grown into a 16-gon.
const grown_vertex_count_max = 16 * limits.footprint_vertex_count_max;

pub const Error = error{ OutOfMemory, TooComplex };

/// Where a move is measured from.
pub const Source = union(enum) {
    point: Point,
    /// The line a Deploying Base's centre is on while it touches the Entry Edge from outside
    /// (R-033).
    line: Segment,

    /// The point of the source closest to `target`.
    pub fn origin(source: Source, target: Point) Point {
        switch (source) {
            .point => |p| return p,
            // The line runs along a side of the battlefield, so clamping projects onto it.
            .line => |s| return .{
                .x = std.math.clamp(target.x, @min(s.a.x, s.b.x), @max(s.a.x, s.b.x)),
                .y = std.math.clamp(target.y, @min(s.a.y, s.b.y), @max(s.a.y, s.b.y)),
            },
        }
    }

    pub fn extent(source: Source) Segment {
        return switch (source) {
            .point => |p| .{ .a = p, .b = p },
            .line => |s| s,
        };
    }
};

/// Points within `range` of the source, appended to `nodes`. `obstacles` is already cut down to
/// what is that near.
pub fn append(
    arena: Allocator,
    nodes: *std.ArrayList(Point),
    obstacles: *const Obstacles,
    source: Source,
    range: u32,
) Error!void {
    // A Flying move is straight: nothing to turn round.
    if (obstacles.mover.flying) return;
    var collector: Collector = .{
        .arena = arena,
        .nodes = nodes,
        .obstacles = obstacles,
        .source = source,
        .range = range,
    };
    try collector.walls();
    try collector.edges();
    try collector.models();
    try collector.portals();
    for (try tight_spots.find(arena, obstacles)) |point| try collector.add(point);
}

const Collector = struct {
    arena: Allocator,
    nodes: *std.ArrayList(Point),
    obstacles: *const Obstacles,
    source: Source,
    range: u32,

    fn walls(collector: *Collector) Error!void {
        const board = collector.obstacles.board;
        const reach: i32 = @intCast(collector.range);
        for (board.battlefield.terrain, 0..) |piece, index| {
            if (piece.kind != .wall or !terrain_rules.blocksPassage(piece)) continue;
            if (!board.isPresent(@intCast(index))) continue;
            const box = polygon.boundingBox(piece.footprint);
            const diagonal: Segment = .{ .a = box.min, .b = box.max };
            const radius = collector.obstacles.mover.radius;
            if (!closures.near(collector.source.extent(), diagonal, reach + radius)) continue;
            try collector.around(piece.footprint, null);
        }
    }

    fn edges(collector: *Collector) Error!void {
        const terrain = collector.obstacles.board.battlefield.terrain;
        for (collector.obstacles.edges) |edge| {
            const ends = [_]Point{ edge.segment.a, edge.segment.b };
            // On top of the piece its edge is no obstacle (R-035).
            try collector.around(&ends, terrain[edge.piece].footprint);
        }
    }

    fn models(collector: *Collector) Error!void {
        var corners: [16]Point = undefined;
        for (collector.obstacles.models) |model| {
            const radius = model.radius + collector.obstacles.mover.radius;
            // A ring at each end of a spine; a round base's two ends are its centre.
            var arms: [2]Segment = undefined;
            for (shapes.spines(model, &arms)) |arm| {
                const ends = [_]Point{ arm.a, arm.b };
                for (ends[0..if (model.half_spine == 0) 1 else 2]) |end| {
                    const ring = directions.circumscribedPolygon(end, radius, &corners);
                    for (ring) |point| try collector.add(point);
                }
            }
        }
    }

    /// Points along each usable access point, kept as far from its ends as a centre must be,
    /// and either side of the outermost ones: a slanting leg cannot enter a narrow one.
    fn portals(collector: *Collector) Error!void {
        const mover = collector.obstacles.mover;
        const half_gap = @divTrunc(obstacle_types.gapWidthMin(mover) + 1, 2);
        // The extra 2 covers rounding the nodes to the grid.
        const margin: i32 = @max(mover.radius, half_gap) + 2;
        for (collector.obstacles.portals) |portal| {
            if (!portal.usable) continue;
            const s = portal.segment;
            const length: i32 = @intCast(int_math.lengthFloor(s.a, s.b));
            const inset = @min(margin, @divTrunc(length, 2));
            const span = length - 2 * inset;
            const wanted = std.math.divCeil(i32, span, portal_node_spacing) catch unreachable;
            const steps = @min(wanted, limits.portal_node_count_max - 1);
            var step: i32 = 0;
            while (step <= steps) : (step += 1) {
                const along = inset + if (steps == 0) 0 else @divTrunc(span * step, steps);
                const point = between(s, along, length);
                try collector.add(point);
                if (step != 0 and step != steps) continue;
                for (tight_spots.doorway(point, s, mover.radius)) |side| try collector.add(side);
            }
        }
    }

    /// The corners of the convex shape through `points`, grown by the mover's radius, except
    /// those on `footprint`.
    fn around(collector: *Collector, points: []const Point, footprint: ?[]const Point) Error!void {
        var grown: [grown_vertex_count_max]Point = undefined;
        var hull: [2 * grown_vertex_count_max]Point = undefined;
        var corners: [16]Point = undefined;
        var count: usize = 0;
        for (points) |p| {
            const radius = collector.obstacles.mover.radius;
            const ring = directions.circumscribedPolygon(p, radius, &corners);
            @memcpy(grown[count..][0..ring.len], ring);
            count += ring.len;
        }
        for (polygon.convexHull(grown[0..count], &hull)) |point| {
            if (footprint) |inside| {
                if (polygon.containsPointDeflated(inside, point, 1)) continue;
            }
            try collector.add(point);
        }
    }

    fn add(collector: *Collector, point: Point) Error!void {
        const origin = collector.source.origin(point);
        if (int_math.lengthFloor(origin, point) > collector.range) return;
        if (!traverse.positionClear(collector.obstacles, point)) return;
        // Soft limit: the move is refused.
        if (collector.nodes.items.len == limits.path_node_count_max) return error.TooComplex;
        try collector.nodes.append(collector.arena, point);
    }
};

/// The point `along` of `length` from the segment's start, rounded to the grid.
fn between(s: Segment, along: i32, length: i32) Point {
    return .{
        .x = s.a.x + @divFloor((s.b.x - s.a.x) * along + @divTrunc(length, 2), length),
        .y = s.a.y + @divFloor((s.b.y - s.a.y) * along + @divTrunc(length, 2), length),
    };
}
