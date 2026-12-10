//! Move shading: every cell of a grid the Leading Model may end in.

const std = @import("std");
const Allocator = std.mem.Allocator;
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const scene = @import("scene.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");
const movement = @import("movement.zig");
const Point = geometry.Point;

/// The spacing of the cells, in 1/100 inch. Deliberately its own number: it sets how fine the
/// preview is, not the grid the rules search for a legal spot (`limits.grid_step_hundredths`).
const cell_step = 25;
/// Soft limit, in 1/100 inch: the furthest move that is shaded, which keeps the cells and the
/// time they take within reason.
const shading_distance_max = 3000;

pub const Reach = struct {
    unit: ids.UnitId,
    /// The Leading Model: an index into the Unit's models.
    leader: ids.ModelIndex,
    /// How far it may go, at most 3000 (1/100 inch); null is the card's Speed.
    distance: ?u32 = null,
    /// Which way the Leading Model ends facing; null keeps its facing (R-192).
    facing: ?geometry.Facing = null,
};

pub const Shading = struct {
    /// The centre of the first cell; the others are `step` apart.
    first: Point,
    step: u32,
    columns: u32,
    rows: u32,
    /// Row by row, one character a cell: '#' the Leading Model may end its move with its centre
    /// there, '.' it may not.
    cells: []const u8,
};

/// For Move, Run and Disengage.
pub fn moveReach(arena: Allocator, view: *const GameView, reach: Reach) movement.Error!Shading {
    var scratch: Scratch = .{ .arena = arena };
    const board = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const model = reach.leader;
    const leader = try movement.leadingModel(&reader, board, reach.unit, model, reach.facing);
    const distance = try movement.distanceOf(&reader, &leader, reach.distance);
    try scratch.check();
    if (distance > shading_distance_max) return error.DistanceTooLong;
    const found = try geometry.reach.reachFrom(arena, &leader.obstacles, leader.start, distance);
    const span: i32 = @intCast(distance);
    const x = axis(leader.start.x, span, board.battlefield.width);
    const y = axis(leader.start.y, span, board.battlefield.height);
    const cells = try arena.alloc(u8, x.count * y.count);
    for (cells, 0..) |*cell, index| {
        const end: Point = .{
            .x = x.first + @as(i32, @intCast(index % x.count)) * cell_step,
            .y = y.first + @as(i32, @intCast(index / x.count)) * cell_step,
        };
        // The reach first: its straight-line check turns a cell out of range down at once.
        const legal = geometry.reach.reachable(&found, end) and
            geometry.movement_rules.moveEndpointLegal(&leader.obstacles, end);
        cell.* = if (legal) '#' else '.';
    }
    return .{
        .first = .{ .x = x.first, .y = y.first },
        .step = cell_step,
        .columns = @intCast(x.count),
        .rows = @intCast(y.count),
        .cells = cells,
    };
}

const Axis = struct { first: i32, count: usize };

/// The multiples of the step within `span` of `start` and on the battlefield.
fn axis(start: i32, span: i32, side: i32) Axis {
    const low = @max(0, start - span);
    const high = @min(side, start + span);
    const first = @divFloor(low + cell_step - 1, cell_step);
    const last = @divFloor(high, cell_step);
    return .{ .first = first * cell_step, .count = @intCast(@max(0, last - first + 1)) };
}
