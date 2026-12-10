//! Previews of the Leading Model's move: whether it may go somewhere and by which way.

const std = @import("std");
const Allocator = std.mem.Allocator;
const abilities = @import("../abilities.zig");
const data = @import("data");
const followers_action = @import("../actions/followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const place_query = @import("place.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Unit = @import("../unit.zig").Unit;
const characteristics = @import("../rules/characteristics.zig");
const scene = @import("scene.zig");
const Scratch = @import("Scratch.zig");
const limits = geometry.limits;
const movement_rules = geometry.movement_rules;
const Point = geometry.Point;

const units_per_inch = limits.units_per_inch;

pub const Error = scene.Error || error{
    UnknownModel,
    UnitCannotMove,
    DistanceTooLong,
    TooManyWaypoints,
    InvalidChargeTarget,
    TooComplex,
    IllegalMove,
};

/// A move of a deployed Unit's Leading Model. Lengths are in 1/100 inch.
pub const Move = struct {
    unit: ids.UnitId,
    /// An index into the Unit's models.
    leader: ids.ModelIndex,
    /// Where its centre ends.
    to: Point,
    /// Turning points on the way, up to `limits.waypoint_count_max`; null takes the shortest way.
    waypoints: ?[]const Point = null,
    /// How far it may go, at most 8192; null is the card's Speed.
    distance: ?u32 = null,
    /// The Units charged; empty for Move, Run and Disengage.
    charge_targets: []const ids.UnitId = &.{},
    /// The ability whose path this is, judged by its own rule (Blink, Go! Go! Go!); null is the
    /// Unit's own move. Not with `charge_targets`.
    ability: ?data.AbilityId = null,
    /// Which way the Leading Model ends facing; null keeps its facing (R-192).
    facing: ?geometry.Facing = null,
};

pub const MoveCheck = struct {
    /// Null when the move is legal.
    problem: ?Problem,
    /// Start to end; empty when no way was found.
    path: []const Point,
    length: u32,

    pub const Problem = enum {
        /// The Leading Model may not end there.
        end_illegal,
        /// No shortest way there within the distance.
        no_way,
        /// A leg between the waypoints cannot be walked.
        blocked,
        /// The waypoints' way is longer than the distance.
        too_far,
        target_not_engaged,
        /// The ability sets a new Unit (MORPH): only its use can judge that.
        not_previewed,
    };
};

/// The Leading Model, ready to move.
pub const Leader = struct {
    view: *const GameView,
    unit: *const Unit,
    start: Point,
    obstacles: geometry.obstacles.Obstacles,
};

pub fn checkMove(arena: Allocator, view: *const GameView, move: Move) Error!MoveCheck {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const checked = try checkMoveOf(&reader, move);
    try scratch.check();
    return checked;
}

/// `checkMove` over a Reader, whose `lookup` is the abilities' code (tests supply their own).
/// The Reader needs a Scratch, and an arena that holds the result.
pub fn checkMoveOf(reader: *const Reader, move: Move) Error!MoveCheck {
    const board = try reader.scratch.?.boardOf(reader.view);
    const way = try wayOf(reader, move);
    const leader = try leaderFor(reader, board, move, way);
    return judge(reader, &leader, move, way);
}

/// Where the Unit's other Models go when the Leading Model makes `move`, which must be legal.
pub fn placeFollowers(
    arena: Allocator,
    view: *const GameView,
    move: Move,
) Error![]const geometry.place_followers.Spot {
    var scratch: Scratch = .{ .arena = arena };
    const board = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const way = try wayOf(&reader, move);
    const leader = try leaderFor(&reader, board, move, way);
    const checked = try judge(&reader, &leader, move, way);
    try scratch.check();
    if (checked.problem != null) return error.IllegalMove;
    const placement = geometry.place_followers.placeFollowers(
        arena,
        &leader.obstacles,
        try endRuleOf(&reader, &leader, move, way),
        .keep_shape,
        move.leader,
        checked.path,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // Only a Deploy is refused.
        error.DeployRefused => unreachable,
    };
    return placement.spots;
}

/// Whether hand-placed Followers are accepted after a legal move (R-081).
pub const FollowersCheck = struct {
    /// Null when `followers` are legal.
    problem: ?Problem,

    pub const Problem = enum {
        /// Not one position per Follower, off the battlefield, or not a legal end.
        end_illegal,
        not_in_coherency,
    };
};

/// What `Command.followers` would be judged as, for a legal `move`: one position per Follower.
pub fn checkFollowers(
    arena: Allocator,
    view: *const GameView,
    move: Move,
    followers: []const Point,
    follower_facings: []const geometry.Facing,
) Error!FollowersCheck {
    var scratch: Scratch = .{ .arena = arena };
    const board = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const way = try wayOf(&reader, move);
    const leader = try leaderFor(&reader, board, move, way);
    const checked = try judge(&reader, &leader, move, way);
    try scratch.check();
    if (checked.problem != null) return error.IllegalMove;
    const request: followers_action.Request = .{
        .path = checked.path,
        .rule = try endRuleOf(&reader, &leader, move, way),
        .manual = followers,
    };
    const judged = try followers_action.manualSpots(
        arena,
        &leader.obstacles,
        leader.unit.models,
        move.leader,
        request,
        follower_facings,
    );
    return switch (judged) {
        .spots => .{ .problem = null },
        .rejected => |rejection| .{ .problem = switch (rejection) {
            .not_in_coherency => .not_in_coherency,
            else => .end_illegal,
        } },
    };
}

/// Moving by the Unit's movement rules, as the server's moves do.
pub fn leadingModel(
    reader: *const Reader,
    board: *const geometry.Board,
    unit_id: ids.UnitId,
    model: ids.ModelIndex,
    facing: ?geometry.Facing,
) Error!Leader {
    return leaderIn(reader, board, unit_id, model, false, facing);
}

/// How the ability behind a path moves the Unit.
const Way = union(enum) {
    /// The Unit's own move, as far as `Move.distance` says.
    ordinary,
    /// An ordinary move of at most this many 1/100 inch.
    move: i32,
    place: place_query.Placing,
    /// The ability reads no path.
    no_path,
    unchecked,
};

fn wayOf(reader: *const Reader, move: Move) Error!Way {
    const id = move.ability orelse return .ordinary;
    if (move.charge_targets.len > 0) return error.InvalidChargeTarget;
    const written = reader.lookup(id);
    if (!written.takes_path) return .no_path;
    return switch (written.path_rule) {
        .move => |distance| .{ .move = distance },
        .place => |rule| .{ .place = rule },
        .morph, .none => .unchecked,
    };
}

fn leaderFor(
    reader: *const Reader,
    board: *const geometry.Board,
    move: Move,
    way: Way,
) Error!Leader {
    return leaderIn(reader, board, move.unit, move.leader, way == .place, move.facing);
}

/// `setting`: the Unit is set down, not moved (PLACE): no Gap Clearance, access points or
/// crushing, and BURROWED stays. `facing` is the way the Base ends, null its own.
fn leaderIn(
    reader: *const Reader,
    board: *const geometry.Board,
    unit_id: ids.UnitId,
    model: ids.ModelIndex,
    setting: bool,
    facing: ?geometry.Facing,
) Error!Leader {
    const view = reader.view;
    const arena = reader.arena;
    const unit = try scene.deployedUnit(view, unit_id);
    if (model >= unit.models.len) return error.UnknownModel;
    // A Unit moves without BURROWED, as `followers.stage` has it.
    var moving = unit.*;
    if (!setting) moving.statuses.burrowed = false;
    const body = scene.bodyOf(view.rules_version, &moving, model);
    const rules = if (setting)
        followers_action.setRules(reader, unit_id)
    else
        scene.moveRulesOf(reader, unit_id);
    const crushing = try scene.crushingBoard(arena, board, rules);
    const obstacles: geometry.obstacles.Obstacles =
        try .build(arena, crushing.board, scene.moverOf(body, rules), &.{});
    return .{
        .unit = unit,
        .view = view,
        .start = body.circle.centre,
        .obstacles = obstacles.faced(facing),
    };
}

/// `asked`, or the Unit's Speed as it is now.
pub fn distanceOf(reader: *const Reader, leader: *const Leader, asked: ?u32) Error!u32 {
    if (asked) |distance| {
        if (distance > limits.distance_query_max) return error.DistanceTooLong;
        return distance;
    }
    std.debug.assert(reader.view == leader.view);
    const inches = characteristics.speed(reader, leader.unit.id) orelse
        return error.UnitCannotMove;
    return @min(@as(u32, inches) * units_per_inch, limits.distance_query_max);
}

fn ruleOf(move: Move) movement_rules.EndRule {
    if (move.charge_targets.len == 0) return .move;
    return .{ .charge = move.charge_targets };
}

/// The end rule of the way: a PLACE may engage in the Assault Phase.
fn endRuleOf(
    reader: *const Reader,
    leader: *const Leader,
    move: Move,
    way: Way,
) Error!movement_rules.EndRule {
    return switch (way) {
        .place => |placed| try place_query.endRule(reader, leader, move.to, placed.rule),
        else => ruleOf(move),
    };
}

fn judge(reader: *const Reader, leader: *const Leader, move: Move, way: Way) Error!MoveCheck {
    if (!scene.onBattlefield(leader.obstacles.board.battlefield, move.to)) {
        return error.OutsideBattlefield;
    }
    return switch (way) {
        .ordinary => judgeMove(reader, leader, move, move.distance),
        .move => |distance| judgeMove(reader, leader, move, @intCast(distance)),
        .place => |placed| place_query.judge(reader, leader, move, placed),
        .no_path => .{ .problem = .end_illegal, .path = &.{}, .length = 0 },
        .unchecked => .{ .problem = .not_previewed, .path = &.{}, .length = 0 },
    };
}

fn judgeMove(
    reader: *const Reader,
    leader: *const Leader,
    move: Move,
    asked: ?u32,
) Error!MoveCheck {
    const arena = reader.arena;
    const distance = try distanceOf(reader, leader, asked);
    const obstacles = &leader.obstacles;
    try checkTargets(obstacles.board, obstacles.mover.owner, move.charge_targets);
    var found = if (move.waypoints) |waypoints|
        try drawnPath(arena, leader, waypoints, move.to, distance)
    else
        try shortestPath(arena, leader, move.to, distance);
    if (!movement_rules.modelEndpointLegal(obstacles, ruleOf(move), move.to)) {
        found.problem = .end_illegal;
    } else if (found.problem == null and move.charge_targets.len > 0) {
        if (!movement_rules.chargeEndpointLegal(obstacles, found.path, move.charge_targets)) {
            found.problem = .target_not_engaged;
        }
    }
    return found;
}

/// Each target is another player's Unit with Models on the battlefield, named once.
fn checkTargets(
    board: *const geometry.Board,
    owner: ids.PlayerId,
    targets: []const ids.UnitId,
) Error!void {
    if (targets.len > limits.board_model_count_max) return error.InvalidChargeTarget;
    for (targets, 0..) |target, index| {
        if (std.mem.findScalar(ids.UnitId, targets[0..index], target) != null) {
            return error.InvalidChargeTarget;
        }
        for (board.bodies) |body| {
            if (body.unit == target and body.owner != owner) break;
        } else return error.InvalidChargeTarget;
    }
}

fn shortestPath(arena: Allocator, leader: *const Leader, to: Point, distance: u32) Error!MoveCheck {
    const path = try geometry.paths.shortestPath(
        arena,
        &leader.obstacles,
        leader.start,
        to,
        distance,
    ) orelse return .{ .problem = .no_way, .path = &.{}, .length = 0 };
    return .{ .problem = null, .path = path.points, .length = path.length };
}

fn drawnPath(
    arena: Allocator,
    leader: *const Leader,
    waypoints: []const Point,
    to: Point,
    distance: u32,
) Error!MoveCheck {
    // Soft limit: only drawn waypoints; the engine's own ways may turn more often.
    if (waypoints.len > limits.waypoint_count_max) return error.TooManyWaypoints;
    for (waypoints) |point| {
        const map = leader.obstacles.board.battlefield;
        if (!scene.onBattlefield(map, point)) return error.OutsideBattlefield;
    }
    const points = try std.mem.concat(arena, Point, &.{ &.{leader.start}, waypoints, &.{to} });
    var length: u32 = 0;
    for (points[0 .. points.len - 1], points[1..]) |a, b| {
        length += geometry.int_math.lengthFloor(a, b);
    }
    const checked = geometry.traverse.checkPath(&leader.obstacles, leader.start, waypoints, to);
    const problem: ?MoveCheck.Problem = switch (checked) {
        .blocked_leg => .blocked,
        .ok => if (length > distance) .too_far else null,
    };
    return .{ .problem = problem, .path = points, .length = length };
}

test "a preview goes as far as the Unit's Speed is now" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var units = [_]Unit{.{
        .id = 1,
        .owner = 0,
        .profile = .marauder,
        .deployed = true,
        .models = &.{.{
            .position = .{ .x = 500, .y = 500 },
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        }},
    }};
    const view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &units,
        .decisions = &.{},
    };
    // 8 inches: past the lone Marauder's 7, within it with BUFF Speed (3).
    const move: Move = .{ .unit = 1, .leader = 0, .to = .{ .x = 1300, .y = 500 } };
    const short = try checkMove(arena.allocator(), &view, move);
    try std.testing.expectEqual(.no_way, short.problem.?);
    units[0].effects = &.{.{
        .source = .stimpack,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = 3 } },
    }};
    const buffed = try checkMove(arena.allocator(), &view, move);
    try std.testing.expectEqual(null, buffed.problem);
}

test "a preview judges the end with the Base turned as asked (R-192)" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const oval: geometry.Base = .{ .oval = .{ .radius = 50, .half_spine = 100 } };
    var units = [_]Unit{
        .{
            .id = 1,
            .owner = 0,
            .profile = .marauder,
            .deployed = true,
            .models = &.{.{ .position = .{ .x = 500, .y = 500 }, .base = oval, .damage = 0 }},
        },
        .{
            .id = 2,
            .owner = 0,
            .profile = .marauder,
            .deployed = true,
            // Its edge is 100 from where the oval ends: the tip (150) is on it, the side is not.
            .models = &.{.{
                .position = .{ .x = 1263, .y = 500 },
                .base = .{ .circle = .{ .radius = 63 } },
                .damage = 0,
            }},
        },
    };
    const view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &units,
        .decisions = &.{},
    };
    var move: Move = .{ .unit = 1, .leader = 0, .to = .{ .x = 1100, .y = 500 }, .distance = 800 };
    const kept = try checkMove(arena.allocator(), &view, move);
    try std.testing.expectEqual(.end_illegal, kept.problem.?);
    move.facing = 16;
    const turned = try checkMove(arena.allocator(), &view, move);
    try std.testing.expectEqual(null, turned.problem);
}

test "a preview lets a Large Unit cross the Size 1 wall it would crush" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const wall = [_]geometry.Point{
        .{ .x = 1200, .y = 500 },
        .{ .x = 1250, .y = 500 },
        .{ .x = 1250, .y = 1500 },
        .{ .x = 1200, .y = 1500 },
    };
    var terrain: [1]geometry.Terrain = .{.{ .footprint = &wall, .size = 1, .kind = .wall }};
    var units = [_]Unit{.{
        .id = 1,
        .owner = 0,
        .profile = .siege_tank,
        .deployed = true,
        .models = &.{.{
            .position = .{ .x = 1000, .y = 1000 },
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        }},
    }};
    var view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = .{ .width = 4400, .height = 3000, .terrain = &terrain },
        .units = &units,
        .decisions = &.{},
    };
    const move: Move = .{ .unit = 1, .leader = 0, .to = .{ .x = 1620, .y = 1000 } };
    const crushed = try checkMove(arena.allocator(), &view, move);
    try std.testing.expectEqual(null, crushed.problem);
    // The same Unit with the wall at Size 2 is stopped by it.
    terrain[0].size = 2;
    const stopped = try checkMove(arena.allocator(), &view, move);
    try std.testing.expect(stopped.problem != null);
}
