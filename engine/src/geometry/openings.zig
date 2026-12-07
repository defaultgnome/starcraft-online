//! Access points, and what is left of platform and ramp edges once they are cut out.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const TerrainId = @import("../ids.zig").TerrainId;
const board_types = @import("board.zig");
const int_math = @import("int_math.zig");
const obstacle_types = @import("obstacles.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Board = board_types.Board;
const Mover = obstacle_types.Mover;
const Portal = obstacle_types.Portal;
const Point = shapes.Point;
const Segment = shapes.Segment;

pub const Cut = struct {
    edges: []const obstacle_types.Edge,
    open: board_types.TerrainMask,
};

/// One per distinct access point of the present platforms and ramps.
pub fn portals(arena: Allocator, board: *const Board, mover: Mover) Allocator.Error![]const Portal {
    var found: std.ArrayList(Portal) = .empty;
    const gap: i64 = obstacle_types.gapWidthMin(mover);
    for (board.battlefield.terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (!terrain_rules.isStandable(piece) or !board.isPresent(id)) continue;
        for (piece.access_points) |access| {
            if (listed(found.items, access)) continue;
            try found.append(arena, .{
                .piece = id,
                .segment = access,
                .inner = id,
                .outer = layerBeyond(board, piece.footprint, access, mover.radius),
                .usable = int_math.distanceSquared(access.a, access.b) >= gap * gap,
            });
        }
    }
    return found.items;
}

/// What a Base of `radius` steps onto through the access point on `footprint`'s edge: the highest
/// platform or ramp there, or null for the ground.
pub fn layerBeyond(
    board: *const Board,
    footprint: []const Point,
    access: Segment,
    radius: i32,
) obstacle_types.Layer {
    return obstacle_types.pieceUnder(board, probe(footprint, access, radius + 1));
}

/// Every platform and ramp edge, minus the usable access points, the entry edge and the seams
/// between the convex parts of one piece (R-023) that lie along it.
pub fn solidEdges(
    arena: Allocator,
    board: *const Board,
    found: []const Portal,
    entry_edge: ?Segment,
) Allocator.Error!Cut {
    var edges: std.ArrayList(obstacle_types.Edge) = .empty;
    var gaps: std.ArrayList(Segment) = .empty;
    var open: board_types.TerrainMask = 0;
    for (board.battlefield.terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (!terrain_rules.isStandable(piece) or !board.isPresent(id)) continue;
        for (piece.footprint, 0..) |a, corner| {
            const side: Segment = .{
                .a = a,
                .b = piece.footprint[(corner + 1) % piece.footprint.len],
            };
            gaps.clearRetainingCapacity();
            for (found) |portal| {
                if (portal.usable) try appendAlong(arena, &gaps, side, portal.segment);
            }
            if (entry_edge) |entry| try appendAlong(arena, &gaps, side, entry);
            if (gaps.items.len > 0) open |= @as(board_types.TerrainMask, 1) << @intCast(id);
            try appendSeams(arena, &gaps, board, id, side);
            try appendRemainder(arena, &edges, id, side, gaps.items);
        }
    }
    return .{ .edges = edges.items, .open = open };
}

/// A leg's centre stays `max(radius, gap / 2)` from both ends of an access point. The solid edges
/// already keep it `radius` away.
pub fn guards(
    arena: Allocator,
    found: []const Portal,
    mover: Mover,
) Allocator.Error![]const Segment {
    var result: std.ArrayList(Segment) = .empty;
    const margin = @divTrunc(obstacle_types.gapWidthMin(mover) + 1, 2);
    if (margin <= mover.radius) return result.items;
    for (found) |portal| {
        if (!portal.usable) continue;
        const s = portal.segment;
        try result.append(arena, .{ .a = s.a, .b = towards(s.a, s.b, margin) });
        try result.append(arena, .{ .a = s.b, .b = towards(s.b, s.a, margin) });
    }
    return result.items;
}

fn listed(found: []const Portal, access: Segment) bool {
    for (found) |portal| {
        const s = portal.segment;
        if (std.meta.eql(s, access)) return true;
        if (std.meta.eql(s.a, access.b) and std.meta.eql(s.b, access.a)) return true;
    }
    return false;
}

/// The point `distance` outside the footprint, facing the middle of `access`.
fn probe(footprint: []const Point, access: Segment, distance: i32) Point {
    const middle: Point = .{
        .x = @divTrunc(access.a.x + access.b.x, 2),
        .y = @divTrunc(access.a.y + access.b.y, 2),
    };
    for (footprint, 0..) |a, corner| {
        const b = footprint[(corner + 1) % footprint.len];
        if (int_math.cross(a, b, access.a) != 0) continue;
        if (int_math.cross(a, b, access.b) != 0) continue;
        // With positive winding the outward normal of a→b is (dy, -dx).
        const length: i64 = int_math.lengthFloor(a, b);
        const out_x = @divTrunc(@as(i64, b.y - a.y) * distance, length);
        const out_y = @divTrunc(@as(i64, a.x - b.x) * distance, length);
        return .{
            .x = middle.x + @as(i32, @intCast(out_x)),
            .y = middle.y + @as(i32, @intCast(out_y)),
        };
    }
    // The load check puts every access point on an edge.
    unreachable;
}

/// Appends the part of `other` that runs along `side`, if any, ordered from `side.a`.
fn appendAlong(
    arena: Allocator,
    gaps: *std.ArrayList(Segment),
    side: Segment,
    other: Segment,
) Allocator.Error!void {
    if (int_math.cross(side.a, side.b, other.a) != 0) return;
    if (int_math.cross(side.a, side.b, other.b) != 0) return;
    var low = other.a;
    var high = other.b;
    if (along(side, low) > along(side, high)) std.mem.swap(Point, &low, &high);
    if (along(side, low) < 0) low = side.a;
    if (along(side, high) > int_math.distanceSquared(side.a, side.b)) high = side.b;
    if (along(side, low) >= along(side, high)) return;
    try gaps.append(arena, .{ .a = low, .b = high });
}

fn appendSeams(
    arena: Allocator,
    gaps: *std.ArrayList(Segment),
    board: *const Board,
    id: TerrainId,
    side: Segment,
) Allocator.Error!void {
    const terrain = board.battlefield.terrain;
    for (terrain, 0..) |part, index| {
        const other: TerrainId = @intCast(index);
        if (other == id or !board.isPresent(other)) continue;
        if (!terrain_rules.isStandable(part)) continue;
        if (!terrain_rules.sameGroup(terrain, id, other)) continue;
        if (part.on != terrain[id].on or part.size != terrain[id].size) continue;
        for (part.footprint, 0..) |a, corner| {
            const b = part.footprint[(corner + 1) % part.footprint.len];
            try appendAlong(arena, gaps, side, .{ .a = a, .b = b });
        }
    }
}

/// What of `side` no gap covers.
fn appendRemainder(
    arena: Allocator,
    edges: *std.ArrayList(obstacle_types.Edge),
    id: TerrainId,
    side: Segment,
    gaps: []Segment,
) Allocator.Error!void {
    std.mem.sort(Segment, gaps, side, startsFirst);
    var from = side.a;
    for (gaps) |gap| {
        if (along(side, gap.a) > along(side, from)) {
            try edges.append(arena, .{ .piece = id, .segment = .{ .a = from, .b = gap.a } });
        }
        if (along(side, gap.b) > along(side, from)) from = gap.b;
    }
    if (along(side, from) >= int_math.distanceSquared(side.a, side.b)) return;
    try edges.append(arena, .{ .piece = id, .segment = .{ .a = from, .b = side.b } });
}

fn startsFirst(side: Segment, a: Segment, b: Segment) bool {
    return along(side, a.a) < along(side, b.a);
}

/// Position of `p` along `side`: 0 at its start, its length squared at its end.
fn along(side: Segment, p: Point) i64 {
    return int_math.dot(side.a, side.b, p);
}

fn towards(from: Point, to: Point, distance: i32) Point {
    const length: i64 = int_math.lengthFloor(from, to);
    assert(length >= distance);
    const step_x = @divTrunc(@as(i64, to.x - from.x) * distance, length);
    const step_y = @divTrunc(@as(i64, to.y - from.y) * distance, length);
    return .{
        .x = from.x + @as(i32, @intCast(step_x)),
        .y = from.y + @as(i32, @intCast(step_y)),
    };
}
