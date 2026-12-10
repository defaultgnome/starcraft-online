//! One answer for a drag of the Leading Model: the move's check, where the rest of the Unit
//! goes, and whether the Followers the player put down by hand are legal (R-081).

const std = @import("std");
const Allocator = std.mem.Allocator;
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const moving = @import("movement.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");
const Spot = geometry.place_followers.Spot;
const Point = geometry.Point;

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
};

/// `checkMove`, then `placeFollowers` for a legal move, then `checkFollowers` once `placed` is
/// not empty and covers every Model left with no spot, on one judging of the move. A Model in
/// `placed` goes there
/// instead of its spot.
pub fn previewMove(
    arena: Allocator,
    view: *const GameView,
    move: moving.Move,
    placed: []const HandPlaced,
) moving.Error!MovePreview {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = try moving.judged(&reader, move);
    try scratch.check();
    const check = found.check;
    const reach = moving.reachOf(&reader, move);
    const refused: MovePreview = .{
        .check = check,
        .spots = &.{},
        .followers_check = null,
        .reach = reach,
    };
    const legal = found.legal orelse return refused;
    const spots = try moving.followersOf(arena, &legal, move, check.path);
    const preview: MovePreview = .{
        .check = check,
        .spots = spots,
        .followers_check = null,
        .reach = reach,
    };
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
    return .{ .check = check, .spots = spots, .followers_check = followers_check, .reach = reach };
}

/// Something was placed by hand, and every Model with no spot is among it.
fn covered(spots: []const Spot, placed: []const HandPlaced) bool {
    for (spots) |spot| {
        if (spot.at == null and handOf(placed, spot.model) == null) return false;
    }
    return placed.len > 0;
}

fn handOf(placed: []const HandPlaced, model: ids.ModelIndex) ?HandPlaced {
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
