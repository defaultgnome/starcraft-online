//! Turning points where the grown corners do not fit: openings only just wide enough, whose one
//! way through is near their middle line.

const std = @import("std");
const Allocator = std.mem.Allocator;
const closures = @import("closures.zig");
const int_math = @import("int_math.zig");
const obstacle_types = @import("obstacles.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;
const Segment = shapes.Segment;

/// Rounding allowance, in 1/100 inch: a doorway stands this much further off than the radius.
const node_clearance = 2;
/// In 1/100 inch: an opening under this much wider than the Base has no room for the grown
/// corners of both its sides.
const tight_margin = 2 * node_clearance;

/// The points either side of `middle`, off the line through it along `across`, far enough for
/// the Base to be clear of what the line joins.
pub fn doorway(middle: Point, across: Segment, radius: i32) [2]Point {
    const dx: i64 = across.b.x - across.a.x;
    const dy: i64 = across.b.y - across.a.y;
    const length: i64 = int_math.lengthFloor(across.a, across.b);
    const x: i32 = @intCast(@divTrunc(-dy * (radius + node_clearance), length));
    const y: i32 = @intCast(@divTrunc(dx * (radius + node_clearance), length));
    return .{
        .{ .x = middle.x + x, .y = middle.y + y },
        .{ .x = middle.x - x, .y = middle.y - y },
    };
}

/// For every opening the mover only just goes through: its middle and the doorway there, each
/// once.
pub fn find(arena: Allocator, obstacles: *const Obstacles) Allocator.Error![]const Point {
    var found: std.ArrayList(Point) = .empty;
    const narrowest = obstacle_types.gapWidthMin(obstacles.mover) - node_clearance;
    const widest = 2 * obstacles.mover.radius + tight_margin;
    // A mover whose Gap Clearance is well over its Base has room at every opening it may use.
    if (narrowest > widest) return found.items;
    const solids = try collect(arena, obstacles);
    for (solids, 0..) |first, index| {
        for (solids[index + 1 ..]) |second| {
            const reach = first.radius + second.radius + widest + 1;
            if (!closures.near(first.segment, second.segment, reach)) continue;
            for ([_][2]Solid{ .{ first, second }, .{ second, first } }) |pair| {
                for ([_]Point{ pair[0].segment.a, pair[0].segment.b }) |end| {
                    const closest = closures.project(end, pair[1].segment);
                    const length: i32 = @intCast(int_math.lengthFloor(end, closest));
                    const width = length - pair[0].radius - pair[1].radius;
                    if (length == 0 or width < narrowest or width > widest) continue;
                    const across: Segment = .{ .a = end, .b = closest };
                    const along = pair[0].radius + @divTrunc(width, 2);
                    const middle: Point = .{
                        .x = end.x + @divTrunc((closest.x - end.x) * along, length),
                        .y = end.y + @divTrunc((closest.y - end.y) * along, length),
                    };
                    try found.append(arena, middle);
                    try found.appendSlice(arena, &doorway(middle, across, obstacles.mover.radius));
                }
            }
        }
    }
    return unique(found.items);
}

/// A side of an opening: a segment, or a point for a model, grown by `radius`.
const Solid = struct {
    segment: Segment,
    radius: i32,
};

/// Walls too tall to cross, solid edges, models and the battlefield's sides.
fn collect(arena: Allocator, obstacles: *const Obstacles) Allocator.Error![]const Solid {
    const board = obstacles.board;
    var solids: std.ArrayList(Solid) = .empty;
    for (board.battlefield.terrain, 0..) |piece, index| {
        if (piece.kind != .wall or !terrain_rules.blocksPassage(piece)) continue;
        if (!board.isPresent(@intCast(index))) continue;
        for (piece.footprint, 0..) |a, corner| {
            const b = piece.footprint[(corner + 1) % piece.footprint.len];
            try solids.append(arena, .{ .segment = .{ .a = a, .b = b }, .radius = 0 });
        }
    }
    for (obstacles.edges) |edge| {
        try solids.append(arena, .{ .segment = edge.segment, .radius = 0 });
    }
    for (obstacles.models) |model| {
        var arms: [2]Segment = undefined;
        for (shapes.spines(model, &arms)) |arm| {
            try solids.append(arena, .{ .segment = arm, .radius = model.radius });
        }
    }
    const width = board.battlefield.width;
    const height = board.battlefield.height;
    const corners = [_]Point{
        .{ .x = 0, .y = 0 },
        .{ .x = width, .y = 0 },
        .{ .x = width, .y = height },
        .{ .x = 0, .y = height },
    };
    for (corners, 0..) |a, corner| {
        const b = corners[(corner + 1) % corners.len];
        try solids.append(arena, .{ .segment = .{ .a = a, .b = b }, .radius = 0 });
    }
    return solids.items;
}

fn unique(points: []Point) []const Point {
    if (points.len == 0) return points;
    std.mem.sort(Point, points, {}, lessThan);
    var count: usize = 1;
    for (points[1..]) |p| {
        if (std.meta.eql(p, points[count - 1])) continue;
        points[count] = p;
        count += 1;
    }
    return points[0..count];
}

fn lessThan(_: void, a: Point, b: Point) bool {
    if (a.x != b.x) return a.x < b.x;
    return a.y < b.y;
}
