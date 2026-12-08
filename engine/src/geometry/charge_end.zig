//! The end the engine gives a Charge's Leading Model: what decides that a Charge fails (R-050), and
//! the default of the player's choice. Contact spots come first (rules 8.7.7), then the 0.25 inch
//! grid from the start, so an end narrower than that may be missed (R-051).

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const contact_spots = @import("contact_spots.zig");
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

/// The spacing of the grid's ends, in 1/100 inch.
const grid_step_hundredths = limits.grid_step_hundredths;
/// Soft limit: ends that count only if the path to them takes Grass away, each needing its path
/// traced; beyond it they are passed over.
const grass_path_count_max = 64;

/// An end to try. Lower `rank` comes first, then lower `distance_squared`.
const Candidate = struct {
    end: Point,
    rank: u8,
    /// From the start for a contact end, from the nominated Model for a grid end.
    distance_squared: i64,

    fn before(_: void, a: Candidate, b: Candidate) bool {
        if (a.rank != b.rank) return a.rank < b.rank;
        if (a.distance_squared != b.distance_squared) {
            return a.distance_squared < b.distance_squared;
        }
        if (a.end.y != b.end.y) return a.end.y < b.end.y;
        return a.end.x < b.end.x;
    }
};

const rank_contact_nominated = 0;
const rank_contact = 1;
const rank_grid = 2;

/// A legal Charge end for the Leading Model within `distance` of path (R-037) from `start`,
/// engaged with every target. In Base-to-Base contact if it can be, the nominated Model (centred
/// at `prefer`) before others, the nearest to `start` first; else the grid point closest to
/// `prefer`. Ties by lower y then x. Null: the Charge fails.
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
    assert(distance <= limits.distance_query_max);
    var candidates: std.ArrayList(Candidate) = .empty;
    try appendContacts(arena, &candidates, obstacles, start, targets, prefer);
    try appendGrid(arena, &candidates, obstacles, start, distance, targets[0], prefer);
    std.mem.sort(Candidate, candidates.items, {}, Candidate.before);
    // Engagement can only gain from Grass the path takes away, so judge each end without any
    // first: that rules out most of them before a path is sought.
    var bare_board = obstacles.board.*;
    for (bare_board.battlefield.terrain, 0..) |piece, index| {
        if (piece.kind == .grass) bare_board.present &= ~(@as(u64, 1) << @intCast(index));
    }
    var bare = obstacles.*;
    bare.board = &bare_board;
    const reach = try reach_types.reachFrom(arena, obstacles, start, distance);
    var grass_path_count: u32 = 0;
    for (candidates.items) |candidate| {
        const end = candidate.end;
        if (int_math.lengthFloor(start, end) > distance) continue;
        if (!movement_rules.chargeEndpointLegal(&bare, &.{end}, targets)) continue;
        // Legal with only the Grass under the end gone: any path will do.
        const sure = movement_rules.chargeEndpointLegal(obstacles, &.{end}, targets);
        if (!sure and grass_path_count == grass_path_count_max) continue;
        const path = try reach_types.reachPath(arena, &reach, end) orelse continue;
        if (sure) return path;
        grass_path_count += 1;
        if (movement_rules.chargeEndpointLegal(obstacles, path.points, targets)) return path;
    }
    return null;
}

/// The ends touching a Model of a target.
fn appendContacts(
    arena: Allocator,
    candidates: *std.ArrayList(Candidate),
    obstacles: *const Obstacles,
    start: Point,
    targets: []const ids.UnitId,
    prefer: Point,
) Allocator.Error!void {
    const radius = obstacles.mover.radius;
    for (obstacles.board.bodies) |body| {
        if (std.mem.findScalar(ids.UnitId, targets, body.unit) == null) continue;
        const nominated = std.meta.eql(body.circle.centre, prefer);
        for (0..contact_spots.direction_count) |index| {
            const end = contact_spots.touching(body.circle, radius, @intCast(index));
            if (!onBattlefield(obstacles, end)) continue;
            try candidates.append(arena, .{
                .end = end,
                .rank = if (nominated) rank_contact_nominated else rank_contact,
                .distance_squared = int_math.distanceSquared(start, end),
            });
        }
    }
}

/// The grid points that could be within Engagement Range of a Model of `target`.
fn appendGrid(
    arena: Allocator,
    candidates: *std.ArrayList(Candidate),
    obstacles: *const Obstacles,
    start: Point,
    distance: u32,
    target: ids.UnitId,
    prefer: Point,
) Allocator.Error!void {
    const reach: i32 = @intCast(distance);
    const steps = @divTrunc(reach, grid_step_hundredths);
    var row: i32 = -steps;
    while (row <= steps) : (row += 1) {
        var column: i32 = -steps;
        while (column <= steps) : (column += 1) {
            const end: Point = .{
                .x = start.x + column * grid_step_hundredths,
                .y = start.y + row * grid_step_hundredths,
            };
            if (!onBattlefield(obstacles, end) or !nearUnit(obstacles, end, target)) continue;
            try candidates.append(arena, .{
                .end = end,
                .rank = rank_grid,
                .distance_squared = int_math.distanceSquared(prefer, end),
            });
        }
    }
}

/// A Model's centre keeps its radius from every edge of the battlefield.
fn onBattlefield(obstacles: *const Obstacles, end: Point) bool {
    const battlefield = obstacles.board.battlefield;
    const radius = obstacles.mover.radius;
    if (end.x < radius or end.x > battlefield.width - radius) return false;
    return end.y >= radius and end.y <= battlefield.height - radius;
}

fn nearUnit(obstacles: *const Obstacles, end: Point, unit: ids.UnitId) bool {
    const base: shapes.Circle = .{ .centre = end, .radius = obstacles.mover.radius };
    for (obstacles.board.bodies) |body| {
        if (body.unit != unit) continue;
        if (shapes.circlesWithin(base, body.circle, limits.engagement_range)) return true;
    }
    return false;
}
