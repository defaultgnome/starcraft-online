//! What one Unit sees of every other Unit on the battlefield, on one Board.

const std = @import("std");
const Allocator = std.mem.Allocator;
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const Unit = @import("../unit.zig").Unit;
const scene = @import("scene.zig");
const Scratch = @import("Scratch.zig");

pub const Sight = struct {
    unit: ids.UnitId,
    /// `seen[i]`: the Models of `unit` that Model i of the observer sees.
    seen: []const []const ids.ModelIndex,
};

/// `units.visibleModels` from `observer` to each other Unit on the battlefield, in view order.
/// With no other Unit there it asks nothing, so it answers with none.
pub fn visibleModelsAll(
    arena: Allocator,
    view: *const GameView,
    observer: ids.UnitId,
) scene.Error![]const Sight {
    var targets: std.ArrayList(Sight) = .empty;
    for (view.units) |*unit| {
        if (unit.id == observer or !unit.onBattlefield()) continue;
        try targets.append(arena, .{ .unit = unit.id, .seen = &.{} });
    }
    if (targets.items.len == 0) return &.{};
    var scratch: Scratch = .{ .arena = arena };
    const board = try scratch.boardOf(view);
    const from = try scene.deployedUnit(view, observer);
    for (targets.items) |*target| {
        const to = try scene.deployedUnit(view, target.unit);
        target.seen = try seenOf(arena, board, view, from, to);
    }
    return targets.items;
}

/// What each Model of `from` sees of `to`'s Models: `seen[i]` for Model i of `from`.
pub fn seenOf(
    arena: Allocator,
    board: *const geometry.Board,
    view: *const GameView,
    from: *const Unit,
    to: *const Unit,
) Allocator.Error![]const []const ids.ModelIndex {
    const seen = try arena.alloc([]const ids.ModelIndex, from.models.len);
    for (seen, 0..) |*row, index| {
        const eye = scene.bodyOf(view.rules_version, from, @intCast(index)).viewpoint();
        var found: std.ArrayList(ids.ModelIndex) = .empty;
        for (0..to.models.len) |other| {
            const model: ids.ModelIndex = @intCast(other);
            const there = scene.bodyOf(view.rules_version, to, model).viewpoint();
            if (geometry.line_of_sight.visible(board, eye, there)) try found.append(arena, model);
        }
        row.* = found.items;
    }
    return seen;
}
