//! Read-only questions about a view, shared by the browser (wasm) and the server.

const std = @import("std");
const ids = @import("ids.zig");
const action = @import("action.zig");
const GameView = @import("game_view.zig").GameView;
const moving = @import("query/movement.zig");
const shading = @import("query/shading.zig");
const units = @import("query/units.zig");

pub const Error = moving.Error;
pub const Move = moving.Move;
pub const MoveCheck = moving.MoveCheck;
pub const checkMove = moving.checkMove;
pub const placeFollowers = moving.placeFollowers;
pub const Follower = @import("geometry/place_followers.zig").Spot;
pub const Reach = shading.Reach;
pub const Shading = shading.Shading;
pub const moveReach = shading.moveReach;
pub const Measure = units.Measure;
pub const measure = units.measure;
pub const visibleModels = units.visibleModels;

/// Actions `unit_id` may take now: none unless its owner is the one activating.
pub fn legalActions(view: *const GameView, unit_id: ids.UnitId) []const action.ActionKind {
    const unit = view.findUnit(unit_id) orelse return &.{};
    const top = view.decisionTop() orelse return &.{};
    switch (top) {
        .activation => |activation| if (activation.player != unit.owner) return &.{},
        .reaction_window, .choice, .draft_pick => return &.{},
        .unit_turn, .charge_move, .casualties => return &.{},
    }
    return action.actionsInPhase(view.phase);
}

test "legalActions follows the activating player and the phase" {
    const view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{
            .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
            .{ .id = 2, .owner = 1, .profile = .marauder, .deployed = false, .models = &.{} },
        },
        .decisions = &.{.{ .activation = .{ .player = 0 } }},
    };
    const movement = action.actionsInPhase(.movement);
    try std.testing.expectEqualSlices(action.ActionKind, movement, legalActions(&view, 1));
    try std.testing.expectEqual(@as(usize, 0), legalActions(&view, 2).len);
    try std.testing.expectEqual(@as(usize, 0), legalActions(&view, 99).len);
}
