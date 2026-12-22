//! Sets a Unit's other Models around the Leading Model (ADR-0011), the same way in the browser and
//! on the server. A follower keeps its offset where it may; otherwise it takes the legal spot
//! nearest that offset and Wholly Within the Coherency distance, else the one nearest the Leading
//! Model, however far (rules 4.4). A spot is legal when the Model may end there, touches no other
//! and can trace a Coherency Link. A Deploy sets every Model In Coherency or is refused.
//! A Charge and Close Ranks instead fill their priority spots first (rules 8.7.7, 8.8.1), unless
//! that would leave more Models out of Coherency.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const board_types = @import("board.zig");
const coherency = @import("coherency.zig");
const contact_spots = @import("contact_spots.zig");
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
const search_step_hundredths = limits.grid_step_hundredths;
/// Hard limit: the Models of a Unit besides the Leading one.
const follower_count_max = limits.unit_model_count_max - 1;
/// Marks a spot that can take no Model for the rest of an attempt.
const spot_dead = std.math.maxInt(u8);
pub const PlaceError = Allocator.Error || error{
    /// Not every Model of a Deploying Unit can be set In Coherency here (rules 8.5.5).
    DeployRefused,
};

/// What the followers are set to achieve.
pub const Goal = union(enum) {
    keep_shape,
    /// The declared targets: Base-to-Base with them, else within Engagement Range of them, else
    /// close to the Leading Model (rules 8.7.7).
    charge: []const ids.UnitId,
    /// Base-to-Base with the enemy, else with a fighting Model of the Unit (rules 8.8.1). The
    /// `EndRule` is then `.charge` with the same Units as `engaged`.
    close_ranks: CloseRanks,
    /// A move Directly Towards or Away (rules 4.5): each Model as close to `aim` as it can be
    /// while In Coherency, or as far from it. The `EndRule` is `.move`.
    directly: Directly,
};

pub const Directly = struct {
    aim: Point,
    away: bool,
};

pub const CloseRanks = struct {
    /// The enemy Units the Unit is Engaged with.
    engaged: []const ids.UnitId,
    /// Followers already in Base-to-Base contact, which are not moved.
    pinned: []const ids.ModelIndex,
};

pub const Spot = struct {
    model: ids.ModelIndex,
    /// Null: no legal position, so the Model is removed as a casualty (R-001).
    at: ?Point,
    /// Wholly Within the Coherency distance of the Leading Model.
    in_coherency: bool,
    /// Which way it ends facing: the Leading Model's (R-192).
    facing: shapes.Facing = 0,
};

pub const Placement = struct {
    /// The followers, by model index.
    spots: []const Spot,
    /// False when a Close Ranks would Disengage the Unit from an enemy: the caller refuses it.
    engagement_kept: bool = true,

    /// Every Model of the Unit is set and In Coherency.
    pub fn inCoherency(placement: Placement) bool {
        for (placement.spots) |spot| {
            if (!spot.in_coherency) return false;
        }
        return true;
    }
};

/// A follower a player has put down, which stays there while the others are set around it.
pub const Held = struct {
    model: ids.ModelIndex,
    at: Point,
    facing: shapes.Facing,
};

const Follower = struct {
    model: ids.ModelIndex,
    /// Where it stood, moved as the Leading Model was.
    target: Point,
    /// Squared, from where the Leading Model stood.
    distance_squared: i64,
};

const Order = struct {
    priority: bool = false,
    keep_offsets: bool,
    farthest_first: bool,
};

/// Tried in turn until one sets every follower In Coherency.
const orders = [_]Order{
    .{ .keep_offsets = true, .farthest_first = false },
    .{ .keep_offsets = true, .farthest_first = true },
    .{ .keep_offsets = false, .farthest_first = false },
};

/// A Charge or Close Ranks tries its priorities before `orders`.
const priority_order: Order = .{ .priority = true, .keep_offsets = false, .farthest_first = false };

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
    goal: Goal,
    /// The board once the Leading Model has moved: Engagement is judged on it.
    after: board_types.Board,
    /// Where pinned and held Models stand, by follower order.
    pinned: []const Circle = &.{},
    /// Which Models those are, in the same order.
    pinned_models: []const ids.ModelIndex = &.{},
    /// The Effective Size the pinned Models stand at (R-217), if any is off a ramp.
    pinned_level: ?u8 = null,
    /// Where the Leading Model is on a ramp, the level a Model set beside it must take; each is
    /// tried (null when it is not on a ramp).
    forced_level: ?u8 = null,
    /// Spots in contact with an enemy the goal names, nearest the Leading Model first.
    contacts: []const Point = &.{},
    /// Spots within Engagement Range of an enemy the goal names, nearest the Leading Model first.
    in_reach: []const Point = &.{},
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
    /// The Effective Size of the Models set so far that are off a ramp, once one is (R-217).
    level: ?u8 = null,
    /// By follower: pinned Models no link has reached yet.
    unlinked: [follower_count_max]bool = @splat(false),
    /// Enemy Units a Close Ranks could keep no Model Engaged with.
    disengaged_count: u32 = 0,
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
    goal: Goal,
    leader: ids.ModelIndex,
    leader_path: []const Point,
) PlaceError!Placement {
    return placeFollowersHolding(arena, obstacles, rule, goal, leader, leader_path, &.{});
}

/// `placeFollowers`, leaving each follower in `held` where it says. The caller has checked that
/// each is a legal end clear of the others, and names none under Close Ranks, which pins its own.
pub fn placeFollowersHolding(
    arena: Allocator,
    obstacles: *const Obstacles,
    rule: movement_rules.EndRule,
    goal: Goal,
    leader: ids.ModelIndex,
    leader_path: []const Point,
    held: []const Held,
) PlaceError!Placement {
    assertGoal(rule, goal, leader);
    assert(held.len == 0 or goal != .close_ranks);
    const from = findModel(obstacles.board, obstacles.mover.unit, leader);
    assert(std.meta.eql(leader_path[0], from.circle.centre));
    const leader_to = leader_path[leader_path.len - 1];
    var followers: [follower_count_max]Follower = undefined;
    const count = gatherFollowers(obstacles, from, leader_to, &followers);
    var search = try buildSearch(arena, obstacles, rule, goal, from, leader_path);
    try pinModels(&search, followers[0..count], held);
    try prepareGoal(&search, followers[0..count]);
    var best: Attempt = .{};
    var best_cost: u32 = std.math.maxInt(u32);
    // R-217: a Leading Model on a ramp leaves the Unit's level open, so each is tried.
    const open = movement_rules.levelOf(obstacles.board, obstacles.mover, search.leader) == null and
        search.pinned_level == null and obstacles.mover.ends_level and !obstacles.mover.flying;
    const levels: []const u8 = if (open)
        try movement_rules.levelsOnBoard(arena, obstacles.board)
    else
        &.{0};
    for (levels) |level| {
        search.forced_level = if (open) level else null;
        const found = try bestAttempt(&search, followers[0..count], goal);
        if (found.cost < best_cost) {
            best = found.attempt;
            best_cost = found.cost;
        }
        if (best_cost == 0) break;
    }
    if (rule == .deploy and best_cost > 0) return error.DeployRefused;
    return placementOf(arena, &search, followers[0..count], &best);
}

const Best = struct { attempt: Attempt, cost: u32 };

/// The cheapest attempt over the orders, under the search's forced level.
fn bestAttempt(search: *Search, followers: []const Follower, goal: Goal) Allocator.Error!Best {
    var best: Best = .{ .attempt = .{}, .cost = std.math.maxInt(u32) };
    if (goal != .keep_shape) {
        best.attempt = try runAttempt(search, followers, priority_order);
        best.cost = attemptCost(search, &best.attempt, followers.len);
    }
    for (orders) |order| {
        if (best.cost == 0) break;
        const attempt = try runAttempt(search, followers, order);
        const cost = attemptCost(search, &attempt, followers.len);
        if (cost < best.cost) best = .{ .attempt = attempt, .cost = cost };
    }
    return best;
}

fn assertGoal(rule: movement_rules.EndRule, goal: Goal, leader: ids.ModelIndex) void {
    switch (goal) {
        .keep_shape => {},
        .charge => |targets| {
            assert(rule == .charge);
            assert(targets.len > 0);
        },
        .close_ranks => |close| {
            assert(rule == .charge);
            assert(close.engaged.len > 0);
            // The Leading Model moves: it is never pinned.
            assert(std.mem.findScalar(ids.ModelIndex, close.pinned, leader) == null);
        },
        .directly => assert(rule == .move),
    }
}

fn buildSearch(
    arena: Allocator,
    obstacles: *const Obstacles,
    rule: movement_rules.EndRule,
    goal: Goal,
    from: Body,
    leader_path: []const Point,
) Allocator.Error!Search {
    const mover = obstacles.mover;
    const leader_to = leader_path[leader_path.len - 1];
    const after = movement_rules.boardAfterPath(obstacles.board, mover, leader_path);
    // Close Ranks links through every enemy the Unit is Engaged with, not only the leader's.
    const through = switch (goal) {
        .close_ranks => |close| close.engaged,
        .keep_shape, .charge, .directly => try engagedAt(arena, &after, from, leader_to),
    };
    const links: Obstacles = try .build(arena, obstacles.board, mover.linking(), through);
    return .{
        .arena = arena,
        .ends = obstacles,
        .links = links,
        .screen = try .build(arena, &links, leader_to),
        .rule = rule,
        .leader = mover.at(leader_to),
        .goal = goal,
        .after = after,
        .near = try offsetsNear(arena, mover.coherency_distance),
    };
}

/// Finds what no attempt changes: the priority spots.
fn prepareGoal(search: *Search, followers: []const Follower) Allocator.Error!void {
    switch (search.goal) {
        .keep_shape => {},
        .charge => |targets| {
            search.contacts = try contactSpots(search, targets);
            // The cells of the world grid, which the preview shades and Confirm judges (R-218).
            search.in_reach = try cellSpots(search, targets);
        },
        .close_ranks => |close| {
            assert(search.pinned.len == close.pinned.len);
            assert(followers.len >= close.pinned.len);
            search.contacts = try contactSpots(search, close.engaged);
            search.in_reach = try gridSpots(search, close.engaged);
        },
        .directly => |directly| search.in_reach = try directSpots(search, directly),
    }
}

/// The Models no attempt moves: a Close Ranks' pinned ones, where they stand, or those held.
/// They come first: contact spots must keep clear of them.
fn pinModels(
    search: *Search,
    followers: []const Follower,
    held: []const Held,
) Allocator.Error!void {
    var bases: std.ArrayList(Circle) = .empty;
    var models: std.ArrayList(ids.ModelIndex) = .empty;
    for (followers) |follower| {
        const base = pinnedBase(search, follower.model, held) orelse continue;
        try bases.append(search.arena, base);
        try models.append(search.arena, follower.model);
    }
    search.pinned = bases.items;
    search.pinned_models = models.items;
    for (bases.items) |base| {
        search.pinned_level = movement_rules.levelOf(search.ends.board, search.ends.mover, base);
        if (search.pinned_level != null) break;
    }
}

fn pinnedBase(search: *const Search, model: ids.ModelIndex, held: []const Held) ?Circle {
    switch (search.goal) {
        .close_ranks => |close| {
            if (std.mem.findScalar(ids.ModelIndex, close.pinned, model) == null) return null;
            return findModel(search.ends.board, search.ends.mover.unit, model).circle;
        },
        .keep_shape, .charge, .directly => {},
    }
    for (held) |one| {
        if (one.model == model) return search.ends.faced(one.facing).mover.at(one.at);
    }
    return null;
}

fn isPinned(search: *const Search, model: ids.ModelIndex) bool {
    return std.mem.findScalar(ids.ModelIndex, search.pinned_models, model) != null;
}

/// The Base of the Model set at `centre`: a pinned one faces its own way.
fn baseSet(search: *const Search, centre: Point) Circle {
    for (search.pinned) |base| {
        if (std.meta.eql(base.centre, centre)) return base;
    }
    return shape(search, centre);
}

/// Where a Model may be set In Coherency range, touching a Model of `units` and Engaged with it.
fn contactSpots(search: *const Search, units: []const ids.UnitId) Allocator.Error![]const Point {
    var found: std.ArrayList(Point) = .empty;
    for (search.ends.board.bodies) |body| {
        if (std.mem.findScalar(ids.UnitId, units, body.unit) == null) continue;
        for (0..contact_spots.direction_count) |index| {
            const centre = contact_spots.touchingBase(
                body.circle,
                search.leader,
                @intCast(index),
            );
            const base = shape(search, centre);
            if (!onBattlefield(search, centre) or !inRange(search, centre)) continue;
            if (!shapes.inBaseContact(base, body.circle)) continue;
            if (!engages(search, centre, body) or !mayEnd(search, centre)) continue;
            try found.append(search.arena, centre);
        }
    }
    std.mem.sort(Point, found.items, search.leader.centre, nearerTo);
    return found.items;
}

/// The cells of the world grid (multiples of the search step) In Coherency range where a Model
/// may end and Engaged with a Model of `units`, nearest the Leading Model first: the cells the
/// preview shades and Confirm judges (R-218), which the grid round the Leading Model may miss.
fn cellSpots(search: *const Search, units: []const ids.UnitId) Allocator.Error![]Point {
    var found: std.ArrayList(Point) = .empty;
    const middle = search.leader.centre;
    const span = search.ends.mover.coherency_distance + search.leader.reach() +
        search.ends.mover.reach();
    var y = firstCell(middle.y - span);
    while (y <= middle.y + span) : (y += search_step_hundredths) {
        var x = firstCell(middle.x - span);
        while (x <= middle.x + span) : (x += search_step_hundredths) {
            const centre: Point = .{ .x = x, .y = y };
            if (!onBattlefield(search, centre) or !inRange(search, centre)) continue;
            if (!engagesAny(search, centre, units) or !mayEnd(search, centre)) continue;
            try found.append(search.arena, centre);
        }
    }
    std.mem.sort(Point, found.items, middle, nearerTo);
    // Base contact within the tolerance of R-218 first: `firstContact` finds only exact contact,
    // and Confirm judges these cells.
    var touching: std.ArrayList(Point) = .empty;
    var rest: std.ArrayList(Point) = .empty;
    const mover = search.ends.mover;
    for (found.items) |centre| {
        const tier = movement_rules.chargeTier(&search.after, mover, centre, units);
        try (if (tier == 3) touching else rest).append(search.arena, centre);
    }
    try touching.appendSlice(search.arena, rest.items);
    return touching.items;
}

/// The first multiple of the search step at or after `low`, and not before the edge.
fn firstCell(low: i32) i32 {
    const step = search_step_hundredths;
    return @divFloor(@max(0, low) + step - 1, step) * step;
}

/// The grid's spots In Coherency range where a Model may end, in grid order; with `engaged`,
/// only those Engaged with a Model of those Units.
fn gridSpots(search: *const Search, engaged: ?[]const ids.UnitId) Allocator.Error![]Point {
    var found: std.ArrayList(Point) = .empty;
    const middle = search.leader.centre;
    for (search.near) |offset| {
        const centre: Point = .{ .x = middle.x + offset.x, .y = middle.y + offset.y };
        if (!onBattlefield(search, centre) or !inRange(search, centre)) continue;
        if (engaged) |units| {
            if (!engagesAny(search, centre, units)) continue;
        }
        if (!mayEnd(search, centre)) continue;
        try found.append(search.arena, centre);
    }
    return found.items;
}

/// The grid's spots In Coherency range where a Model may end, nearest the aim first (or, moving
/// away, farthest).
fn directSpots(search: *const Search, directly: Directly) Allocator.Error![]const Point {
    const found = try gridSpots(search, null);
    std.mem.sort(Point, found, directly, aimFirst);
    return found;
}

/// Ties in distance go by `nearerTo`'s order, not reversed, when moving away.
fn aimFirst(directly: Directly, a: Point, b: Point) bool {
    if (directly.away) {
        const first = int_math.distanceSquared(directly.aim, a);
        const second = int_math.distanceSquared(directly.aim, b);
        if (first != second) return first > second;
    }
    return nearerTo(directly.aim, a, b);
}

fn engagesAny(search: *const Search, centre: Point, units: []const ids.UnitId) bool {
    for (search.after.bodies) |body| {
        if (std.mem.findScalar(ids.UnitId, units, body.unit) == null) continue;
        if (engages(search, centre, body)) return true;
    }
    return false;
}

/// A Model of the mover's Unit at `centre` would be Engaged with `enemy`.
fn engages(search: *const Search, centre: Point, enemy: Body) bool {
    const mover = search.ends.mover;
    const there: Body = .{
        .unit = mover.unit,
        .owner = mover.owner,
        // Engagement does not ask which Model.
        .model = 0,
        .circle = mover.at(centre),
        .size = mover.size,
        .flying = mover.flying,
        .decoy = mover.decoy,
    };
    return engagement.modelsEngaged(&search.after, there, enemy);
}

fn nearerTo(middle: Point, a: Point, b: Point) bool {
    const first = int_math.distanceSquared(middle, a);
    const second = int_math.distanceSquared(middle, b);
    if (first != second) return first < second;
    if (a.y != b.y) return a.y < b.y;
    return a.x < b.x;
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
        assert(std.meta.eql(body.circle.base(), leader.circle.base()));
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
    const ends = search.ends;
    const leader_level = movement_rules.levelOf(ends.board, ends.mover, search.leader);
    // R-217: pinned Models at another level than the Leading Model leave no Unit to set.
    if (leader_level != null and search.pinned_level != null and
        leader_level != search.pinned_level) return attempt;
    attempt.level = search.forced_level orelse leader_level orelse search.pinned_level;
    setPinned(search, &attempt, followers);
    holdEngagement(search, &attempt, followers);
    if (order.priority) setByPriority(search, &attempt, followers.len);
    if (order.keep_offsets) keepOffsets(search, &attempt, followers, order);
    @memset(search.wide_tried, 0);
    // A Model left over may link through one set after it, so go round while any gets a spot.
    for (0..followers.len) |_| {
        const before = attempt.set_count;
        for (0..followers.len) |turn| {
            const index = indexInOrder(order, turn, followers.len);
            if (attempt.spots[index] != null) continue;
            // A priority attempt has no shape to keep: close to the Leading Model comes next.
            const kept = if (order.priority)
                null
            else
                nearTarget(search, &attempt, followers[index].target);
            const spot = kept orelse try nearLeader(search, &attempt);
            if (spot) |centre| setAt(search, &attempt, followers.len, index, centre);
        }
        if (attempt.set_count == before) break;
    }
    return attempt;
}

/// Pinned Models stay where they are, and carry links once one reaches them.
fn setPinned(search: *const Search, attempt: *Attempt, followers: []const Follower) void {
    var next: usize = 0;
    for (followers, 0..) |follower, index| {
        if (!isPinned(search, follower.model)) continue;
        attempt.spots[index] = search.pinned[next].centre;
        attempt.unlinked[index] = true;
        next += 1;
    }
    linkPinned(search, attempt, followers.len);
}

fn linkPinned(search: *const Search, attempt: *Attempt, count: usize) void {
    for (0..count) |_| {
        const before = attempt.set_count;
        for (attempt.spots[0..count], attempt.unlinked[0..count]) |spot, *unlinked| {
            if (!unlinked.*) continue;
            if (!isLinked(search, attempt.set[0..attempt.set_count], spot.?)) continue;
            unlinked.* = false;
            attempt.set[attempt.set_count] = baseSet(search, spot.?);
            attempt.set_count += 1;
        }
        if (attempt.set_count == before) break;
    }
}

/// A position that keeps the Unit Engaged, and the follower that takes it.
const Hold = struct {
    index: usize,
    centre: Point,
    /// The enemy Units it holds that nothing held before.
    held_count: u32 = 0,
};

/// Close Ranks may not Disengage (rules 8.8.1): while an enemy Unit has no Model Engaged with it,
/// a follower takes the position that holds the most such Units, before any other is set.
fn holdEngagement(search: *const Search, attempt: *Attempt, followers: []const Follower) void {
    const engaged = switch (search.goal) {
        .close_ranks => |close| close.engaged,
        .keep_shape, .charge, .directly => return,
    };
    // Each turn holds at least one more Unit.
    for (0..engaged.len) |_| {
        const hold = bestHold(search, attempt, followers, engaged) orelse break;
        setAt(search, attempt, followers.len, hold.index, hold.centre);
    }
    for (engaged) |*unit| {
        if (!isHeld(search, attempt, followers.len, unit[0..1])) attempt.disengaged_count += 1;
    }
}

/// Of equals, a contact spot comes before one in Engagement Range, and that before staying put.
fn bestHold(
    search: *const Search,
    attempt: *const Attempt,
    followers: []const Follower,
    engaged: []const ids.UnitId,
) ?Hold {
    const free = firstUnset(attempt.spots[0..followers.len]) orelse return null;
    var best: Hold = .{ .index = free, .centre = search.leader.centre };
    for (engaged) |*unit| {
        if (isHeld(search, attempt, followers.len, unit[0..1])) continue;
        const centre = firstContact(search, attempt, unit[0..1]) orelse continue;
        const count = newlyHeld(search, attempt, followers.len, engaged, centre);
        if (count > best.held_count) {
            best = .{ .index = free, .centre = centre, .held_count = count };
        }
    }
    for ([_][]const Point{ search.contacts, search.in_reach }) |spots| {
        for (spots) |centre| {
            const count = newlyHeld(search, attempt, followers.len, engaged, centre);
            if (count <= best.held_count or !takes(search, attempt, centre)) continue;
            best = .{ .index = free, .centre = centre, .held_count = count };
        }
    }
    // A follower may stay where it stands, even beyond the Coherency distance.
    const set = attempt.set[0..attempt.set_count];
    for (followers, 0..) |follower, index| {
        if (attempt.spots[index] != null) continue;
        const body = findModel(search.ends.board, search.ends.mover.unit, follower.model);
        const centre = body.circle.centre;
        const count = newlyHeld(search, attempt, followers.len, engaged, centre);
        if (count <= best.held_count or !mayEnd(search, centre)) continue;
        if (!isFree(search, set, centre) or !isLinked(search, set, centre)) continue;
        best = .{ .index = index, .centre = centre, .held_count = count };
    }
    return if (best.held_count == 0) null else best;
}

fn newlyHeld(
    search: *const Search,
    attempt: *const Attempt,
    count: usize,
    engaged: []const ids.UnitId,
    centre: Point,
) u32 {
    var held: u32 = 0;
    for (engaged) |*unit| {
        if (!engagesAny(search, centre, unit[0..1])) continue;
        if (!isHeld(search, attempt, count, unit[0..1])) held += 1;
    }
    return held;
}

fn firstUnset(spots: []const ?Point) ?usize {
    for (spots, 0..) |spot, index| {
        if (spot == null) return index;
    }
    return null;
}

fn isHeld(
    search: *const Search,
    attempt: *const Attempt,
    count: usize,
    enemy: []const ids.UnitId,
) bool {
    if (engagesAny(search, search.leader.centre, enemy)) return true;
    for (attempt.spots[0..count]) |spot| {
        const centre = spot orelse continue;
        if (engagesAny(search, centre, enemy)) return true;
    }
    return false;
}

/// The free contact spot nearest the Leading Model: round an enemy, or touching an enemy and a
/// Model already set.
fn firstContact(search: *const Search, attempt: *const Attempt, units: []const ids.UnitId) ?Point {
    var best: ?Point = null;
    for (search.contacts) |centre| {
        if (!engagesAny(search, centre, units) or !takes(search, attempt, centre)) continue;
        best = centre;
        break;
    }
    for (search.ends.board.bodies) |body| {
        if (std.mem.findScalar(ids.UnitId, units, body.unit) == null) continue;
        for (attempt.set[0..attempt.set_count]) |beside| {
            var crossings: [contact_spots.both_count_max]Point = undefined;
            const found = contact_spots.touchingBothBase(
                body.circle,
                beside,
                search.leader,
                &crossings,
            );
            for (found) |centre| {
                if (best) |nearest| {
                    if (!nearerTo(search.leader.centre, centre, nearest)) continue;
                }
                const base = shape(search, centre);
                if (!onBattlefield(search, centre)) continue;
                if (!shapes.inBaseContact(base, body.circle)) continue;
                // Round Bases take the exact crossings; the walk of any other shape is checked.
                const round = base.half_spine == 0 and body.circle.half_spine == 0 and
                    beside.half_spine == 0;
                if (!round and !shapes.inBaseContact(base, beside)) continue;
                if (engages(search, centre, body) and takes(search, attempt, centre)) best = centre;
            }
        }
    }
    return best;
}

/// Every Model that can take a spot of the first priority does, then of the second.
fn setByPriority(search: *const Search, attempt: *Attempt, count: usize) void {
    const contact_units: ?[]const ids.UnitId = switch (search.goal) {
        .keep_shape => unreachable,
        .charge => |targets| targets,
        .close_ranks => |close| close.engaged,
        .directly => null,
    };
    if (contact_units) |units| {
        for (0..count) |index| {
            if (attempt.spots[index] != null) continue;
            const centre = firstContact(search, attempt, units) orelse break;
            setAt(search, attempt, count, index, centre);
        }
    }
    for (0..count) |index| {
        if (attempt.spots[index] != null) continue;
        const spot = switch (search.goal) {
            .keep_shape => unreachable,
            .charge, .directly => firstFree(search, attempt, search.in_reach),
            .close_ranks => |close| besideFighter(search, attempt, close.engaged),
        };
        setAt(search, attempt, count, index, spot orelse break);
    }
}

fn firstFree(search: *const Search, attempt: *const Attempt, spots: []const Point) ?Point {
    const set = attempt.set[0..attempt.set_count];
    for (spots) |centre| {
        if (!isFree(search, set, centre) or !levelWith(search, attempt, centre)) continue;
        if (isLinked(search, set, centre)) return centre;
    }
    return null;
}

/// The spot nearest the Leading Model that touches a set Model within Engagement Range.
fn besideFighter(
    search: *const Search,
    attempt: *const Attempt,
    enemies: []const ids.UnitId,
) ?Point {
    var best: ?Point = null;
    for (attempt.set[0..attempt.set_count]) |friend| {
        if (!engagesAny(search, friend.centre, enemies)) continue;
        for (0..contact_spots.direction_count) |index| {
            const centre = contact_spots.touchingBase(friend, search.leader, @intCast(index));
            if (best) |found| {
                if (!nearerTo(search.leader.centre, centre, found)) continue;
            }
            const base = shape(search, centre);
            if (!shapes.inBaseContact(base, friend)) continue;
            if (takes(search, attempt, centre)) best = centre;
        }
    }
    return best;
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
            if (takes(search, attempt, target)) {
                setAt(search, attempt, followers.len, index, target);
            }
        }
        if (attempt.set_count == before) break;
    }
}

fn indexInOrder(order: Order, turn: usize, count: usize) usize {
    return if (order.farthest_first) count - 1 - turn else turn;
}

fn setAt(
    search: *const Search,
    attempt: *Attempt,
    count: usize,
    index: usize,
    centre: Point,
) void {
    attempt.spots[index] = centre;
    attempt.set[attempt.set_count] = shape(search, centre);
    attempt.set_count += 1;
    if (attempt.level == null) attempt.level = levelAt(search, centre);
    linkPinned(search, attempt, count);
}

/// A follower can be set at `centre` and stay In Coherency.
fn takes(search: *const Search, attempt: *const Attempt, centre: Point) bool {
    const set = attempt.set[0..attempt.set_count];
    // A kept offset can point far off a large battlefield, past what measuring takes.
    if (!onBattlefield(search, centre)) return false;
    if (!inRange(search, centre) or !isFree(search, set, centre)) return false;
    if (!mayEnd(search, centre)) return false;
    if (!levelWith(search, attempt, centre)) return false;
    return isLinked(search, set, centre);
}

/// R-217: the Effective Size a Model at `centre` stands at, null on a ramp.
fn levelAt(search: *const Search, centre: Point) ?u8 {
    return movement_rules.levelOf(search.ends.board, search.ends.mover, shape(search, centre));
}

/// R-217: a Model at `centre` is on a ramp, or at the level of the others of the Unit.
fn levelWith(search: *const Search, attempt: *const Attempt, centre: Point) bool {
    const mine = levelAt(search, centre) orelse return true;
    return mine == (attempt.level orelse mine);
}

/// The Action lets a Model end here, and no pinned Model is in the way.
fn mayEnd(search: *const Search, centre: Point) bool {
    if (!isFree(search, search.pinned, centre)) return false;
    return movement_rules.followerEndpointLegal(search.ends, search.rule, centre);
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
        const legal = ends.* orelse mayEnd(search, centre);
        ends.* = legal;
        // A Model off a ramp that is off the Unit's elevation stays so as the Unit grows.
        const level = legal and levelWith(search, attempt, centre);
        if (!level or !isFree(search, added, centre)) {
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

/// The Base of a Model of the Unit set at `centre`, facing as the Leading Model does.
fn shape(search: *const Search, centre: Point) Circle {
    return search.ends.mover.at(centre);
}

fn inRange(search: *const Search, centre: Point) bool {
    const base = shape(search, centre);
    const distance = search.ends.mover.coherency_distance;
    return coherency.modelInCoherencyRange(search.leader, base, distance);
}

/// `inRange` for a Model already set.
fn setInRange(search: *const Search, centre: Point) bool {
    const distance = search.ends.mover.coherency_distance;
    return coherency.modelInCoherencyRange(search.leader, baseSet(search, centre), distance);
}

/// On none of `set`, the Unit's own Models, which `endpointFits` does not look at.
fn isFree(search: *const Search, set: []const Circle, centre: Point) bool {
    const base = shape(search, centre);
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
fn attemptCost(search: *const Search, attempt: *const Attempt, count: usize) u32 {
    // Disengaging counts for more than any number of casualties.
    const disengage_cost = limits.unit_model_count_max * limits.unit_model_count_max;
    var cost: u32 = attempt.disengaged_count * disengage_cost;
    for (attempt.spots[0..count], attempt.unlinked[0..count]) |spot, unlinked| {
        const centre = spot orelse {
            cost += limits.unit_model_count_max;
            continue;
        };
        if (unlinked or !setInRange(search, centre)) cost += 1;
    }
    return cost;
}

fn placementOf(
    arena: Allocator,
    search: *const Search,
    followers: []const Follower,
    attempt: *const Attempt,
) Allocator.Error!Placement {
    const out = try arena.alloc(Spot, followers.len);
    for (out, followers, 0..) |*result, follower, index| {
        const spot = attempt.spots[index];
        const linked = !attempt.unlinked[index];
        result.* = .{
            .model = follower.model,
            .at = spot,
            .in_coherency = if (spot) |centre| linked and setInRange(search, centre) else false,
            .facing = facingOf(search, follower.model),
        };
    }
    std.mem.sort(Spot, out, {}, byModel);
    return .{ .spots = out, .engagement_kept = attempt.disengaged_count == 0 };
}

/// The Leading Model's end facing; a pinned Model is not moved, so it keeps its own (R-192),
/// and a held one faces as it was put.
fn facingOf(search: *const Search, model: ids.ModelIndex) shapes.Facing {
    for (search.pinned_models, search.pinned) |pinned, base| {
        if (pinned == model) return base.facing;
    }
    return search.ends.mover.facing;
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
    std.sort.pdq(Point, found, Point{ .x = 0, .y = 0 }, nearerTo);
    return found;
}
