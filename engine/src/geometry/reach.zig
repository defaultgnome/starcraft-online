//! Everywhere a mover can end within a distance: one search, then a cheap question per point, which
//! is what shades a move.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const int_math = @import("int_math.zig");
const obstacle_types = @import("obstacles.zig");
const path_nodes = @import("path_nodes.zig");
const path_search = @import("path_search.zig");
const paths = @import("paths.zig");
const shapes = @import("shapes.zig");
const traverse = @import("traverse.zig");
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;
const Segment = shapes.Segment;
const PathError = path_nodes.Error;

pub const Reach = struct {
    graph: path_search.Graph,
    /// Scratch for `reachDistance`, so asking allocates nothing; one question at a time.
    candidates: []Candidate,
};

/// `obstacles` and its board must outlive the result.
pub fn reachFrom(
    arena: Allocator,
    obstacles: *const Obstacles,
    start: Point,
    budget: u32,
) PathError!Reach {
    return search(arena, obstacles, .{ .point = start }, budget);
}

/// A Deploy (R-033): measured from the Leading Model touching the Entry Edge from outside.
/// `obstacles` come from `Obstacles.buildFromEntryEdge`.
pub fn reachFromEntryEdge(
    arena: Allocator,
    obstacles: *const Obstacles,
    budget: u32,
) PathError!Reach {
    const line = outside(obstacles, obstacles.entry_edge.?);
    return search(arena, obstacles, .{ .line = line }, budget);
}

/// The length of the shortest way to end at `end`; null when there is none within the budget.
pub fn reachDistance(reach: *const Reach, end: Point) ?u32 {
    const graph = &reach.graph;
    const origin = graph.source.origin(end);
    const straight = int_math.lengthFloor(origin, end);
    // No way round is shorter than the straight line.
    if (straight > graph.budget) return null;
    if (!traverse.endpointFits(&graph.obstacles, end)) return null;
    if (traverse.legClear(&graph.obstacles, origin, end)) return straight;
    for (candidatesTo(reach, end)) |candidate| {
        const node = graph.nodes[candidate.node];
        if (traverse.legClear(&graph.obstacles, node, end)) return candidate.length;
    }
    return null;
}

/// Whether there is a way to end at `end` within the budget: `reachDistance` without finding the
/// shortest, so the first last leg that is clear answers and nothing is sorted.
pub fn reachable(reach: *const Reach, end: Point) bool {
    const graph = &reach.graph;
    const origin = graph.source.origin(end);
    // No way round is shorter than the straight line.
    if (int_math.lengthFloor(origin, end) > graph.budget) return false;
    if (!traverse.endpointFits(&graph.obstacles, end)) return false;
    if (traverse.legClear(&graph.obstacles, origin, end)) return true;
    for (graph.nodes, graph.distances) |node, distance| {
        if (distance > graph.budget) continue;
        if (distance + int_math.lengthFloor(node, end) > graph.budget) continue;
        if (traverse.legClear(&graph.obstacles, node, end)) return true;
    }
    return false;
}

/// The shortest way to end at `end`, from the search already made; only for a Reach from a point.
pub fn reachPath(
    arena: Allocator,
    reach: *const Reach,
    end: Point,
) Allocator.Error!?paths.Path {
    const graph = &reach.graph;
    assert(graph.source == .point);
    const start = graph.source.point;
    const straight = int_math.lengthFloor(start, end);
    if (straight > graph.budget) return null;
    if (!traverse.endpointFits(&graph.obstacles, end)) return null;
    if (traverse.legClear(&graph.obstacles, start, end)) {
        return .{ .points = try arena.dupe(Point, &.{ start, end }), .length = straight };
    }
    for (candidatesTo(reach, end)) |candidate| {
        if (!traverse.legClear(&graph.obstacles, graph.nodes[candidate.node], end)) continue;
        var points: std.ArrayList(Point) = .empty;
        try points.append(arena, end);
        var index = candidate.node;
        // A way visits no node twice.
        for (0..graph.nodes.len) |_| {
            try points.append(arena, graph.nodes[index]);
            if (index == 0) break;
            index = graph.previous[index];
        }
        assert(index == 0);
        std.mem.reverse(Point, points.items);
        return .{ .points = points.items, .length = candidate.length };
    }
    return null;
}

/// Where on the line a Deploy's way to `end` starts, the shortest one: the point of the line a
/// Deploying Base touches the edge at. Null when there is no way within the budget. Only for a
/// Reach from a line.
pub fn reachStart(reach: *const Reach, end: Point) ?Point {
    const graph = &reach.graph;
    assert(graph.source == .line);
    const origin = graph.source.origin(end);
    if (int_math.lengthFloor(origin, end) > graph.budget) return null;
    if (traverse.legClear(&graph.obstacles, origin, end)) return origin;
    for (candidatesTo(reach, end)) |candidate| {
        if (!traverse.legClear(&graph.obstacles, graph.nodes[candidate.node], end)) continue;
        return rootOf(reach, candidate.node);
    }
    return null;
}

/// The point of the line the way to `node` leaves from.
fn rootOf(reach: *const Reach, from: u32) Point {
    const graph = &reach.graph;
    var index = from;
    // A way visits no node twice.
    for (0..graph.nodes.len) |_| {
        const node = graph.nodes[index];
        const origin = graph.source.origin(node);
        const direct = int_math.lengthFloor(origin, node);
        const leaves = graph.distances[index] == direct and
            traverse.legClear(&graph.obstacles, origin, node);
        if (leaves) return origin;
        index = graph.previous[index];
    }
    unreachable;
}

const Candidate = struct {
    /// The length of the way through the node.
    length: u32,
    node: u32,

    fn shorter(_: void, a: Candidate, b: Candidate) bool {
        if (a.length != b.length) return a.length < b.length;
        return a.node < b.node;
    }
};

/// The nodes a last leg to `end` could start from, the shortest way first.
fn candidatesTo(reach: *const Reach, end: Point) []const Candidate {
    const graph = &reach.graph;
    var count: usize = 0;
    for (graph.nodes, graph.distances, 0..) |node, distance, index| {
        if (distance > graph.budget) continue;
        const length = distance + int_math.lengthFloor(node, end);
        if (length > graph.budget) continue;
        reach.candidates[count] = .{ .length = length, .node = @intCast(index) };
        count += 1;
    }
    std.mem.sort(Candidate, reach.candidates[0..count], {}, Candidate.shorter);
    return reach.candidates[0..count];
}

fn search(
    arena: Allocator,
    obstacles: *const Obstacles,
    source: path_nodes.Source,
    budget: u32,
) PathError!Reach {
    var graph = try path_search.Graph.init(arena, obstacles, source, &.{}, budget);
    try graph.search(arena, null);
    const candidates = try arena.alloc(Candidate, graph.nodes.len);
    return .{ .graph = graph, .candidates = candidates };
}

/// The entry edge, a side of the battlefield, moved outwards by the mover's radius.
fn outside(obstacles: *const Obstacles, edge: Segment) Segment {
    const battlefield = obstacles.board.battlefield;
    // Whichever way the Base faces, none of it is past the line.
    const radius = obstacles.mover.reach();
    var line = edge;
    if (edge.a.y == edge.b.y) {
        const low = edge.a.y == 0;
        if (!low) assert(edge.a.y == battlefield.height);
        line.a.y += if (low) -radius else radius;
        line.b.y = line.a.y;
    } else {
        assert(edge.a.x == edge.b.x);
        const low = edge.a.x == 0;
        if (!low) assert(edge.a.x == battlefield.width);
        line.a.x += if (low) -radius else radius;
        line.b.x = line.a.x;
    }
    return line;
}
