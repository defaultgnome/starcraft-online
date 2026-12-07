//! Sets a Unit's other Models around the Leading Model (ADR-0011), the same way in the browser and
//! on the server. A follower keeps its offset where it may; otherwise it takes the legal spot
//! nearest that offset and Wholly Within the Coherency distance, else the one nearest the Leading
//! Model. A spot is legal when the Model may end there, touches no other and can trace a
//! Coherency Link.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const board_types = @import("board.zig");
const coherency = @import("coherency.zig");
const engagement = @import("engagement.zig");
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const movement_rules = @import("movement_rules.zig");
const obstacle_types = @import("obstacles.zig");
const shapes = @import("shapes.zig");
const traverse = @import("traverse.zig");
const Body = board_types.Body;
const Circle = shapes.Circle;
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;

/// Soft limit: how far from the Leading Model a follower is set. A Model with no spot this close
/// has no legal position.
pub const search_distance_max: i32 = 1200;
/// The spacing of the spots tried (ADR-0011).
const search_step: i32 = 25;
const follower_count_max = limits.unit_model_count_max - 1;

pub const Spot = struct {
    model: ids.ModelIndex,
    /// Null: no legal position, so the Model is removed as a casualty (R-001).
    at: ?Point,
    /// Wholly Within the Coherency distance of the Leading Model.
    in_coherency: bool,
};

pub const Placement = struct {
    /// The followers, by model index.
    spots: []const Spot,

    /// Every Model of the Unit is set and In Coherency.
    pub fn inCoherency(placement: Placement) bool {
        for (placement.spots) |spot| {
            if (!spot.in_coherency) return false;
        }
        return true;
    }
};

const Follower = struct {
    model: ids.ModelIndex,
    /// Where it stood, moved as the Leading Model was.
    target: Point,
    /// Squared, from where the Leading Model stood.
    distance_squared: i64,
};

const Order = struct {
    keep_offsets: bool,
    farthest_first: bool,
};

/// Tried in turn until one sets every follower In Coherency.
const orders = [_]Order{
    .{ .keep_offsets = true, .farthest_first = false },
    .{ .keep_offsets = true, .farthest_first = true },
    .{ .keep_offsets = false, .farthest_first = false },
};

/// What every attempt shares.
const Search = struct {
    arena: Allocator,
    /// For where a Model may end.
    ends: *const Obstacles,
    /// For links: through the enemies the Leading Model engages.
    links: Obstacles,
    rule: movement_rules.EndRule,
    leader: Circle,
    /// Offsets of the spots around a follower's target, nearest first.
    near: []const Point,
    /// Offsets of the spots around the Leading Model, nearest first; built when first needed.
    wide: []const Point = &.{},
    /// Whether a Model may end at each of `wide`, once asked.
    wide_ends: []?bool = &.{},
};

const Attempt = struct {
    /// Bases set so far, the Leading Model's first.
    set: [limits.unit_model_count_max]Circle = undefined,
    set_count: usize = 0,
    /// By follower.
    spots: [follower_count_max]?Point = @splat(null),
};

/// `obstacles` are the Leading Model's, as its path was checked; `rule` is the Action's. `leader`
/// names the Leading Model, `leader_to` where it ends, which the caller has checked. The board
/// holds the Unit where it started; a Deploying Unit has all its Models on one point.
pub fn placeFollowers(
    arena: Allocator,
    obstacles: *const Obstacles,
    rule: movement_rules.EndRule,
    leader: ids.ModelIndex,
    leader_to: Point,
) Allocator.Error!Placement {
    const mover = obstacles.mover;
    const from = findModel(obstacles.board, mover.unit, leader);
    var followers: [follower_count_max]Follower = undefined;
    const count = gatherFollowers(obstacles, from, leader_to, &followers);
    const engaged = try engagedAt(arena, obstacles.board, from, leader_to);
    var search: Search = .{
        .arena = arena,
        .ends = obstacles,
        .links = try .build(arena, obstacles.board, mover, engaged),
        .rule = rule,
        .leader = .{ .centre = leader_to, .radius = mover.radius },
        .near = try latticeOffsets(arena, limits.coherency_distance),
    };
    var best: Attempt = .{};
    var best_cost: u32 = std.math.maxInt(u32);
    for (orders) |order| {
        const attempt = try runAttempt(&search, followers[0..count], order);
        const cost = attemptCost(&search, attempt.spots[0..count]);
        if (cost < best_cost) {
            best = attempt;
            best_cost = cost;
        }
        if (best_cost == 0) break;
    }
    return placementOf(arena, &search, followers[0..count], best.spots[0..count]);
}

fn findModel(board: *const board_types.Board, unit: ids.UnitId, model: ids.ModelIndex) Body {
    for (board.bodies) |body| {
        if (body.unit == unit and body.model == model) return body;
    }
    // The caller names a Model on its board.
    unreachable;
}

/// The Unit's other Models, nearest the Leading Model first.
fn gatherFollowers(
    obstacles: *const Obstacles,
    leader: Body,
    leader_to: Point,
    out: *[follower_count_max]Follower,
) usize {
    var count: usize = 0;
    for (obstacles.board.bodies) |body| {
        if (body.unit != leader.unit or body.model == leader.model) continue;
        // A Unit's Models share one card, and so one Base.
        assert(body.circle.radius == obstacles.mover.radius);
        const centre = body.circle.centre;
        out[count] = .{
            .model = body.model,
            .target = .{
                .x = leader_to.x + (centre.x - leader.circle.centre.x),
                .y = leader_to.y + (centre.y - leader.circle.centre.y),
            },
            .distance_squared = int_math.distanceSquared(centre, leader.circle.centre),
        };
        count += 1;
    }
    std.mem.sort(Follower, out[0..count], {}, nearerFirst);
    return count;
}

fn nearerFirst(_: void, a: Follower, b: Follower) bool {
    if (a.distance_squared != b.distance_squared) return a.distance_squared < b.distance_squared;
    return a.model < b.model;
}

/// The enemy Units the Leading Model engages where it ends.
fn engagedAt(
    arena: Allocator,
    board: *const board_types.Board,
    leader: Body,
    leader_to: Point,
) Allocator.Error![]const ids.UnitId {
    var moved = leader;
    moved.circle.centre = leader_to;
    var found: std.ArrayList(ids.UnitId) = .empty;
    for (board.bodies) |other| {
        if (other.unit == leader.unit) continue;
        if (std.mem.findScalar(ids.UnitId, found.items, other.unit) != null) continue;
        if (engagement.modelsEngaged(board, moved, other)) try found.append(arena, other.unit);
    }
    return found.items;
}

/// `followers` are nearest first; `spots` of the result follow them.
fn runAttempt(search: *Search, followers: []const Follower, order: Order) Allocator.Error!Attempt {
    var attempt: Attempt = .{};
    attempt.set[0] = search.leader;
    attempt.set_count = 1;
    if (order.keep_offsets) keepOffsets(search, &attempt, followers, order);
    // A Model left over may link through one set after it, so go round while any gets a spot.
    // The spots around the Leading Model are the same for all: after one finds none, so do the
    // rest until another Model is set.
    var exhausted_at: usize = 0;
    for (0..followers.len) |_| {
        const before = attempt.set_count;
        for (0..followers.len) |turn| {
            const index = indexInOrder(order, turn, followers.len);
            if (attempt.spots[index] != null) continue;
            var spot = nearTarget(search, &attempt, followers[index].target);
            if (spot == null and exhausted_at != attempt.set_count) {
                spot = try nearLeader(search, &attempt);
                if (spot == null) exhausted_at = attempt.set_count;
            }
            if (spot) |centre| setAt(search, &attempt, index, centre);
        }
        if (attempt.set_count == before) break;
    }
    return attempt;
}

fn keepOffsets(
    search: *const Search,
    attempt: *Attempt,
    followers: []const Follower,
    order: Order,
) void {
    for (0..followers.len) |_| {
        const before = attempt.set_count;
        for (0..followers.len) |turn| {
            const index = indexInOrder(order, turn, followers.len);
            if (attempt.spots[index] != null) continue;
            const target = followers[index].target;
            if (takes(search, attempt, target)) setAt(search, attempt, index, target);
        }
        if (attempt.set_count == before) break;
    }
}

fn indexInOrder(order: Order, turn: usize, count: usize) usize {
    return if (order.farthest_first) count - 1 - turn else turn;
}

fn setAt(search: *const Search, attempt: *Attempt, index: usize, centre: Point) void {
    attempt.spots[index] = centre;
    attempt.set[attempt.set_count] = .{ .centre = centre, .radius = search.leader.radius };
    attempt.set_count += 1;
}

/// A follower can be set at `centre` and stay In Coherency.
fn takes(search: *const Search, attempt: *const Attempt, centre: Point) bool {
    if (!inRange(search, centre) or !isFree(search, attempt, centre)) return false;
    if (!movement_rules.modelEndpointLegal(search.ends, search.rule, centre)) return false;
    return isLinked(search, attempt, centre);
}

/// The legal spot nearest `target` among those In Coherency.
fn nearTarget(search: *const Search, attempt: *const Attempt, target: Point) ?Point {
    for (search.near) |offset| {
        const centre: Point = .{ .x = target.x + offset.x, .y = target.y + offset.y };
        if (takes(search, attempt, centre)) return centre;
    }
    return null;
}

/// The legal spot nearest the Leading Model, however far it is from where the follower was.
fn nearLeader(search: *Search, attempt: *const Attempt) Allocator.Error!?Point {
    if (search.wide.len == 0) {
        search.wide = try latticeOffsets(search.arena, search_distance_max);
        search.wide_ends = try search.arena.alloc(?bool, search.wide.len);
        @memset(search.wide_ends, null);
    }
    const middle = search.leader.centre;
    for (search.wide, search.wide_ends) |offset, *ends| {
        const centre: Point = .{ .x = middle.x + offset.x, .y = middle.y + offset.y };
        if (!isFree(search, attempt, centre)) continue;
        const legal = ends.* orelse
            movement_rules.modelEndpointLegal(search.ends, search.rule, centre);
        ends.* = legal;
        if (legal and isLinked(search, attempt, centre)) return centre;
    }
    return null;
}

fn inRange(search: *const Search, centre: Point) bool {
    const base: Circle = .{ .centre = centre, .radius = search.leader.radius };
    return coherency.modelInCoherencyRange(search.leader, base, limits.coherency_distance);
}

/// On none of the Unit's Models already set, which `endpointFits` does not look at.
fn isFree(search: *const Search, attempt: *const Attempt, centre: Point) bool {
    const base: Circle = .{ .centre = centre, .radius = search.leader.radius };
    for (attempt.set[0..attempt.set_count]) |other| {
        if (shapes.circlesOverlap(base, other)) return false;
    }
    return true;
}

/// A link to any Model already set: each of those is linked to the Leading Model.
fn isLinked(search: *const Search, attempt: *const Attempt, centre: Point) bool {
    for (attempt.set[0..attempt.set_count]) |other| {
        if (traverse.linkClear(&search.links, centre, other.centre)) return true;
    }
    return false;
}

/// Lower is better: a casualty counts for more than any number of Models beyond range.
fn attemptCost(search: *const Search, spots: []const ?Point) u32 {
    var cost: u32 = 0;
    for (spots) |spot| {
        const centre = spot orelse {
            cost += limits.unit_model_count_max;
            continue;
        };
        if (!inRange(search, centre)) cost += 1;
    }
    return cost;
}

fn placementOf(
    arena: Allocator,
    search: *const Search,
    followers: []const Follower,
    spots: []const ?Point,
) Allocator.Error!Placement {
    const out = try arena.alloc(Spot, followers.len);
    for (out, followers, spots) |*result, follower, spot| {
        result.* = .{
            .model = follower.model,
            .at = spot,
            .in_coherency = if (spot) |centre| inRange(search, centre) else false,
        };
    }
    std.mem.sort(Spot, out, {}, byModel);
    return .{ .spots = out };
}

fn byModel(_: void, a: Spot, b: Spot) bool {
    return a.model < b.model;
}

/// The points of a `search_step` grid within `distance` of the origin, nearest first.
fn latticeOffsets(arena: Allocator, distance: i32) Allocator.Error![]const Point {
    assert(distance <= search_distance_max);
    const steps = @divTrunc(distance, search_step);
    var found: std.ArrayList(Point) = .empty;
    const side: usize = @intCast(2 * steps + 1);
    try found.ensureTotalCapacity(arena, side * side);
    const limit = @as(i64, distance) * distance;
    const origin: Point = .{ .x = 0, .y = 0 };
    var row = -steps;
    while (row <= steps) : (row += 1) {
        var column = -steps;
        while (column <= steps) : (column += 1) {
            const offset: Point = .{ .x = column * search_step, .y = row * search_step };
            if (int_math.distanceSquared(origin, offset) > limit) continue;
            found.appendAssumeCapacity(offset);
        }
    }
    std.mem.sort(Point, found.items, {}, nearerOrigin);
    return found.items;
}

fn nearerOrigin(_: void, a: Point, b: Point) bool {
    const origin: Point = .{ .x = 0, .y = 0 };
    const first = int_math.distanceSquared(origin, a);
    const second = int_math.distanceSquared(origin, b);
    if (first != second) return first < second;
    if (a.y != b.y) return a.y < b.y;
    return a.x < b.x;
}
