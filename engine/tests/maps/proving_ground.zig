//! A hand-made map with one of each thing the geometry handles. The official layouts are only
//! diagrams, which the rules extraction lost.

const engine = @import("engine");
const Terrain = engine.geometry.Terrain;
const Point = engine.geometry.Point;

pub const battlefield: engine.Battlefield = .{
    .width = 5400,
    .height = 3600,
    .terrain = &.{
        // 0: a low wall.
        .{ .footprint = &rectangle(800, 600, 1400, 650), .size = 1, .kind = .wall },
        // 1, 2: an L-shaped wall split into two convex parts (R-023).
        .{
            .footprint = &rectangle(1800, 400, 1850, 1200),
            .size = 2,
            .kind = .wall,
            .group = 1,
        },
        .{
            .footprint = &rectangle(1850, 1150, 2400, 1200),
            .size = 2,
            .kind = .wall,
            .group = 1,
        },
        // 3: grass.
        .{ .footprint = &rectangle(2600, 2400, 3200, 2800), .size = 2, .kind = .grass },
        // 4: HIGH GROUND, with a ladder on its left edge and the ramp's top on its bottom edge.
        .{
            .footprint = &rectangle(3400, 600, 4600, 1600),
            .size = 3,
            .kind = .platform,
            .access_points = &.{
                .{ .a = .{ .x = 3400, .y = 900 }, .b = .{ .x = 3400, .y = 1100 } },
                .{ .a = .{ .x = 3800, .y = 1600 }, .b = .{ .x = 4200, .y = 1600 } },
            },
        },
        // 5: the ramp up to it.
        .{
            .footprint = &rectangle(3800, 1600, 4200, 2200),
            .size = 1,
            .kind = .ramp,
            .access_points = &.{
                .{ .a = .{ .x = 3800, .y = 1600 }, .b = .{ .x = 4200, .y = 1600 } },
                .{ .a = .{ .x = 3800, .y = 2200 }, .b = .{ .x = 4200, .y = 2200 } },
            },
        },
        // 6: a wall on the HIGH GROUND.
        .{ .footprint = &rectangle(4000, 800, 4050, 1300), .size = 2, .kind = .wall, .on = 4 },
        // 7: a MID platform.
        .{
            .footprint = &rectangle(800, 2200, 1600, 2800),
            .size = 1,
            .kind = .platform,
            .access_points = &.{
                .{ .a = .{ .x = 1600, .y = 2400 }, .b = .{ .x = 1600, .y = 2600 } },
            },
        },
        // 8: IMPASSABLE.
        .{ .footprint = &rectangle(2500, 1600, 2900, 2000), .size = 3, .kind = .platform },
    },
};

/// Positive winding.
fn rectangle(x0: i32, y0: i32, x1: i32, y1: i32) [4]Point {
    return .{
        .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 },
        .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 },
    };
}
