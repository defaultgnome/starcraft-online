//! The grid of cells (multiples of the grid step) that Charge ends and Follower spots are judged
//! on (R-218).

const std = @import("std");
const limits = @import("limits.zig");
const obstacle_types = @import("obstacles.zig");
const shapes = @import("shapes.zig");
const Circle = shapes.Circle;
const Mover = obstacle_types.Mover;
const Point = shapes.Point;

/// The spacing of the grid's cells, in 1/100 inch.
pub const step_hundredths = limits.grid_step_hundredths;

/// The first multiple of the grid step at or after `low`, and not before the edge.
pub fn firstCell(low: i32) i32 {
    return @divFloor(@max(0, low) + step_hundredths - 1, step_hundredths) * step_hundredths;
}

/// The half-width of the box round the Leading Model that holds every cell a Model of `mover`
/// could stand at Wholly Within the Coherency distance of it.
pub fn coherencySpan(mover: Mover, leader: Circle) i32 {
    return mover.coherency_distance + mover.reach() + leader.reach();
}

/// The cells of the grid in the box of half-width `span` round a centre, row by row.
pub const Cells = struct {
    x_first: i32,
    x_last: i32,
    y_last: i32,
    next_x: i32,
    next_y: i32,

    pub fn init(centre: Point, span: i32) Cells {
        const x_first = firstCell(centre.x - span);
        return .{
            .x_first = x_first,
            .x_last = centre.x + span,
            .y_last = centre.y + span,
            .next_x = x_first,
            .next_y = firstCell(centre.y - span),
        };
    }

    pub fn next(cells: *Cells) ?Point {
        if (cells.next_x > cells.x_last) {
            cells.next_x = cells.x_first;
            cells.next_y += step_hundredths;
        }
        if (cells.next_y > cells.y_last) return null;
        const found: Point = .{ .x = cells.next_x, .y = cells.next_y };
        cells.next_x += step_hundredths;
        return found;
    }
};

test "Cells walks the grid cells of the box, never before the edge" {
    var cells: Cells = .init(.{ .x = 30, .y = 10 }, 30);
    var count: u32 = 0;
    while (cells.next()) |cell| : (count += 1) {
        try std.testing.expect(cell.x >= 0 and cell.y >= 0);
        try std.testing.expectEqual(0, @mod(cell.x, step_hundredths));
        try std.testing.expect(cell.x <= 60 and cell.y <= 40);
    }
    // x: 0, 25, 50 (3); y: 0, 25 (2).
    try std.testing.expectEqual(6, count);
}
