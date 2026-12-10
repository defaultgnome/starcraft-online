//! Dijkstra over the path nodes. Edges are not stored: a leg is checked when it could shorten
//! the way to a node.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const closures = @import("closures.zig");
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const obstacle_types = @import("obstacles.zig");
const path_nodes = @import("path_nodes.zig");
const shapes = @import("shapes.zig");
const traverse = @import("traverse.zig");
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;
const Segment = shapes.Segment;
const Source = path_nodes.Source;
const Error = path_nodes.Error;

/// In 1/100 inch: lengths round down by under 1 a leg, so a path within the budget may reach
/// this much further. A soft limit on legs: a longer chain only loses ends at the budget's rim.
const rounding_slack = 64;

pub const unreached = std.math.maxInt(u32);

pub const Graph = struct {
    /// Only what a move from the source within the budget can meet.
    obstacles: Obstacles,
    source: Source,
    budget: u32,
    /// A point source is node 0.
    nodes: []const Point,
    distances: []u32,
    /// The node before on the way from the source; meaningless on the first.
    previous: []u32,

    /// `targets` become the nodes after a point source. Nothing is searched yet.
    pub fn init(
        arena: Allocator,
        obstacles: *const Obstacles,
        source: Source,
        targets: []const Point,
        budget: u32,
    ) Error!Graph {
        assert(budget <= limits.distance_query_max);
        const range = budget + rounding_slack;
        const near = try nearby(arena, obstacles, source, range);
        var nodes: std.ArrayList(Point) = .empty;
        if (source == .point) try nodes.append(arena, source.point);
        try nodes.appendSlice(arena, targets);
        try path_nodes.append(arena, &nodes, &near, source, range);
        const distances = try arena.alloc(u32, nodes.items.len);
        const previous = try arena.alloc(u32, nodes.items.len);
        @memset(distances, unreached);
        @memset(previous, 0);
        return .{
            .obstacles = near,
            .source = source,
            .budget = budget,
            .nodes = nodes.items,
            .distances = distances,
            .previous = previous,
        };
    }

    /// Shortest distances within the budget, to every node or until `target` has its own.
    pub fn search(graph: *Graph, arena: Allocator, target: ?u32) Allocator.Error!void {
        const settled = try arena.alloc(bool, graph.nodes.len);
        @memset(settled, false);
        graph.start();
        for (0..graph.nodes.len) |_| {
            var best: ?u32 = null;
            for (graph.distances, 0..) |distance, index| {
                if (settled[index] or distance == unreached) continue;
                if (best == null or distance < graph.distances[best.?]) best = @intCast(index);
            }
            const from = best orelse return;
            if (from == target) return;
            settled[from] = true;
            graph.relax(from, settled);
        }
    }

    fn start(graph: *Graph) void {
        switch (graph.source) {
            .point => graph.distances[0] = 0,
            .line => for (graph.nodes, graph.distances) |node, *distance| {
                const origin = graph.source.origin(node);
                const length = int_math.lengthFloor(origin, node);
                if (length > graph.budget) continue;
                if (traverse.legClear(&graph.obstacles, origin, node)) distance.* = length;
            },
        }
    }

    fn relax(graph: *Graph, from: u32, settled: []const bool) void {
        const node = graph.nodes[from];
        for (graph.nodes, 0..) |other, index| {
            if (settled[index]) continue;
            const length = graph.distances[from] + int_math.lengthFloor(node, other);
            if (length >= graph.distances[index] or length > graph.budget) continue;
            if (!traverse.legClear(&graph.obstacles, node, other)) continue;
            graph.distances[index] = length;
            graph.previous[index] = from;
        }
    }
};

/// The obstacles with everything further than a move can go left out, which is what makes the
/// many leg checks of a search affordable.
fn nearby(
    arena: Allocator,
    obstacles: *const Obstacles,
    source: Source,
    range: u32,
) Allocator.Error!Obstacles {
    const extent = source.extent();
    const reach: i32 = @as(i32, @intCast(range)) + obstacles.mover.radius;
    var result = obstacles.*;
    var edges: std.ArrayList(obstacle_types.Edge) = .empty;
    for (obstacles.edges) |edge| {
        if (closures.near(extent, edge.segment, reach)) try edges.append(arena, edge);
    }
    var models: std.ArrayList(shapes.Circle) = .empty;
    for (obstacles.models) |model| {
        const centre: Segment = .{ .a = model.centre, .b = model.centre };
        if (closures.near(extent, centre, reach + model.reach())) try models.append(arena, model);
    }
    var gaps: std.ArrayList(Segment) = .empty;
    for (obstacles.closures) |gap| {
        if (closures.near(extent, gap, reach)) try gaps.append(arena, gap);
    }
    var ends: std.ArrayList(Point) = .empty;
    for (obstacles.closure_edge_ends) |end| {
        const point: Segment = .{ .a = end, .b = end };
        if (closures.near(extent, point, reach)) try ends.append(arena, end);
    }
    result.edges = edges.items;
    result.models = models.items;
    result.closures = gaps.items;
    result.closure_edge_ends = ends.items;
    return result;
}
