//! Previews of the Leading Model's move: whether it may go somewhere and by which way.

const std = @import("std");
const Allocator = std.mem.Allocator;
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const Unit = @import("../unit.zig").Unit;
const scene = @import("scene.zig");
const limits = geometry.limits;
const movement_rules = geometry.movement_rules;
const Point = geometry.Point;

const units_per_inch = 100;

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
    /// Turning points on the way, at most 8; null takes the shortest way.
    waypoints: ?[]const Point = null,
    /// How far it may go, at most 8192; null is the card's Speed.
    distance: ?u32 = null,
    /// The Units charged; empty for Move, Run and Disengage.
    charge_targets: []const ids.UnitId = &.{},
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
    };
};

/// The Leading Model, ready to move.
pub const Leader = struct {
    rules_version: RulesVersion,
    unit: *const Unit,
    start: Point,
    obstacles: geometry.obstacles.Obstacles,
};

pub fn checkMove(arena: Allocator, view: *const GameView, move: Move) Error!MoveCheck {
    const board = try scene.load(arena, view);
    const leader = try leadingModel(arena, view, board, move.unit, move.leader);
    return judge(arena, &leader, move);
}

/// Where the Unit's other Models go when the Leading Model makes `move`, which must be legal.
pub fn placeFollowers(
    arena: Allocator,
    view: *const GameView,
    move: Move,
) Error![]const geometry.place_followers.Spot {
    const board = try scene.load(arena, view);
    const leader = try leadingModel(arena, view, board, move.unit, move.leader);
    const checked = try judge(arena, &leader, move);
    if (checked.problem != null) return error.IllegalMove;
    const placement = geometry.place_followers.placeFollowers(
        arena,
        &leader.obstacles,
        ruleOf(move),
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

pub fn leadingModel(
    arena: Allocator,
    view: *const GameView,
    board: *const geometry.Board,
    unit_id: ids.UnitId,
    model: ids.ModelIndex,
) Error!Leader {
    const unit = try scene.deployedUnit(view, unit_id);
    if (model >= unit.models.len) return error.UnknownModel;
    const body = scene.bodyOf(view.rules_version, unit, model);
    const mover: geometry.obstacles.Mover = .{
        .unit = unit.id,
        .owner = unit.owner,
        .radius = body.circle.radius,
        .size = body.size,
        .flying = body.flying,
    };
    return .{
        .unit = unit,
        .rules_version = view.rules_version,
        .start = body.circle.centre,
        .obstacles = try .build(arena, board, mover, &.{}),
    };
}

/// `asked`, or the card's Speed.
pub fn distanceOf(version: RulesVersion, unit: *const Unit, asked: ?u32) Error!u32 {
    if (asked) |distance| {
        if (distance > limits.distance_query_max) return error.DistanceTooLong;
        return distance;
    }
    const profile = scene.profileOf(version, unit);
    const alone = if (unit.models.len == 1) profile.speed_alone_inches else null;
    const inches = alone orelse profile.speed_inches orelse return error.UnitCannotMove;
    return @as(u32, inches) * units_per_inch;
}

fn ruleOf(move: Move) movement_rules.EndRule {
    if (move.charge_targets.len == 0) return .move;
    return .{ .charge = move.charge_targets };
}

fn judge(arena: Allocator, leader: *const Leader, move: Move) Error!MoveCheck {
    const distance = try distanceOf(leader.rules_version, leader.unit, move.distance);
    const obstacles = &leader.obstacles;
    if (!scene.onBattlefield(obstacles.board.battlefield, move.to)) {
        return error.OutsideBattlefield;
    }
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
