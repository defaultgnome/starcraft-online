//! Fixed directions around a circle, as integers: line of sight samples bases with them and paths
//! turn around them.

const std = @import("std");
const assert = std.debug.assert;
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const Point = shapes.Point;
const Circle = shapes.Circle;

/// A direction vector's length.
const scale: i64 = 65536;
/// `1 / cos(pi / 16)` at `scale`: pushes the corners of a 16-gon out so its edges clear the circle.
const circumscribe: i64 = 66820;
const quadrant = [_][2]i32{
    .{ 65536, 0 },     .{ 65220, 6424 },  .{ 64277, 12785 }, .{ 62714, 19024 },
    .{ 60547, 25080 }, .{ 57798, 30893 }, .{ 54491, 36410 }, .{ 50660, 41576 },
    .{ 46341, 46341 }, .{ 41576, 50660 }, .{ 36410, 54491 }, .{ 30893, 57798 },
    .{ 25080, 60547 }, .{ 19024, 62714 }, .{ 12785, 64277 }, .{ 6424, 65220 },
};

/// Direction `index` of 64, starting at +x and turning towards +y.
pub fn direction(index: u32) Point {
    assert(index < 64);
    const x, const y = quadrant[index % 16];
    return switch (index / 16) {
        0 => .{ .x = x, .y = y },
        1 => .{ .x = -y, .y = x },
        2 => .{ .x = -x, .y = -y },
        3 => .{ .x = y, .y = -x },
        else => unreachable,
    };
}

/// Points 0.01 inch inside the base's edge, about 0.3 inch apart or closer (R-021).
pub fn circleSamples(c: Circle, out: *[limits.sample_count_max]Point) []const Point {
    assert(c.radius >= 1);
    assert(c.radius <= limits.base_radius_max);
    const count: u32 = if (c.radius <= 63) 16 else if (c.radius <= 127) 32 else 64;
    const stride = 64 / count;
    const radius: i64 = c.radius - 1;
    for (out[0..count], 0..) |*sample, index| {
        const way = direction(@intCast(index * stride));
        // Truncating rounds towards the centre, so no sample leaves the base.
        sample.* = .{
            .x = c.centre.x + @as(i32, @intCast(@divTrunc(radius * way.x, scale))),
            .y = c.centre.y + @as(i32, @intCast(@divTrunc(radius * way.y, scale))),
        };
    }
    return out[0..count];
}

/// A 16-gon with positive winding that holds the circle of `radius` (up to two bases) around
/// `centre`.
pub fn circumscribedPolygon(centre: Point, radius: i32, out: *[16]Point) []const Point {
    assert(radius >= 0);
    assert(radius <= 2 * limits.base_radius_max);
    // The margin of 2 covers the rounding of the table and of the vertices.
    const reach: i64 = radius + 2;
    for (out, 0..) |*vertex, index| {
        const way = direction(@intCast(index * 4));
        vertex.* = .{
            .x = centre.x + scaled(reach, way.x),
            .y = centre.y + scaled(reach, way.y),
        };
    }
    return out;
}

/// `reach * circumscribe * component / scale²`, rounded away from zero.
fn scaled(reach: i64, component: i32) i32 {
    const product = reach * circumscribe * component;
    const magnitude = std.math.divCeil(u64, @abs(product), scale * scale) catch unreachable;
    const rounded: i32 = @intCast(magnitude);
    return if (product < 0) -rounded else rounded;
}

test "direction follows the circle in the positive winding" {
    for (0..64) |index| {
        const angle = @as(f64, @floatFromInt(index)) * std.math.tau / 64.0;
        const found = direction(@intCast(index));
        try std.testing.expectEqual(@as(i32, @round(@cos(angle) * 65536.0)), found.x);
        try std.testing.expectEqual(@as(i32, @round(@sin(angle) * 65536.0)), found.y);
    }
}

test "circleSamples sit just inside the edge, at most about 0.3 inch apart" {
    var out: [64]Point = undefined;
    const centre: Point = .{ .x = 1000, .y = 1000 };
    for ([_]struct { radius: i32, count: u32 }{
        .{ .radius = 63, .count = 16 },
        .{ .radius = 64, .count = 32 },
        .{ .radius = 126, .count = 32 },
        .{ .radius = 127, .count = 32 },
        .{ .radius = 128, .count = 64 },
        .{ .radius = 300, .count = 64 },
    }) |case| {
        const samples = circleSamples(.{ .centre = centre, .radius = case.radius }, &out);
        try std.testing.expectEqual(case.count, samples.len);
        try std.testing.expectEqual(1000 + case.radius - 1, samples[0].x);
        for (samples, 0..) |sample, index| {
            const next = samples[(index + 1) % samples.len];
            try std.testing.expect(int_math.distanceSquared(sample, next) < 31 * 31);
            const squared = int_math.distanceSquared(centre, sample);
            try std.testing.expect(squared < @as(i64, case.radius) * case.radius);
        }
    }
}

test "circumscribedPolygon stays outside the circle" {
    var out: [16]Point = undefined;
    const centre: Point = .{ .x = 0, .y = 0 };
    for ([_]i32{ 49, 98, 196, 500 }) |radius| {
        const found = circumscribedPolygon(centre, radius, &out);
        try std.testing.expectEqual(16, found.len);
        try std.testing.expect(polygon.isConvex(found));
        try std.testing.expect(polygon.hasPositiveWinding(found));
        try std.testing.expect(polygon.containsPointDeflated(found, centre, radius));
    }
}
