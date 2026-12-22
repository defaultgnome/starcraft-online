//! Previews of the Leading Model's move: whether it may go somewhere and by which way.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Obstacles = geometry.obstacles.Obstacles;
const abilities = @import("../abilities.zig");
const close_combat = @import("../actions/close_combat.zig");
const data = @import("data");
const followers_action = @import("../actions/followers.zig");
const movement_action = @import("../actions/movement.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const place_query = @import("place.zig");
const summon_query = @import("summon.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Model = @import("../unit.zig").Model;
const Token = @import("../token.zig").Token;
const Unit = @import("../unit.zig").Unit;
const characteristics = @import("../rules/characteristics.zig");
const scene = @import("scene.zig");
const Scratch = @import("Scratch.zig");
const limits = geometry.limits;
const movement_rules = geometry.movement_rules;
const Point = geometry.Point;

const units_per_inch = limits.units_per_inch;
/// The spacing of the ends a snap tries, in 1/100 inch.
const snap_step = limits.grid_step_hundredths;
/// Soft limit, in 1/100 inch: the furthest a snap looks, which bounds its grid. A longer move
/// snaps to an end within it.
const snap_distance_max = 3000;
/// Soft limit: the engaging ends a Charge's snap finds the way to, nearest the click first. Past
/// it the move is not snapped.
const charge_tries_max = 256;
/// Soft limit: the ends a PLACE's snap judges, nearest the click first. Past it the move is not
/// snapped.
const place_tries_max = 256;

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
    /// The Action, judged as the engine makes it. Only `move` takes an `ability`.
    kind: Kind = .move,
    unit: ids.UnitId,
    /// An index into the Unit's models.
    leader: ids.ModelIndex,
    /// Where its centre ends.
    to: Point,
    /// Turning points on the way, up to `limits.waypoint_count_max`; null takes the shortest way.
    waypoints: ?[]const Point = null,
    /// How far it may go, at most 8192; null is the card's Speed.
    distance: ?u32 = null,
    /// The declared targets of a `charge`; a target off the battlefield is dropped, as the
    /// Charge move drops it. Empty when the declaration is not known here: any enemy may then be
    /// Engaged, and Confirm judges the rest.
    charge_targets: []const ids.UnitId = &.{},
    /// The ability whose path this is, judged by its own rule (Blink, Go! Go! Go!); null is the
    /// Unit's own move.
    ability: ?data.AbilityId = null,
    /// Which way the Leading Model ends facing; null keeps its facing (R-192).
    facing: ?geometry.Facing = null,

    /// A `close_ranks` goes `close_combat.close_ranks_distance_max` unless `distance` says.
    pub const Kind = enum { move, run, disengage, charge, close_ranks };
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
        /// A Charge's Leading Model ends within Engagement Range only, though Base-to-Base contact
        /// with a target is within the distance (R-218).
        not_base_to_base,
        /// A Disengage with no legal end in reach stays and fails (R-063): its Leading Model is
        /// removed.
        disengage_fails,
        /// The Unit is in Reserves, with no Model to move: only the ability's use can set it.
        in_reserves,
    };
};

/// A move judged once, and what placing the rest of the Unit needs when it is legal.
pub const Judged = struct {
    check: MoveCheck,
    /// Null unless `check.problem` is null.
    legal: ?Legal,

    pub const Legal = struct {
        leader: Leader,
        /// Where the Unit's Models may end.
        rule: movement_rules.EndRule,
        /// Where its Followers go.
        goal: geometry.place_followers.Goal,
    };
};

/// The Leading Model, ready to move.
pub const Leader = struct {
    view: *const GameView,
    unit: *const Unit,
    start: Point,
    obstacles: geometry.obstacles.Obstacles,

    /// The Unit as it was staged, on the view it was staged on.
    pub fn ofStaged(staged: *const followers_action.Staged) Leader {
        return .{
            .view = staged.view,
            .unit = staged.view.findUnit(staged.unit.id).?,
            .start = staged.start(),
            .obstacles = staged.obstacles,
        };
    }
};

/// A Scratch of its own, for the Board of a view staged apart from the Reader's: swapping the
/// Reader's would rebuild its Board.
pub fn ownScratch(reader: *const Reader) Allocator.Error!*Scratch {
    const own = try reader.arena.create(Scratch);
    own.* = .{ .arena = reader.arena };
    return own;
}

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
    return (try judged(reader, move)).check;
}

/// The move judged, with its Leading Model and end rule. The Reader needs a Scratch, and an
/// arena that holds the result; checking the Scratch is the caller's.
pub fn judged(reader: *const Reader, move: Move) Error!Judged {
    const unit = reader.view.findUnit(move.unit) orelse return error.UnknownUnit;
    if (!unit.deployed and !unit.destroyed) {
        return .{ .check = .{ .problem = .in_reserves, .path = &.{}, .length = 0 }, .legal = null };
    }
    const board = try reader.scratch.?.boardOf(reader.view);
    const way = try wayOf(reader, move);
    const leader = try leaderFor(reader, board, move, way);
    const ending = try endingOf(reader, &leader, move, way);
    const check = try judge(reader, &leader, move, way, ending);
    if (check.problem != null) return .{ .check = check, .legal = null };
    const legal: Judged.Legal = .{ .leader = leader, .rule = ending.rule, .goal = goalOf(ending) };
    return .{ .check = check, .legal = legal };
}

/// The legal end nearest the `move.to` that `problem` turned down (#79), on a grid of
/// `snap_step` within the move's distance. Null when such a move is not snapped (drawn
/// waypoints) or has no legal end.
pub fn snappedEnd(reader: *const Reader, move: Move, problem: MoveCheck.Problem) Error!?Point {
    if (move.waypoints != null) return null;
    switch (problem) {
        .end_illegal, .no_way, .too_far, .target_not_engaged, .not_base_to_base => {},
        .blocked, .disengage_fails, .in_reserves => return null,
    }
    const way = try wayOf(reader, move);
    const asked: ?u32 = switch (way) {
        .ordinary => askedOf(move),
        .move => |distance| @intCast(distance),
        .no_path => return null,
        else => null,
    };
    const board = try reader.scratch.?.boardOf(reader.view);
    const leader = try leaderFor(reader, board, move, way);
    switch (way) {
        .place => return nearestPlaced(reader, &leader, move, way),
        .summon, .morph => {
            const setting: summon_query.Setting = try .init(reader, &leader, move, way);
            return summon_query.nearest(setting, move.to);
        },
        .at_token, .near_token => |kind| {
            if (place_query.centreOnly(reader, move.unit, way)) {
                return place_query.tokenCentre(reader, move.unit, kind);
            }
            // Every cell centre is a legal point, so the shading is what a tap snaps to.
            return null;
        },
        .set_unit, .near_owner => return null,
        .ordinary, .move => {},
        .no_path => unreachable,
    }
    const ending = try endingOf(reader, &leader, move, way);
    const distance = try distanceOf(reader, &leader, asked);
    return nearestLegalEnd(reader.arena, &leader, move.leader, ending, move.to, distance);
}

/// Where the Unit's other Models go when the Leading Model makes `move`, which must be legal.
pub fn placeFollowers(
    arena: Allocator,
    view: *const GameView,
    move: Move,
) Error![]const geometry.place_followers.Spot {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = try judged(&reader, move);
    try scratch.check();
    const legal = found.legal orelse return error.IllegalMove;
    return followersOf(arena, &legal, move, found.check.path);
}

/// `placeFollowers` after a legal judged move whose Leading Model goes along `path`.
pub fn followersOf(
    arena: Allocator,
    legal: *const Judged.Legal,
    move: Move,
    path: []const Point,
) Error![]const geometry.place_followers.Spot {
    const placement = geometry.place_followers.placeFollowers(
        arena,
        &legal.leader.obstacles,
        legal.rule,
        legal.goal,
        move.leader,
        path,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // Only a Deploy is refused.
        // A Deploy with no room: the player sets the Followers by hand.
        error.DeployRefused => return unplaced(arena, legal.leader.unit.models.len, move.leader),
    };
    return placement.spots;
}

/// A Spot with no place for each Model but the Leading Model: none is in Coherency.
pub fn unplaced(
    arena: Allocator,
    count: usize,
    leader: ids.ModelIndex,
) Allocator.Error![]const geometry.place_followers.Spot {
    var spots: std.ArrayList(geometry.place_followers.Spot) = .empty;
    for (0..count) |model| {
        if (model == leader) continue;
        const spot: geometry.place_followers.Spot = .{
            .model = @intCast(model),
            .at = null,
            .in_coherency = false,
        };
        try spots.append(arena, spot);
    }
    return spots.items;
}

/// Whether hand-placed Followers are accepted after a legal move (R-081).
pub const FollowersCheck = struct {
    /// Null when `followers` are legal.
    problem: ?Problem,
    /// The Followers out of Coherency: a move that goes ahead anyway removes them (R-201).
    out_of_coherency: []const ids.ModelIndex = &.{},
    /// The Followers of a Charge that a better spot is free for (R-218).
    out_of_priority: []const ids.ModelIndex = &.{},

    pub const Problem = enum {
        /// Not one position per Follower, off the battlefield, or not a legal end.
        end_illegal,
        not_in_coherency,
        /// A Charge's Followers: some could stand nearer the target (R-218), `out_of_priority`.
        charge_priority,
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
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = try judged(&reader, move);
    try scratch.check();
    const legal = found.legal orelse return error.IllegalMove;
    const path = found.check.path;
    return followersCheckOf(arena, &legal, move, path, followers, follower_facings);
}

/// `checkFollowers` after a legal judged move whose Leading Model goes along `path`.
pub fn followersCheckOf(
    arena: Allocator,
    legal: *const Judged.Legal,
    move: Move,
    path: []const Point,
    followers: []const Point,
    follower_facings: []const geometry.Facing,
) Error!FollowersCheck {
    const request: followers_action.Request = .{
        .path = path,
        .rule = legal.rule,
        .goal = legal.goal,
        .manual = followers,
        .removes_out_of_coherency = true,
    };
    const leader = &legal.leader;
    const judged_spots = try followers_action.manualSpots(
        arena,
        &leader.obstacles,
        leader.unit.models,
        move.leader,
        request,
        follower_facings,
    );
    const spots = switch (judged_spots) {
        .spots => |spots| spots,
        // Not being In Coherency is no rejection here: it takes the Model's spot.
        .rejected => |rejection| {
            std.debug.assert(rejection == .end_illegal);
            return .{ .problem = .end_illegal };
        },
    };
    var removed: std.ArrayList(ids.ModelIndex) = .empty;
    for (spots) |spot| {
        if (spot.at == null) try removed.append(arena, spot.model);
    }
    const farther = try followers_action.outOfPriority(arena, &leader.obstacles, request, spots);
    const problem: ?FollowersCheck.Problem = if (removed.items.len > 0)
        .not_in_coherency
    else if (farther.len > 0)
        .charge_priority
    else
        null;
    return .{ .problem = problem, .out_of_coherency = removed.items, .out_of_priority = farther };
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

/// An ability's path as `moveReach` shades it: its Leading Model, and its way, a move or a
/// PLACE.
pub const AbilityPath = struct { leader: Leader, way: Way };

/// error.UnitCannotMove for a path with no reach to shade (none).
pub fn abilityPath(
    reader: *const Reader,
    board: *const geometry.Board,
    unit_id: ids.UnitId,
    model: ids.ModelIndex,
    ability: data.AbilityId,
    facing: ?geometry.Facing,
) Error!AbilityPath {
    const unit = reader.view.findUnit(unit_id) orelse return error.UnknownUnit;
    if (unit.models.len == 0) return error.UnknownModel;
    // `model` indexes the arriving Unit for a SUMMON, MORPH, card-set Unit or answer, whose own
    // `leaderFor` (query/summon.zig `leader`, query/place.zig `setLeader`) refuses an unknown one;
    // a move or PLACE keeps it within the acting Unit.
    const start = unit.models[if (model < unit.models.len) model else 0].position;
    var move: Move = .{ .unit = unit_id, .leader = model, .to = start, .ability = ability };
    move.facing = facing;
    const way = try wayOf(reader, move);
    switch (way) {
        .ordinary, .no_path => return error.UnitCannotMove,
        else => {},
    }
    return .{ .leader = try leaderFor(reader, board, move, way), .way = way };
}

/// How the ability behind a path moves the Unit.
pub const Way = union(enum) {
    /// The Unit's own move, as far as `Move.distance` says.
    ordinary,
    /// An ordinary move of at most this many 1/100 inch.
    move: i32,
    place: place_query.Placing,
    /// A new Unit of this profile is set beside the acting Unit (SUMMON).
    summon: data.UnitProfileId,
    /// One Model of this profile is set beside the acting Unit, which loses Models (MORPH).
    morph: data.UnitProfileId,
    /// A Unit a card sets where its text says (R-127).
    set_unit: SetUnit,
    /// The answer sets the acting Unit on its token of this kind (R-106).
    at_token: Token.Kind,
    /// The answer sets the acting Unit Within Coherency distance of its token (R-145).
    near_token: Token.Kind,
    /// The answer sets the Nova Surprise! names beside the Unit that owns it (R-199).
    near_owner,
    /// The ability reads no path.
    no_path,
};

pub const SetUnit = @FieldType(abilities.Ability.PathRule, "set_unit");

fn wayOf(reader: *const Reader, move: Move) Error!Way {
    if (move.kind != .charge and move.charge_targets.len > 0) return error.InvalidChargeTarget;
    const id = move.ability orelse return .ordinary;
    if (move.kind != .move) return error.InvalidChargeTarget;
    const written = reader.lookup(id);
    if (!written.takes_path) {
        return switch (written.answer_path) {
            .none => .no_path,
            .at_token => |kind| .{ .at_token = kind },
            .near_token => |kind| .{ .near_token = kind },
            .near_owner => .near_owner,
        };
    }
    return switch (written.path_rule) {
        .move => |distance| .{ .move = distance },
        .place => |rule| .{ .place = rule },
        .summon => |profile| .{ .summon = profile },
        .morph => |profile| .{ .morph = profile },
        .set_unit => |set| .{ .set_unit = set },
        // `takes_path` and `path_rule` agree (`abilities.flaw`).
        .none => unreachable,
    };
}

fn leaderFor(
    reader: *const Reader,
    board: *const geometry.Board,
    move: Move,
    way: Way,
) Error!Leader {
    return switch (way) {
        .summon, .morph, .set_unit => summon_query.leader(reader, move, way),
        .at_token, .near_token, .near_owner => place_query.setLeader(reader, move, way),
        else => leaderIn(reader, board, move.unit, move.leader, way == .place, move.facing),
    };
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

/// The most the move may go, for the readout beside its ghost: null for an ability whose path
/// has no ordinary reach (PLACE, MORPH) and for a Unit with no Speed.
pub fn reachOf(reader: *const Reader, move: Move) ?u32 {
    if (move.ability) |id| {
        const written = reader.lookup(id);
        if (!written.takes_path) return null;
        return switch (written.path_rule) {
            .move => |distance| std.math.cast(u32, distance),
            .place, .summon, .morph, .set_unit, .none => null,
        };
    }
    if (askedOf(move)) |distance| return distance;
    const inches = characteristics.speed(reader, move.unit) orelse return null;
    return @min(@as(u32, inches) * units_per_inch, limits.distance_query_max);
}

/// The distance the move names, or that its kind fixes; null is the card's Speed.
fn askedOf(move: Move) ?u32 {
    if (move.distance) |distance| return distance;
    return if (move.kind == .close_ranks) close_combat.close_ranks_distance_max else null;
}

/// How the move's end is judged.
pub const Ending = struct {
    rule: movement_rules.EndRule,
    /// The Units the Leading Model must each end Engaged with: the charged ones still standing.
    engaged: []const ids.UnitId = &.{},
    /// A Close Ranks: the enemy Units to end closer to (R-085), and the Models that stay.
    closing: []const ids.UnitId = &.{},
    pinned: []const ids.ModelIndex = &.{},
};

/// Rules 8.8.1: no new Engagement; a Model in Base contact neither moves nor leads.
pub fn closeRanksEnding(reader: *const Reader, leader: *const Leader) Error!Ending {
    const board = leader.obstacles.board;
    const unit = leader.unit.id;
    const engaged = try close_combat.engagedUnits(reader.arena, board, unit);
    return .{
        .rule = .{ .charge = engaged },
        .closing = engaged,
        .pinned = try close_combat.pinnedModels(reader.arena, board, unit, engaged),
    };
}

/// Whether the Unit's Model `index`, leading, may end at `end`, the way there aside.
pub fn endAllowed(
    ending: Ending,
    obstacles: *const geometry.obstacles.Obstacles,
    index: ids.ModelIndex,
    model: Model,
    end: Point,
) bool {
    if (!movement_rules.modelEndpointLegal(obstacles, ending.rule, end)) return false;
    // Engaged with none, a Close Ranks has nothing to close on.
    if (ending.closing.len == 0) return true;
    if (std.mem.findScalar(ids.ModelIndex, ending.pinned, index) != null) return false;
    // R-085: as the Model stands, not as it ends turned.
    const mover = obstacles.faced(model.facing).mover;
    return close_combat.closesIn(obstacles.board, mover, model.position, end, ending.closing);
}

/// The end rule of the way: a PLACE may engage in the Assault Phase, a Charge its targets.
fn endingOf(reader: *const Reader, leader: *const Leader, move: Move, way: Way) Error!Ending {
    if (way == .place) {
        return .{ .rule = try place_query.endRule(reader, leader, move.to, way.place.rule) };
    }
    switch (way) {
        .summon, .morph, .set_unit => {
            const setting: summon_query.Setting = try .init(reader, leader, move, way);
            return .{ .rule = setting.rule() };
        },
        .at_token, .near_token => {
            return .{ .rule = try place_query.engagingRule(reader, leader, move.to) };
        },
        .near_owner => return .{ .rule = .move },
        else => {},
    }
    if (move.kind == .close_ranks) return closeRanksEnding(reader, leader);
    if (move.kind != .charge) return .{ .rule = .move };
    return chargeEnding(reader, leader, move.charge_targets);
}

/// The end rule of a Charge to `targets`: an unknown or friendly Unit is refused, one off the
/// battlefield is dropped, and none left standing may Engage any enemy Unit (Confirm judges).
pub fn chargeEnding(
    reader: *const Reader,
    leader: *const Leader,
    targets: []const ids.UnitId,
) Error!Ending {
    const board = leader.obstacles.board;
    const owner = leader.unit.owner;
    try checkTargets(board, owner, targets);
    var standing: std.ArrayList(ids.UnitId) = .empty;
    for (targets) |target| {
        if (onBoard(board, target)) try standing.append(reader.arena, target);
    }
    if (standing.items.len > 0) {
        return .{ .rule = .{ .charge = standing.items }, .engaged = standing.items };
    }
    // Not known here: every enemy Unit may be Engaged, and Confirm judges the targets.
    var enemies: std.ArrayList(ids.UnitId) = .empty;
    for (board.bodies) |body| {
        if (body.owner == owner) continue;
        if (std.mem.findScalar(ids.UnitId, enemies.items, body.unit) != null) continue;
        try enemies.append(reader.arena, body.unit);
    }
    return .{ .rule = .{ .charge = enemies.items } };
}

/// `obstacles` over a board with no Grass: more ends engage than the way to each, which removes
/// some, will allow. The board lives as long as `arena`.
pub fn withoutGrass(
    arena: Allocator,
    obstacles: *const Obstacles,
) Allocator.Error!*const Obstacles {
    const bare = try arena.create(geometry.Board);
    bare.* = obstacles.board.*;
    for (obstacles.board.battlefield.terrain, 0..) |piece, id| {
        if (piece.kind == .grass) bare.present &= ~geometry.board.terrainBit(@intCast(id));
    }
    const optimistic = try arena.create(Obstacles);
    optimistic.* = obstacles.*;
    optimistic.board = bare;
    return optimistic;
}

fn judge(
    reader: *const Reader,
    leader: *const Leader,
    move: Move,
    way: Way,
    ending: Ending,
) Error!MoveCheck {
    if (!scene.onBattlefield(leader.obstacles.board.battlefield, move.to)) {
        return error.OutsideBattlefield;
    }
    return switch (way) {
        .ordinary => judgeMove(reader, leader, move, askedOf(move), ending),
        .move => |distance| judgeMove(reader, leader, move, @intCast(distance), ending),
        .place => |placed| place_query.judge(reader, leader, move, placed, ending.rule),
        .summon, .morph, .set_unit => summon_query.judge(reader, leader, move, way),
        .at_token, .near_token, .near_owner => {
            return place_query.setJudge(reader, leader, move, way, ending.rule);
        },
        .no_path => .{ .problem = .end_illegal, .path = &.{}, .length = 0 },
    };
}

fn judgeMove(
    reader: *const Reader,
    leader: *const Leader,
    move: Move,
    asked: ?u32,
    ending: Ending,
) Error!MoveCheck {
    const arena = reader.arena;
    const distance = try distanceOf(reader, leader, asked);
    const obstacles = &leader.obstacles;
    if (move.kind == .disengage and try disengageFails(arena, leader, move.to, distance)) {
        return .{ .problem = .disengage_fails, .path = &.{}, .length = 0 };
    }
    var found = if (move.waypoints) |waypoints|
        try drawnPath(arena, leader, waypoints, move.to, distance)
    else
        try shortestPath(arena, leader, move.to, distance);
    const model = leader.unit.models[move.leader];
    if (!endAllowed(ending, obstacles, move.leader, model, move.to)) {
        found.problem = .end_illegal;
    } else if (found.problem == null and ending.engaged.len > 0) {
        if (!movement_rules.chargeEndpointLegal(obstacles, found.path, ending.engaged)) {
            found.problem = .target_not_engaged;
        } else if (try couldTouch(arena, obstacles, found.path, ending.engaged, distance)) {
            found.problem = .not_base_to_base;
        }
    } else if (found.problem == null and ending.closing.len > 0) {
        const kept = try keepsEngagement(arena, obstacles, move.leader, ending, found.path);
        if (!kept) found.problem = .end_illegal;
    }
    return found;
}

/// R-218: the Leading Model ends within Engagement Range only, though some end within `distance`
/// is in Base-to-Base contact with a target.
fn couldTouch(
    arena: Allocator,
    obstacles: *const geometry.obstacles.Obstacles,
    path: []const Point,
    targets: []const ids.UnitId,
    distance: u32,
) Allocator.Error!bool {
    const after = movement_rules.boardAfterPath(obstacles.board, obstacles.mover, path);
    const end = path[path.len - 1];
    if (movement_rules.chargeTier(&after, obstacles.mover, end, targets) == 3) return false;
    return geometry.charge_end.contactReachable(arena, obstacles, path[0], distance, targets);
}

fn goalOf(ending: Ending) geometry.place_followers.Goal {
    if (ending.closing.len > 0) {
        return .{ .close_ranks = .{ .engaged = ending.closing, .pinned = ending.pinned } };
    }
    if (ending.engaged.len > 0) return .{ .charge = ending.engaged };
    return .keep_shape;
}

/// Rules 8.8.1: a Close Ranks may not Disengage, which only its Followers' spots can tell.
fn keepsEngagement(
    arena: Allocator,
    obstacles: *const geometry.obstacles.Obstacles,
    leader: ids.ModelIndex,
    ending: Ending,
    path: []const Point,
) Allocator.Error!bool {
    const placement = geometry.place_followers.placeFollowers(
        arena,
        obstacles,
        ending.rule,
        goalOf(ending),
        leader,
        path,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // Only a Deploy is refused.
        error.DeployRefused => unreachable,
    };
    return placement.engagement_kept;
}

/// Staying where it is, Engaged, with no legal end within `distance`: as `disengage` judges it.
fn disengageFails(
    arena: Allocator,
    leader: *const Leader,
    to: Point,
    distance: u32,
) Error!bool {
    if (!std.meta.eql(to, leader.start)) return false;
    if (movement_rules.moveEndpointLegal(&leader.obstacles, to)) return false;
    return !try movement_action.hasLegalEnd(arena, &leader.obstacles, leader.start, distance);
}

/// Each target is named once, and is not the mover's own: one off the battlefield is dropped.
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
            if (body.unit == target and body.owner == owner) return error.InvalidChargeTarget;
        }
    }
}

fn onBoard(board: *const geometry.Board, unit: ids.UnitId) bool {
    for (board.bodies) |body| {
        if (body.unit == unit) return true;
    }
    return false;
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

/// `ending.engaged` and `ending.closing` need the way there too, which is asked of the ends
/// nearest `to` first.
fn nearestLegalEnd(
    arena: Allocator,
    leader: *const Leader,
    index: ids.ModelIndex,
    ending: Ending,
    to: Point,
    distance: u32,
) Error!?Point {
    const span: i32 = @intCast(@min(distance, snap_distance_max));
    const obstacles = &leader.obstacles;
    const budget: u32 = @intCast(span);
    const found = geometry.reach.reachFrom(arena, obstacles, leader.start, budget) catch |err|
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.TooComplex => return null,
        };
    const map = obstacles.board.battlefield;
    const optimistic = try withoutGrass(arena, obstacles);
    const needs_way = ending.engaged.len > 0 or ending.closing.len > 0;
    var best: ?Point = null;
    var engaging: std.ArrayList(Point) = .empty;
    var y = gridFirst(leader.start.y - span);
    while (y <= @min(map.height, leader.start.y + span)) : (y += snap_step) {
        var x = gridFirst(leader.start.x - span);
        while (x <= @min(map.width, leader.start.x + span)) : (x += snap_step) {
            const end: Point = .{ .x = x, .y = y };
            // Ties keep the first: the smaller y, then x.
            if (!needs_way) {
                if (best) |nearest| if (!nearer(to, end, nearest)) continue;
            }
            if (!geometry.reach.reachable(&found, end)) continue;
            if (!endAllowed(ending, obstacles, index, leader.unit.models[index], end)) continue;
            if (!needs_way) {
                best = end;
            } else if (ending.closing.len > 0 or
                movement_rules.chargeEndpointLegal(optimistic, &.{end}, ending.engaged))
            {
                try engaging.append(arena, end);
            }
        }
    }
    if (!needs_way) return best;
    std.mem.sort(Point, engaging.items, to, nearer);
    if (ending.closing.len > 0) {
        return firstKeeping(arena, &found, obstacles, index, ending, engaging.items);
    }
    // R-218: an end in Base-to-Base contact comes before any within Engagement Range only.
    var touching: std.ArrayList(Point) = .empty;
    var near_only: std.ArrayList(Point) = .empty;
    for (engaging.items) |end| {
        const mover = obstacles.mover;
        const tier = movement_rules.chargeTier(optimistic.board, mover, end, ending.engaged);
        try (if (tier == 3) touching else near_only).append(arena, end);
    }
    const contact = try firstCharging(arena, &found, obstacles, touching.items, ending.engaged);
    if (contact) |end| return end;
    return firstCharging(arena, &found, obstacles, near_only.items, ending.engaged);
}

/// `snappedEnd` for a PLACE: the Model is set, not moved, so no way to it is asked for.
fn nearestPlaced(reader: *const Reader, leader: *const Leader, move: Move, way: Way) Error!?Point {
    const span = std.math.clamp(way.place.distance, 0, snap_distance_max);
    const map = leader.obstacles.board.battlefield;
    var ends: std.ArrayList(Point) = .empty;
    var y = gridFirst(leader.start.y - span);
    while (y <= @min(map.height, leader.start.y + span)) : (y += snap_step) {
        var x = gridFirst(leader.start.x - span);
        while (x <= @min(map.width, leader.start.x + span)) : (x += snap_step) {
            const end: Point = .{ .x = x, .y = y };
            const away = geometry.int_math.distanceSquared(leader.start, end);
            if (away <= @as(u64, @intCast(span)) * @as(u64, @intCast(span))) {
                try ends.append(reader.arena, end);
            }
        }
    }
    std.mem.sort(Point, ends.items, move.to, nearer);
    // ponytail: the nearest `place_tries_max` ends only, each judged as the move is.
    for (ends.items[0..@min(ends.items.len, place_tries_max)]) |end| {
        var tried = move;
        tried.to = end;
        if (try placeable(reader, leader, tried, way)) return end;
    }
    return null;
}

/// Whether the Leading Model may end at `move.to`.
pub fn placeable(reader: *const Reader, leader: *const Leader, move: Move, way: Way) Error!bool {
    const ending = try endingOf(reader, leader, move, way);
    const check = try judge(reader, leader, move, way, ending);
    return check.problem == null;
}

/// The first of `ends` a Charge may end on by the way there.
fn firstCharging(
    arena: Allocator,
    reach: *const geometry.reach.Reach,
    obstacles: *const geometry.obstacles.Obstacles,
    ends: []const Point,
    targets: []const ids.UnitId,
) Allocator.Error!?Point {
    // ponytail: the nearest `charge_tries_max` ends only; a way each is what costs.
    for (ends[0..@min(ends.len, charge_tries_max)]) |end| {
        const path = try geometry.reach.reachPath(arena, reach, end) orelse continue;
        if (movement_rules.chargeEndpointLegal(obstacles, path.points, targets)) return end;
    }
    return null;
}

/// The first of `ends` a Close Ranks may end on, its Followers keeping every Engagement.
fn firstKeeping(
    arena: Allocator,
    reach: *const geometry.reach.Reach,
    obstacles: *const geometry.obstacles.Obstacles,
    index: ids.ModelIndex,
    ending: Ending,
    ends: []const Point,
) Allocator.Error!?Point {
    // ponytail: the nearest `place_tries_max` ends only; placing the Followers is what costs.
    for (ends[0..@min(ends.len, place_tries_max)]) |end| {
        const path = try geometry.reach.reachPath(arena, reach, end) orelse continue;
        if (try keepsEngagement(arena, obstacles, index, ending, path.points)) return end;
    }
    return null;
}

/// The first multiple of the step at or after `low`, and on the battlefield.
fn gridFirst(low: i32) i32 {
    return @divFloor(@max(0, low) + snap_step - 1, snap_step) * snap_step;
}

fn nearer(to: Point, a: Point, b: Point) bool {
    const first = geometry.int_math.distanceSquared(to, a);
    const second = geometry.int_math.distanceSquared(to, b);
    if (first != second) return first < second;
    if (a.y != b.y) return a.y < b.y;
    return a.x < b.x;
}

test "a Charge's snap gives up after its nearest ends" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const base: geometry.Base = .{ .circle = .{ .radius = 63 } };
    var units = [_]Unit{
        .{
            .id = 1,
            .owner = 0,
            .profile = .marine,
            .deployed = true,
            .models = &.{.{ .position = .{ .x = 500, .y = 500 }, .base = base, .damage = 0 }},
        },
        .{
            .id = 2,
            .owner = 1,
            .profile = .marine,
            .deployed = true,
            .models = &.{.{ .position = .{ .x = 1500, .y = 500 }, .base = base, .damage = 0 }},
        },
    };
    const view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .assault,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &units,
        .decisions = &.{},
    };
    var scratch: Scratch = .{ .arena = arena.allocator() };
    const board = try scratch.boardOf(&view);
    const reader: Reader = .{ .view = &view, .arena = arena.allocator(), .scratch = &scratch };
    const leader = try leadingModel(&reader, board, 1, 0, null);
    const found =
        try geometry.reach.reachFrom(arena.allocator(), &leader.obstacles, leader.start, 1200);
    const engaging: Point = .{ .x = 1350, .y = 500 };
    var ends: [charge_tries_max + 1]Point = @splat(leader.start);
    ends[charge_tries_max] = engaging;
    const obstacles = &leader.obstacles;
    const past = try firstCharging(arena.allocator(), &found, obstacles, &ends, &.{2});
    try std.testing.expectEqual(null, past);
    const last = try firstCharging(arena.allocator(), &found, obstacles, ends[1..], &.{2});
    try std.testing.expectEqual(engaging, last.?);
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
