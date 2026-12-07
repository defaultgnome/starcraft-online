//! The shortest way to one point, the default path of a move.

const std = @import("std");
const Allocator = std.mem.Allocator;
const int_math = @import("int_math.zig");
const obstacle_types = @import("obstacles.zig");
const path_nodes = @import("path_nodes.zig");
const path_search = @import("path_search.zig");
const shapes = @import("shapes.zig");
const traverse = @import("traverse.zig");
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;

/// `TooComplex`: more than `path_node_count_max` places to turn within the budget.
pub const PathError = path_nodes.Error;

pub const Path = struct {
    /// From the start to the end, both included; `traverse.checkPath` accepts it.
    points: []const Point,
    /// Each leg rounded down.
    length: u32,
};

/// Null when the move cannot end at `end` or no way there is at most `budget` long.
pub fn shortestPath(
    arena: Allocator,
    obstacles: *const Obstacles,
    start: Point,
    end: Point,
    budget: u32,
) PathError!?Path {
    if (!traverse.endpointFits(obstacles, end)) return null;
    const straight = int_math.lengthFloor(start, end);
    // No way round is shorter than the straight line.
    if (straight > budget) return null;
    if (traverse.legClear(obstacles, start, end)) {
        const points = try arena.dupe(Point, &.{ start, end });
        return .{ .points = points, .length = straight };
    }
    var graph = try path_search.Graph.init(arena, obstacles, .{ .point = start }, &.{end}, budget);
    const target = 1;
    try graph.search(arena, target);
    if (graph.distances[target] == path_search.unreached) return null;
    return .{ .points = try trace(arena, &graph, target), .length = graph.distances[target] };
}

fn trace(arena: Allocator, graph: *const path_search.Graph, target: u32) Allocator.Error![]Point {
    var points: std.ArrayList(Point) = .empty;
    var index = target;
    // A way visits no node twice.
    for (0..graph.nodes.len) |_| {
        try points.append(arena, graph.nodes[index]);
        if (index == 0) break;
        index = graph.previous[index];
    }
    std.debug.assert(index == 0);
    std.mem.reverse(Point, points.items);
    return points.items;
}
