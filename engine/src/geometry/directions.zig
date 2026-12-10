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

/// Which way a Base points: a direction index of 64 (`direction`), 0 = +x, turning towards +y.
/// `u6`, so JSON refuses 64 and up, and `+%` turns it round.
pub const Facing = u6;

/// A direction vector's length.
pub const scale: i64 = 65536;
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

/// Points 0.01 inch inside the base's edge, about 0.3 inch apart or closer (R-021). A capsule
/// gives one loop round its outline: half circles round its spine's ends and points along its
/// straight sides; a cross gives a loop per capsule.
pub fn circleSamples(c: Circle, out: *[limits.sample_count_max]Point) []const Point {
    assert(c.radius >= 1);
    assert(c.reach() <= limits.base_radius_max);
    const count: u32 = if (c.radius <= 63) 16 else if (c.radius <= 127) 32 else 64;
    const stride = 64 / count;
    if (c.half_spine == 0) {
        for (out[0..count], 0..) |*sample, index| {
            sample.* = inward(c.centre, c.radius, @intCast(index * stride));
        }
        return out[0..count];
    }
    var spines: [2]shapes.Segment = undefined;
    var found: u32 = 0;
    for (shapes.spines(c, &spines), 0..) |spine, arm| {
        const facing = c.facing +% @as(Facing, @intCast(16 * arm));
        found = halfCircle(spine.b, c.radius, facing -% 16, stride, out, found);
        found = side(spine.b, spine.a, c.radius, facing +% 16, out, found);
        found = halfCircle(spine.a, c.radius, facing +% 16, stride, out, found);
        found = side(spine.a, spine.b, c.radius, facing -% 16, out, found);
    }
    assert(found <= limits.sample_count_max);
    return out[0..found];
}

/// Half a circle of samples round `end`, from direction `start` a half turn on, both included.
fn halfCircle(
    end: Point,
    radius: i32,
    start: Facing,
    stride: u32,
    out: *[limits.sample_count_max]Point,
    found_before: u32,
) u32 {
    var found = found_before;
    var index: u32 = 0;
    while (index <= 32) : (index += stride) {
        out[found] = inward(end, radius, start +% @as(Facing, @intCast(index)));
        found += 1;
    }
    return found;
}

/// Samples along a straight side, offset towards `normal` from the spine `from` to `to`, ends
/// left to the half circles.
fn side(
    from: Point,
    to: Point,
    radius: i32,
    normal: Facing,
    out: *[limits.sample_count_max]Point,
    found_before: u32,
) u32 {
    // Under 28 apart along the spine, so rounding keeps neighbours under 31 apart.
    const step_hundredths = 28;
    const pieces: u32 = int_math.lengthFloor(from, to) / step_hundredths + 1;
    var found = found_before;
    const x: i64 = to.x - from.x;
    const y: i64 = to.y - from.y;
    for (1..pieces) |piece_index| {
        const piece: i64 = @intCast(piece_index);
        const along: Point = .{
            .x = from.x + roundedDivide(x * piece, pieces),
            .y = from.y + roundedDivide(y * piece, pieces),
        };
        out[found] = inward(along, radius, normal);
        found += 1;
    }
    return found;
}

/// The point 0.01 inch inside a circle of `radius` round `centre`, in direction `index`.
/// Truncating rounds towards the centre, so it never leaves the circle.
fn inward(centre: Point, radius: i32, index: Facing) Point {
    const way = direction(index);
    const length: i64 = radius - 1;
    return .{
        .x = centre.x + @as(i32, @intCast(@divTrunc(length * way.x, scale))),
        .y = centre.y + @as(i32, @intCast(@divTrunc(length * way.y, scale))),
    };
}

fn roundedDivide(numerator: i64, denominator: i64) i32 {
    return @intCast(@divFloor(2 * numerator + denominator, 2 * denominator));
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
    var out: [limits.sample_count_max]Point = undefined;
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

test "circleSamples go round an oval and a cross inside the edge, about 0.3 inch apart" {
    var out: [limits.sample_count_max]Point = undefined;
    const centre: Point = .{ .x = 2000, .y = 2000 };
    const oval: shapes.Base = .{ .oval = .{ .radius = 79, .half_spine = 118 } };
    const cross: shapes.Base = .{ .cross = .{ .radius = 4, .half_spine = 193 } };
    for ([_]Facing{ 0, 5, 8, 16, 37 }) |facing| {
        // Oval: half circles of 17 at 32 a circle, 8 a side over 236.
        try expectSamplesRound(oval.at(centre, facing), &out, 1, 2 * 17 + 2 * 8);
        // Cross: half circles of 9 at 16 a circle, 13 a side over 386, per arm.
        try expectSamplesRound(cross.at(centre, facing), &out, 2, 2 * (2 * 9 + 2 * 13));
    }
}

test "circleSamples of any base fit their buffer; the widest cross fills it" {
    var out: [limits.sample_count_max]Point = undefined;
    var most: usize = 0;
    var radius: i32 = 1;
    while (radius < limits.base_radius_max) : (radius += 1) {
        const capsule: shapes.Base.Capsule = .{
            .radius = radius,
            .half_spine = limits.base_radius_max - radius,
        };
        for ([_]Facing{ 0, 8 }) |facing| {
            const cross: shapes.Base = .{ .cross = capsule };
            const found = circleSamples(cross.at(.{ .x = 0, .y = 0 }, facing), &out);
            most = @max(most, found.len);
        }
    }
    try std.testing.expectEqual(limits.sample_count_max, most);
}

/// Each loop of samples goes round its arm (the spine with the same index) inside the edge,
/// within 3 of it, neighbours under 31 apart.
fn expectSamplesRound(
    c: Circle,
    out: *[limits.sample_count_max]Point,
    loop_count: usize,
    count: usize,
) !void {
    const samples = circleSamples(c, out);
    try std.testing.expectEqual(count, samples.len);
    var spines: [2]shapes.Segment = undefined;
    const arms = shapes.spines(c, &spines);
    try std.testing.expectEqual(loop_count, arms.len);
    const loop = samples.len / loop_count;
    for (arms, 0..) |arm, loop_index| {
        const points = samples[loop_index * loop .. (loop_index + 1) * loop];
        for (points, 0..) |sample, index| {
            try std.testing.expect(int_math.pointSegmentCloser(sample, arm, c.radius));
            try std.testing.expect(!int_math.pointSegmentCloser(sample, arm, c.radius - 3));
            const next = points[(index + 1) % points.len];
            try std.testing.expect(int_math.distanceSquared(sample, next) < 31 * 31);
        }
    }
}
