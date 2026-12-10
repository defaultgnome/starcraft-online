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
};

pub const MovePreview = struct {
    check: moving.MoveCheck,
    /// Where the Unit's other Models go; empty unless `check.problem` is null.
    spots: []const Spot,
    /// The hand placement's check: null unless every Model with no spot was placed by hand.
    followers_check: ?moving.FollowersCheck,
};

/// `checkMove`, then `placeFollowers` for a legal move, then `checkFollowers` once `placed`
/// covers every Model left with no spot, on one judging of the move. A Model in `placed` goes
/// there instead of its spot.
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
    const refused: MovePreview = .{ .check = check, .spots = &.{}, .followers_check = null };
    const legal = found.legal orelse return refused;
    const spots = try moving.followersOf(arena, &legal, move, check.path);
    const preview: MovePreview = .{ .check = check, .spots = spots, .followers_check = null };
    if (!covered(spots, placed)) return preview;
    const manual = try arena.alloc(Point, spots.len);
    for (spots, manual) |spot, *at| {
        // `covered` holds, so a spot with no place was placed by hand.
        at.* = placedAt(placed, spot.model) orelse spot.at.?;
    }
    const followers_check = try moving.followersCheckOf(arena, &legal, move, check.path, manual);
    return .{ .check = check, .spots = spots, .followers_check = followers_check };
}

/// Some Model has no spot, and every such Model was placed by hand.
fn covered(spots: []const Spot, placed: []const HandPlaced) bool {
    var lost: u32 = 0;
    for (spots) |spot| {
        if (spot.at != null) continue;
        lost += 1;
        if (placedAt(placed, spot.model) == null) return false;
    }
    return lost > 0;
}

fn placedAt(placed: []const HandPlaced, model: ids.ModelIndex) ?Point {
    for (placed) |hand| {
        if (hand.model == model) return hand.at;
    }
    return null;
}

test "covered: some Model is lost, and every lost Model is placed" {
    const spots = [_]Spot{
        .{ .model = 1, .at = .{ .x = 2, .y = 2 }, .in_coherency = true },
        .{ .model = 2, .at = null, .in_coherency = false },
    };
    const lost_placed = [_]HandPlaced{.{ .model = 2, .at = .{ .x = 9, .y = 9 } }};
    const other_placed = [_]HandPlaced{.{ .model = 1, .at = .{ .x = 5, .y = 5 } }};
    try std.testing.expect(covered(&spots, &lost_placed));
    try std.testing.expect(!covered(&spots, &other_placed));
    try std.testing.expect(!covered(&spots, &.{}));
    try std.testing.expect(!covered(spots[0..1], &other_placed));
}
