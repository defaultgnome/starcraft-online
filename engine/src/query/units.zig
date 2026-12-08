//! Questions about two Units: who sees whom, and how far apart they are.

const std = @import("std");
const Allocator = std.mem.Allocator;
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const scene = @import("scene.zig");
const Scratch = @import("Scratch.zig");

/// For each Model of `observer`, by index, the indices of the Models of `target` it has line of
/// sight to. Range and weapons are not considered.
pub fn visibleModels(
    arena: Allocator,
    view: *const GameView,
    observer: ids.UnitId,
    target: ids.UnitId,
) scene.Error![]const []const ids.ModelIndex {
    var scratch: Scratch = .{ .arena = arena };
    const board = try scratch.boardOf(view);
    const from = try scene.deployedUnit(view, observer);
    const to = try scene.deployedUnit(view, target);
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

pub const Measure = struct {
    /// Between the closest Bases' edges, in 1/100 inch rounded down.
    distance: u32,
    /// The closest Model of each Unit: an index into its models.
    model_a: ids.ModelIndex,
    model_b: ids.ModelIndex,
    /// The two Units are Engaged.
    engaged: bool,
};

pub fn measure(
    arena: Allocator,
    view: *const GameView,
    a: ids.UnitId,
    b: ids.UnitId,
) scene.Error!Measure {
    var scratch: Scratch = .{ .arena = arena };
    const board = try scratch.boardOf(view);
    const first = try scene.deployedUnit(view, a);
    const second = try scene.deployedUnit(view, b);
    var closest: Measure = .{
        .distance = std.math.maxInt(u32),
        .model_a = 0,
        .model_b = 0,
        .engaged = geometry.engagement.unitsEngaged(board, a, b),
    };
    for (0..first.models.len) |i| {
        const from = scene.bodyOf(view.rules_version, first, @intCast(i)).circle;
        for (0..second.models.len) |j| {
            const to = scene.bodyOf(view.rules_version, second, @intCast(j)).circle;
            const distance = geometry.edgeDistanceFloor(from, to);
            if (distance >= closest.distance) continue;
            closest.distance = distance;
            closest.model_a = @intCast(i);
            closest.model_b = @intCast(j);
        }
    }
    return closest;
}
