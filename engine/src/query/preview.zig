//! One answer for a drag of the Leading Model: the move's check, where the rest of the Unit
//! goes, and whether the Followers the player put down by hand are legal (R-081).

const std = @import("std");
const Allocator = std.mem.Allocator;
const followers_action = @import("../actions/followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const deploy_reach = @import("deploy_reach.zig");
const moving = @import("movement.zig");
const summon_query = @import("summon.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const scene = @import("scene.zig");
const Scratch = @import("Scratch.zig");
const Deploying = deploy_reach.Deploying;
const movement_rules = geometry.movement_rules;
const Spot = geometry.place_followers.Spot;
const Point = geometry.Point;
const Circle = geometry.Circle;
const Held = geometry.place_followers.Held;

/// A Model the player put down by hand (R-001).
pub const HandPlaced = struct {
    model: ids.ModelIndex,
    at: Point,
    /// The way it ends facing (R-192); null: its spot's, the Leading Model's end facing.
    facing: ?geometry.Facing = null,
};

pub const MovePreview = struct {
    check: moving.MoveCheck,
    /// Where the Unit's other Models go; empty unless `check.problem` is null.
    spots: []const Spot,
    /// The hand placement's check: null unless `placed` is not empty and covers every Model
    /// with no spot.
    followers_check: ?moving.FollowersCheck,
    /// The most the move may go (Speed, or the Charge roll), null if unknown.
    reach: ?u32,
    /// The end used in place of an illegal `move.to` (`moving.snappedEnd`): the rest of the
    /// preview is of the move there. Null when `move.to` is as asked.
    snapped: ?Point,
    /// The Base of the Unit the move's ability summons at its end, which is what goes there; null
    /// where the Leading Model goes there itself.
    summoned: ?geometry.Base,
};

/// `checkMove` (an illegal end snapped to the nearest legal one), then `placeFollowers` for a
/// legal move, then `checkFollowers` once `placed` is not empty and covers every Model left with
/// no spot, on one judging of the move. A Model in `placed` goes there instead of its spot.
pub fn previewMove(
    arena: Allocator,
    view: *const GameView,
    move: moving.Move,
    placed: []const HandPlaced,
    deploy: ?Deploying,
) moving.Error!MovePreview {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const snap = try judgedSnapped(&reader, move, deploy);
    const found = snap.found;
    try scratch.check();
    const check = found.check;
    const reach = if (deploy) |deploying|
        deploy_reach.reachOf(&reader, move.unit, deploying)
    else
        moving.reachOf(&reader, move);
    const refused: MovePreview = .{
        .check = check,
        .spots = &.{},
        .followers_check = null,
        .reach = reach,
        .snapped = snap.snapped,
        .summoned = summoned(&reader, move, deploy),
    };
    const legal = found.legal orelse return refused;
    const spots = try moving.followersOf(arena, &legal, move, check.path);
    var preview: MovePreview = refused;
    preview.spots = spots;
    if (!covered(spots, placed)) return preview;
    const manual = try arena.alloc(Point, spots.len);
    const facings = try arena.alloc(geometry.Facing, spots.len);
    for (spots, manual, facings) |spot, *at, *facing| {
        const hand = handOf(placed, spot.model);
        // `covered` holds, so a spot with no place was placed by hand.
        at.* = if (hand) |by_hand| by_hand.at else spot.at.?;
        facing.* = if (hand) |by_hand| by_hand.facing orelse spot.facing else spot.facing;
    }
    const followers_check =
        try moving.followersCheckOf(arena, &legal, move, check.path, manual, facings);
    preview.followers_check = followers_check;
    return preview;
}

const Snap = struct {
    found: moving.Judged,
    snapped: ?Point = null,
};

fn summoned(reader: *const Reader, move: moving.Move, deploy: ?Deploying) ?geometry.Base {
    if (deploy != null) return null;
    return summon_query.baseOf(reader, move.ability orelse return null);
}

/// The move judged, or judged again at the legal end it snaps to. A Deploy is judged as asked:
/// its spots come from `deployReach`.
fn judgedSnapped(reader: *const Reader, move: moving.Move, deploy: ?Deploying) moving.Error!Snap {
    if (deploy) |deploying| return .{ .found = try deploy_reach.judged(reader, move, deploying) };
    const asked = try moving.judged(reader, move);
    const problem = asked.check.problem orelse return .{ .found = asked };
    const end = try moving.snappedEnd(reader, move, problem) orelse return .{ .found = asked };
    var there = move;
    there.to = end;
    const found = try moving.judged(reader, there);
    if (found.legal == null) return .{ .found = asked };
    return .{ .found = found, .snapped = end };
}

pub const AutoCoherency = struct {
    spots: []const Spot,
    /// Every Follower has a spot In Coherency.
    in_coherency: bool,
};

/// "Auto coherency" (#79) for a legal move: each Model of `placed` that is at a legal end, clear
/// of those before it and In Coherency stays; the other Followers are set around them.
pub fn autoCoherency(
    arena: Allocator,
    view: *const GameView,
    move: moving.Move,
    placed: []const HandPlaced,
    deploy: ?Deploying,
) moving.Error!AutoCoherency {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = if (deploy) |deploying|
        try deploy_reach.judged(&reader, move, deploying)
    else
        try moving.judged(&reader, move);
    try scratch.check();
    const legal = found.legal orelse return error.IllegalMove;
    const path = found.check.path;
    const held = try heldModels(arena, &legal, move, path, placed);
    const placement = geometry.place_followers.placeFollowersHolding(
        arena,
        &legal.leader.obstacles,
        legal.rule,
        .keep_shape,
        move.leader,
        path,
        held,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // A Deploy with no room: the player sets the Followers by hand.
        error.DeployRefused => return .{
            .spots = try moving.unplaced(arena, legal.leader.unit.models.len, move.leader),
            .in_coherency = false,
        },
    };
    return .{ .spots = placement.spots, .in_coherency = placement.inCoherency() };
}

/// The Followers of `placed` that stay where they are.
fn heldModels(
    arena: Allocator,
    legal: *const moving.Judged.Legal,
    move: moving.Move,
    path: []const Point,
    placed: []const HandPlaced,
) moving.Error![]const Held {
    const obstacles = &legal.leader.obstacles;
    // The Leading Model first, then each Model that may stand where it is put.
    var circles: std.ArrayList(Circle) = .empty;
    var standing: std.ArrayList(Held) = .empty;
    try circles.append(arena, obstacles.mover.at(path[path.len - 1]));
    for (legal.leader.unit.models, 0..) |_, index| {
        if (index == move.leader) continue;
        const hand = handOf(placed, @intCast(index)) orelse continue;
        if (!scene.onBattlefield(obstacles.board.battlefield, hand.at)) continue;
        const own = obstacles.faced(hand.facing);
        if (!movement_rules.followerEndpointLegal(&own, legal.rule, hand.at)) continue;
        const circle = own.mover.at(hand.at);
        if (overlapsAny(circles.items, circle)) continue;
        try circles.append(arena, circle);
        const facing = own.mover.facing;
        try standing.append(arena, .{ .model = hand.model, .at = hand.at, .facing = facing });
    }
    const request: followers_action.Request = .{ .path = path, .rule = legal.rule };
    const linked =
        try followers_action.linkedModels(arena, obstacles, request, circles.items, 0);
    var held: std.ArrayList(Held) = .empty;
    for (standing.items, 1..) |one, index| {
        if (linked.isSet(index)) try held.append(arena, one);
    }
    return held.items;
}

pub fn overlapsAny(circles: []const Circle, circle: Circle) bool {
    for (circles) |other| {
        if (geometry.circlesOverlap(circle, other)) return true;
    }
    return false;
}

/// Something was placed by hand, and every Model with no spot is among it.
fn covered(spots: []const Spot, placed: []const HandPlaced) bool {
    for (spots) |spot| {
        if (spot.at == null and handOf(placed, spot.model) == null) return false;
    }
    return placed.len > 0;
}

pub fn handOf(placed: []const HandPlaced, model: ids.ModelIndex) ?HandPlaced {
    for (placed) |hand| {
        if (hand.model == model) return hand;
    }
    return null;
}

test "covered: something is placed, and every lost Model is among it" {
    const spots = [_]Spot{
        .{ .model = 1, .at = .{ .x = 2, .y = 2 }, .in_coherency = true },
        .{ .model = 2, .at = null, .in_coherency = false },
    };
    const lost_placed = [_]HandPlaced{.{ .model = 2, .at = .{ .x = 9, .y = 9 } }};
    const other_placed = [_]HandPlaced{.{ .model = 1, .at = .{ .x = 5, .y = 5 } }};
    try std.testing.expect(covered(&spots, &lost_placed));
    try std.testing.expect(!covered(&spots, &other_placed));
    try std.testing.expect(!covered(&spots, &.{}));
    // A hand placement of a Model the engine could place.
    try std.testing.expect(covered(spots[0..1], &other_placed));
    try std.testing.expect(!covered(spots[0..1], &.{}));
}
