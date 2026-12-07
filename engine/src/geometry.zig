//! Rules geometry primitives (ARCHITECTURE §6.7, ADR-0008). Every coordinate and length is an
//! `i32` in 1/100 inch; nothing here uses floats.

const std = @import("std");
const assert = std.debug.assert;
const TerrainId = @import("ids.zig").TerrainId;

/// Hard limit, 1/100 inch: about 85 feet, far beyond any table. Keeps squared distances and
/// cross products inside `i64`.
pub const coordinate_abs_max: i32 = 1 << 20;

pub const Point = struct {
    x: i32,
    y: i32,
};

pub const Segment = struct {
    a: Point,
    b: Point,
};

pub const Base = union(enum) {
    circle: Circle,

    pub const Circle = struct {
        radius: i32,
    };
};

pub const Terrain = struct {
    /// Convex polygon, vertices in order.
    footprint: []const Point,
    size: u8,
    kind: Kind,
    /// Stacked on another piece: Effective Size adds the parent's.
    on: ?TerrainId = null,
    /// Where elevation changes. A platform without any is IMPASSABLE.
    access_points: []const Segment = &.{},

    pub const Kind = enum { wall, platform, ramp, grass };
};

/// Load check for terrain footprints: strictly convex and simple (winds exactly once).
pub fn isConvex(footprint: []const Point) bool {
    if (footprint.len < 3) return false;
    var turn_sign: i64 = 0;
    var x_direction: i64 = 0;
    var x_direction_flips: u32 = 0;
    for (footprint, 0..) |a, index| {
        const b = footprint[(index + 1) % footprint.len];
        const c = footprint[(index + 2) % footprint.len];
        const turn = std.math.sign(cross(a, b, c));
        if (turn == 0) return false;
        if (turn_sign == 0) turn_sign = turn;
        if (turn != turn_sign) return false;
        const step = std.math.sign(@as(i64, b.x) - a.x);
        if (step != 0) {
            if (x_direction != 0 and step != x_direction) x_direction_flips += 1;
            x_direction = step;
        }
    }
    // The flip between the last and first x step is not counted above, hence 2 not 3.
    return x_direction_flips <= 2;
}

/// Z component of (b - a) × (c - b).
fn cross(a: Point, b: Point, c: Point) i64 {
    assertInRange(a);
    assertInRange(b);
    assertInRange(c);
    const ab_x: i64 = @as(i64, b.x) - a.x;
    const ab_y: i64 = @as(i64, b.y) - a.y;
    const bc_x: i64 = @as(i64, c.x) - b.x;
    const bc_y: i64 = @as(i64, c.y) - b.y;
    return ab_x * bc_y - ab_y * bc_x;
}

fn assertInRange(point: Point) void {
    assert(@abs(point.x) <= coordinate_abs_max);
    assert(@abs(point.y) <= coordinate_abs_max);
}

test "isConvex accepts convex polygons in either winding" {
    const square = [_]Point{
        .{ .x = 0, .y = 0 },     .{ .x = 100, .y = 0 },
        .{ .x = 100, .y = 100 }, .{ .x = 0, .y = 100 },
    };
    try std.testing.expect(isConvex(&square));
    const reversed = [_]Point{ square[3], square[2], square[1], square[0] };
    try std.testing.expect(isConvex(&reversed));
}

test "isConvex rejects concave, degenerate and self-intersecting polygons" {
    const l_shape = [_]Point{
        .{ .x = 0, .y = 0 },     .{ .x = 200, .y = 0 },   .{ .x = 200, .y = 100 },
        .{ .x = 100, .y = 100 }, .{ .x = 100, .y = 200 }, .{ .x = 0, .y = 200 },
    };
    try std.testing.expect(!isConvex(&l_shape));
    const line = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 50, .y = 0 }, .{ .x = 100, .y = 0 } };
    try std.testing.expect(!isConvex(&line));
    try std.testing.expect(!isConvex(line[0..2]));
    // Regular pentagon visited every second vertex: a pentagram, turns all one way.
    const pentagram = [_]Point{
        .{ .x = 0, .y = 100 }, .{ .x = 59, .y = -81 },  .{ .x = -95, .y = 31 },
        .{ .x = 95, .y = 31 }, .{ .x = -59, .y = -81 },
    };
    try std.testing.expect(!isConvex(&pentagram));
}
