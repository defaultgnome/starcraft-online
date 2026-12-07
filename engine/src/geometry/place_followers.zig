//! Sets a Unit's other Models around the Leading Model (ADR-0011), the same way in the browser and
//! on the server. A follower keeps its offset where it may; otherwise it takes the legal spot
//! nearest that offset and Wholly Within the Coherency distance, else the one nearest the Leading
//! Model, however far (rules 4.4). A spot is legal when the Model may end there, touches no other
//! and can trace a Coherency Link. A Deploy sets every Model In Coherency or is refused.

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
const screen_types = @import("link_screen.zig");
const shapes = @import("shapes.zig");
const traverse = @import("traverse.zig");
const Body = board_types.Body;
const Circle = shapes.Circle;
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;

/// The spacing of the spots tried (ADR-0011), in 1/100 inch.
const search_step_hundredths: i32 = 25;
/// Hard limit: the Models of a Unit besides the Leading one.
const follower_count_max = limits.unit_model_count_max - 1;
/// Marks a spot that can take no Model for the rest of an attempt.
const spot_dead = std.math.maxInt(u8);

pub const PlaceError = Allocator.Error || error{
    /// Not every Model of a Deploying Unit can be set In Coherency here (rules 8.5.5).
    DeployRefused,
};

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
    /// What cuts most links off, tried first.
    screen: screen_types.LinkScreen,
    rule: movement_rules.EndRule,
    leader: Circle,
    /// Offsets of the spots around a follower's target, nearest first.
    near: []const Point,
    /// Offsets from the Leading Model of every spot on the battlefield, nearest first; built when
    /// first needed.
    wide: []const Point = &.{},
    /// Whether a Model may end at each of `wide`, once asked.
    wide_ends: []?bool = &.{},
    /// For each of `wide`, how many of the attempt's set Models it has been tried against.
    wide_tried: []u8 = &.{},
};

const Attempt = struct {
    /// Bases set so far, the Leading Model's first.
    set: [limits.unit_model_count_max]Circle = undefined,
    set_count: usize = 0,
    /// By follower.
    spots: [follower_count_max]?Point = @splat(null),
};

/// `obstacles` are the Leading Model's, as its path was checked; `rule` is the Action's. `leader`
/// names the Leading Model, `leader_path` the way it went, from where it stands on the board to
/// an end the caller has checked. The board holds the Unit where it started; a Deploying Unit has
/// all its Models on one point.
/// `error.DeployRefused` comes only under the `.deploy` rule.
pub fn placeFollowers(
    arena: Allocator,
    obstacles: *const Obstacles,
    rule: movement_rules.EndRule,
    leader: ids.ModelIndex,
    leader_path: []const Point,
) PlaceError!Placement {
    const mover = obstacles.mover;
    const from = findModel(obstacles.board, mover.unit, leader);
    assert(std.meta.eql(leader_path[0], from.circle.centre));
    const leader_to = leader_path[leader_path.len - 1];
    var followers: [follower_count_max]Follower = undefined;
    const count = gatherFollowers(obstacles, from, leader_to, &followers);
    const after = movement_rules.boardAfterPath(obstacles.board, mover, leader_path);
    const engaged = try engagedAt(arena, &after, from, leader_to);
    const links: Obstacles = try .build(arena, obstacles.board, mover, engaged);
    var search: Search = .{
        .arena = arena,
        .ends = obstacles,
        .links = links,
        .screen = try .build(arena, &links, leader_to),
        .rule = rule,
        .leader = .{ .centre = leader_to, .radius = mover.radius },
        .near = try offsetsNear(arena, limits.coherency_distance),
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
    if (rule == .deploy and best_cost > 0) return error.DeployRefused;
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
        assert(count < follower_count_max);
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

/// The enemy Units the Leading Model engages where it ends, on the board as its move left it.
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
    @memset(search.wide_tried, 0);
    // A Model left over may link through one set after it, so go round while any gets a spot.
    for (0..followers.len) |_| {
        const before = attempt.set_count;
        for (0..followers.len) |turn| {
            const index = indexInOrder(order, turn, followers.len);
            if (attempt.spots[index] != null) continue;
            const spot = nearTarget(search, &attempt, followers[index].target) orelse
                try nearLeader(search, &attempt);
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
    const set = attempt.set[0..attempt.set_count];
    // A kept offset can point far off a large battlefield, past what measuring takes.
    if (!onBattlefield(search, centre)) return false;
    if (!inRange(search, centre) or !isFree(search, set, centre)) return false;
    if (!movement_rules.modelEndpointLegal(search.ends, search.rule, centre)) return false;
    return isLinked(search, set, centre);
}

/// The legal spot nearest `target` among those In Coherency.
fn nearTarget(search: *const Search, attempt: *const Attempt, target: Point) ?Point {
    for (search.near) |offset| {
        const centre: Point = .{ .x = target.x + offset.x, .y = target.y + offset.y };
        if (takes(search, attempt, centre)) return centre;
    }
    return null;
}

/// The legal spot nearest the Leading Model, however far it is from where the follower was; a
/// Deploy looks no farther than the Coherency distance.
fn nearLeader(search: *Search, attempt: *const Attempt) Allocator.Error!?Point {
    if (search.wide.len == 0) try buildWide(search);
    const middle = search.leader.centre;
    for (search.wide, search.wide_ends, search.wide_tried) |offset, *ends, *tried| {
        const centre: Point = .{ .x = middle.x + offset.x, .y = middle.y + offset.y };
        // Nearest first: every later spot is out of range too.
        if (search.rule == .deploy and !inRange(search, centre)) break;
        if (tried.* == spot_dead or tried.* == attempt.set_count) continue;
        // Models are only added, so only those set since the last look can change the answer.
        const added = attempt.set[tried.*..attempt.set_count];
        const legal = ends.* orelse
            movement_rules.modelEndpointLegal(search.ends, search.rule, centre);
        ends.* = legal;
        if (!legal or !isFree(search, added, centre)) {
            tried.* = spot_dead;
            continue;
        }
        if (isLinked(search, added, centre)) return centre;
        tried.* = @intCast(attempt.set_count);
    }
    return null;
}

fn buildWide(search: *Search) Allocator.Error!void {
    const battlefield = search.ends.board.battlefield;
    const middle = search.leader.centre;
    const radius = search.leader.radius;
    const step = search_step_hundredths;
    // A Model's centre keeps its radius from every edge of the battlefield.
    search.wide = try latticeOffsets(search.arena, .{
        .min = .{
            .x = @divFloor(radius - middle.x, step),
            .y = @divFloor(radius - middle.y, step),
        },
        .max = .{
            .x = @divFloor(battlefield.width - radius - middle.x, step),
            .y = @divFloor(battlefield.height - radius - middle.y, step),
        },
    });
    search.wide_ends = try search.arena.alloc(?bool, search.wide.len);
    @memset(search.wide_ends, null);
    search.wide_tried = try search.arena.alloc(u8, search.wide.len);
    @memset(search.wide_tried, 0);
}

fn onBattlefield(search: *const Search, centre: Point) bool {
    const battlefield = search.ends.board.battlefield;
    if (centre.x < 0 or centre.x > battlefield.width) return false;
    return centre.y >= 0 and centre.y <= battlefield.height;
}

fn inRange(search: *const Search, centre: Point) bool {
    const base: Circle = .{ .centre = centre, .radius = search.leader.radius };
    return coherency.modelInCoherencyRange(search.leader, base, limits.coherency_distance);
}

/// On none of `set`, the Unit's own Models, which `endpointFits` does not look at.
fn isFree(search: *const Search, set: []const Circle, centre: Point) bool {
    const base: Circle = .{ .centre = centre, .radius = search.leader.radius };
    for (set) |other| {
        if (shapes.circlesOverlap(base, other)) return false;
    }
    return true;
}

/// A link to any of `set`: each Model set is linked to the Leading Model.
fn isLinked(search: *const Search, set: []const Circle, centre: Point) bool {
    for (set) |other| {
        if (search.screen.blocks(centre, other.centre)) continue;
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

/// The grid's points within `distance` of the origin, nearest first.
fn offsetsNear(arena: Allocator, distance: i32) Allocator.Error![]const Point {
    const steps = @divTrunc(distance, search_step_hundredths);
    const all = try latticeOffsets(arena, .{
        .min = .{ .x = -steps, .y = -steps },
        .max = .{ .x = steps, .y = steps },
    });
    const origin: Point = .{ .x = 0, .y = 0 };
    const limit = @as(i64, distance) * distance;
    var count: usize = 0;
    while (count < all.len and int_math.distanceSquared(origin, all[count]) <= limit) count += 1;
    return all[0..count];
}

/// The offsets of the grid's columns and rows in `steps`, ends included, nearest the origin first.
fn latticeOffsets(arena: Allocator, steps: shapes.Box) Allocator.Error![]const Point {
    const columns: usize = @intCast(steps.max.x - steps.min.x + 1);
    const rows: usize = @intCast(steps.max.y - steps.min.y + 1);
    const found = try arena.alloc(Point, columns * rows);
    for (found, 0..) |*offset, index| {
        const column = steps.min.x + @as(i32, @intCast(index % columns));
        const row = steps.min.y + @as(i32, @intCast(index / columns));
        offset.* = .{ .x = column * search_step_hundredths, .y = row * search_step_hundredths };
    }
    std.sort.pdq(Point, found, {}, nearerOrigin);
    return found;
}

fn nearerOrigin(_: void, a: Point, b: Point) bool {
    const origin: Point = .{ .x = 0, .y = 0 };
    const first = int_math.distanceSquared(origin, a);
    const second = int_math.distanceSquared(origin, b);
    if (first != second) return first < second;
    if (a.y != b.y) return a.y < b.y;
    return a.x < b.x;
}
