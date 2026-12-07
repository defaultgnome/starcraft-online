//! The end the engine gives a Charge's Leading Model: what decides that a Charge fails (R-050), and
//! the default of the player's choice. Only the 0.25 inch grid from the start is tried, so an end
//! narrower than that may be missed (R-051).

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const movement_rules = @import("movement_rules.zig");
const obstacle_types = @import("obstacles.zig");
const paths = @import("paths.zig");
const reach_types = @import("reach.zig");
const shapes = @import("shapes.zig");
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;
const Path = paths.Path;
const PathError = paths.PathError;

/// The spacing of the ends tried, in 1/100 inch.
const grid_step: i32 = 25;

/// A legal Charge end for the Leading Model within `distance` of path (R-037) from `start`,
/// engaged with every target: the grid point closest to `prefer`, the first target's nominated
/// Model, ties by lower y then x. Null: the Charge fails.
pub fn findChargeEnd(
    arena: Allocator,
    obstacles: *const Obstacles,
    start: Point,
    distance: u32,
    targets: []const ids.UnitId,
    prefer: Point,
) PathError!?Path {
    assert(targets.len > 0);
    assert(!obstacles.mover.flying);
    const ends = try endsNear(arena, obstacles, start, distance, targets[0]);
    std.mem.sort(Point, ends, prefer, nearerTo);
    // Engagement can only gain from Grass the path takes away, so judge each end without any
    // first: that rules out most of them before a path is sought.
    var bare_board = obstacles.board.*;
    for (bare_board.battlefield.terrain, 0..) |piece, index| {
        if (piece.kind == .grass) bare_board.present &= ~(@as(u64, 1) << @intCast(index));
    }
    var bare = obstacles.*;
    bare.board = &bare_board;
    const reach = try reach_types.reachFrom(arena, obstacles, start, distance);
    for (ends) |end| {
        if (!movement_rules.chargeEndpointLegal(&bare, &.{end}, targets)) continue;
        if (reach_types.reachDistance(&reach, end) == null) continue;
        const path = try paths.shortestPath(arena, obstacles, start, end, distance) orelse continue;
        if (movement_rules.chargeEndpointLegal(obstacles, path.points, targets)) return path;
    }
    return null;
}

/// The grid points within `distance` of `start` that could be within Engagement Range of a Model
/// of `target`.
fn endsNear(
    arena: Allocator,
    obstacles: *const Obstacles,
    start: Point,
    distance: u32,
    target: ids.UnitId,
) Allocator.Error![]Point {
    const reach: i32 = @intCast(distance);
    const steps = @divTrunc(reach, grid_step);
    var found: std.ArrayList(Point) = .empty;
    var row: i32 = -steps;
    while (row <= steps) : (row += 1) {
        var column: i32 = -steps;
        while (column <= steps) : (column += 1) {
            const end: Point = .{
                .x = start.x + column * grid_step,
                .y = start.y + row * grid_step,
            };
            if (!nearUnit(obstacles, end, target)) continue;
            if (int_math.lengthFloor(start, end) > distance) continue;
            try found.append(arena, end);
        }
    }
    return found.items;
}

fn nearUnit(obstacles: *const Obstacles, end: Point, unit: ids.UnitId) bool {
    const board = obstacles.board;
    const radius = obstacles.mover.radius;
    // A Model's centre keeps its radius from every edge of the battlefield.
    if (end.x < radius or end.x > board.battlefield.width - radius) return false;
    if (end.y < radius or end.y > board.battlefield.height - radius) return false;
    const base: shapes.Circle = .{ .centre = end, .radius = radius };
    for (board.bodies) |body| {
        if (body.unit != unit) continue;
        if (shapes.circlesWithin(base, body.circle, limits.engagement_range)) return true;
    }
    return false;
}

fn nearerTo(prefer: Point, a: Point, b: Point) bool {
    const first = int_math.distanceSquared(prefer, a);
    const second = int_math.distanceSquared(prefer, b);
    if (first != second) return first < second;
    if (a.y != b.y) return a.y < b.y;
    return a.x < b.x;
}
