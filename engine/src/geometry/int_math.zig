//! Exact integer vector arithmetic. Nothing here rounds except `isqrt`, which floors, and
//! `rounded`.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("limits.zig");
const shapes = @import("shapes.zig");
const Point = shapes.Point;
const Segment = shapes.Segment;

pub fn isqrt(value: u64) u32 {
    return std.math.sqrt(value);
}

/// `numerator / denominator` to the nearest integer, halves up, for a positive `denominator`.
pub fn rounded(numerator: i64, denominator: i64) i32 {
    return @intCast(@divFloor(2 * numerator + denominator, 2 * denominator));
}

/// Z component of (b - a) × (c - b): positive for the positive winding.
pub fn turn(a: Point, b: Point, c: Point) i64 {
    assertInRange(a);
    assertInRange(b);
    assertInRange(c);
    const first_x: i64 = @as(i64, b.x) - a.x;
    const first_y: i64 = @as(i64, b.y) - a.y;
    const second_x: i64 = @as(i64, c.x) - b.x;
    const second_y: i64 = @as(i64, c.y) - b.y;
    return first_x * second_y - first_y * second_x;
}

/// Z component of (a - origin) × (b - origin).
pub fn cross(origin: Point, a: Point, b: Point) i64 {
    assertInRange(origin);
    assertInRange(a);
    assertInRange(b);
    const to_a_x: i64 = @as(i64, a.x) - origin.x;
    const to_a_y: i64 = @as(i64, a.y) - origin.y;
    const to_b_x: i64 = @as(i64, b.x) - origin.x;
    const to_b_y: i64 = @as(i64, b.y) - origin.y;
    return to_a_x * to_b_y - to_a_y * to_b_x;
}

/// (a - origin) · (b - origin).
pub fn dot(origin: Point, a: Point, b: Point) i64 {
    assertInRange(origin);
    assertInRange(a);
    assertInRange(b);
    const to_a_x: i64 = @as(i64, a.x) - origin.x;
    const to_a_y: i64 = @as(i64, a.y) - origin.y;
    const to_b_x: i64 = @as(i64, b.x) - origin.x;
    const to_b_y: i64 = @as(i64, b.y) - origin.y;
    return to_a_x * to_b_x + to_a_y * to_b_y;
}

pub fn distanceSquared(a: Point, b: Point) i64 {
    return dot(a, b, b);
}

pub fn lengthFloor(a: Point, b: Point) u32 {
    return isqrt(@intCast(distanceSquared(a, b)));
}

/// `numerator_a / denominator_a < numerator_b / denominator_b`, for positive denominators.
pub fn fractionLess(
    numerator_a: i64,
    denominator_a: i64,
    numerator_b: i64,
    denominator_b: i64,
) bool {
    assert(denominator_a > 0);
    assert(denominator_b > 0);
    return numerator_a * denominator_b < numerator_b * denominator_a;
}

/// Distance from `point` to the segment is at most `distance`.
pub fn pointSegmentWithin(point: Point, segment: Segment, distance: i32) bool {
    return pointSegmentOrder(point, segment, distance) != .gt;
}

/// Distance from `point` to the segment is under `distance`.
pub fn pointSegmentCloser(point: Point, segment: Segment, distance: i32) bool {
    return pointSegmentOrder(point, segment, distance) == .lt;
}

/// The distance from `point` to the segment, rounded down.
pub fn pointSegmentDistanceFloor(point: Point, segment: Segment) u32 {
    const length_squared = distanceSquared(segment.a, segment.b);
    const along = dot(segment.a, segment.b, point);
    if (along <= 0) return lengthFloor(segment.a, point);
    if (along >= length_squared) return lengthFloor(segment.b, point);
    // floor(sqrt(x)) = floor(sqrt(floor(x))); `across` is at most 2^31 in size, so its square
    // fits.
    const across = cross(segment.a, segment.b, point);
    return isqrt(@intCast(@divFloor(across * across, length_squared)));
}

/// How the distance from `point` to the segment compares with `distance`, without a square root.
fn pointSegmentOrder(point: Point, segment: Segment, distance: i32) std.math.Order {
    assert(distance >= 0);
    // A query distance plus two bases' radii, as shapes asks. Also keeps the product below
    // inside `i64`.
    assert(distance <= limits.distance_query_max + 2 * limits.base_radius_max);
    const squared = @as(i64, distance) * distance;
    const length_squared = distanceSquared(segment.a, segment.b);
    const along = dot(segment.a, segment.b, point);
    if (along <= 0) return std.math.order(distanceSquared(segment.a, point), squared);
    if (along >= length_squared) return std.math.order(distanceSquared(segment.b, point), squared);
    const across = cross(segment.a, segment.b, point);
    return std.math.order(across * across, squared * length_squared);
}

fn assertInRange(point: Point) void {
    assert(@abs(point.x) <= limits.coordinate_abs_max);
    assert(@abs(point.y) <= limits.coordinate_abs_max);
}

test "isqrt floors" {
    try std.testing.expectEqual(0, isqrt(0));
    try std.testing.expectEqual(1, isqrt(1));
    try std.testing.expectEqual(9, isqrt(99));
    try std.testing.expectEqual(10, isqrt(100));
    try std.testing.expectEqual(46340, isqrt(1 << 31));
}

test "turn, cross and dot follow the y-down positive winding" {
    const a: Point = .{ .x = 0, .y = 0 };
    const b: Point = .{ .x = 10, .y = 0 };
    const c: Point = .{ .x = 10, .y = 10 };
    try std.testing.expectEqual(100, turn(a, b, c));
    try std.testing.expectEqual(100, cross(a, b, c));
    try std.testing.expectEqual(100, dot(a, b, c));
    try std.testing.expectEqual(200, distanceSquared(a, c));
    try std.testing.expectEqual(14, lengthFloor(a, c));
}

test "fractionLess compares without dividing" {
    try std.testing.expect(fractionLess(1, 3, 1, 2));
    try std.testing.expect(!fractionLess(2, 4, 1, 2));
    try std.testing.expect(fractionLess(-1, 2, 0, 1));
}

test "point to segment distance is exact at the boundary" {
    const s: Segment = .{ .a = .{ .x = 0, .y = 0 }, .b = .{ .x = 100, .y = 0 } };
    // Beside the segment, and beyond either end (3-4-5 triangles).
    for ([_]Point{ .{ .x = 50, .y = 5 }, .{ .x = -3, .y = 4 }, .{ .x = 103, .y = -4 } }) |p| {
        try std.testing.expect(pointSegmentWithin(p, s, 5));
        try std.testing.expect(!pointSegmentWithin(p, s, 4));
        try std.testing.expect(!pointSegmentCloser(p, s, 5));
        try std.testing.expect(pointSegmentCloser(p, s, 6));
    }
}

test "point to segment distance floors, on the segment and past its ends" {
    const s: Segment = .{ .a = .{ .x = 0, .y = 0 }, .b = .{ .x = 100, .y = 0 } };
    try std.testing.expectEqual(5, pointSegmentDistanceFloor(.{ .x = 50, .y = 5 }, s));
    try std.testing.expectEqual(5, pointSegmentDistanceFloor(.{ .x = -3, .y = 4 }, s));
    try std.testing.expectEqual(5, pointSegmentDistanceFloor(.{ .x = 103, .y = -4 }, s));
    try std.testing.expectEqual(0, pointSegmentDistanceFloor(.{ .x = 100, .y = 0 }, s));
    // sqrt(2) and sqrt(8): just under the next integer is still floored.
    try std.testing.expectEqual(1, pointSegmentDistanceFloor(.{ .x = 101, .y = 1 }, s));
    try std.testing.expectEqual(2, pointSegmentDistanceFloor(.{ .x = -2, .y = -2 }, s));
    // Slanted: 3-4-5 across a (3, 4) direction, 5 * 7 away.
    const slant: Segment = .{ .a = .{ .x = 0, .y = 0 }, .b = .{ .x = 300, .y = 400 } };
    try std.testing.expectEqual(35, pointSegmentDistanceFloor(.{ .x = 178, .y = 179 }, slant));
    try std.testing.expectEqual(34, pointSegmentDistanceFloor(.{ .x = 178, .y = 180 }, slant));
    // A zero-length segment is a point.
    const dot_segment: Segment = .{ .a = .{ .x = 7, .y = 7 }, .b = .{ .x = 7, .y = 7 } };
    try std.testing.expectEqual(5, pointSegmentDistanceFloor(.{ .x = 10, .y = 11 }, dot_segment));
}

test "point to segment distance stays exact at the coordinate limits" {
    const far = limits.coordinate_abs_max;
    const s: Segment = .{ .a = .{ .x = -far, .y = -far }, .b = .{ .x = far, .y = -far } };
    const p: Point = .{ .x = 0, .y = far };
    try std.testing.expectEqual(@as(u32, @intCast(2 * far)), pointSegmentDistanceFloor(p, s));
    const diagonal: Segment = .{ .a = .{ .x = -far, .y = -far }, .b = .{ .x = far, .y = far } };
    // 2 * far / sqrt(2) = far * sqrt(2) = 23170.47...
    const corner: Point = .{ .x = -far, .y = far };
    try std.testing.expectEqual(23170, pointSegmentDistanceFloor(corner, diagonal));
}
