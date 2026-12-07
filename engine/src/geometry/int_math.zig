//! Exact integer vector arithmetic. Nothing here rounds except `isqrt`, which floors.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("limits.zig");
const shapes = @import("shapes.zig");
const Point = shapes.Point;
const Segment = shapes.Segment;

pub fn isqrt(value: u64) u32 {
    return std.math.sqrt(value);
}

/// Z component of (b - a) × (c - b): positive for the positive winding.
pub fn turn(a: Point, b: Point, c: Point) i64 {
    assertInRange(a);
    assertInRange(b);
    assertInRange(c);
    const ab_x: i64 = @as(i64, b.x) - a.x;
    const ab_y: i64 = @as(i64, b.y) - a.y;
    const bc_x: i64 = @as(i64, c.x) - b.x;
    const bc_y: i64 = @as(i64, c.y) - b.y;
    return ab_x * bc_y - ab_y * bc_x;
}

/// Z component of (a - origin) × (b - origin).
pub fn cross(origin: Point, a: Point, b: Point) i64 {
    assertInRange(origin);
    assertInRange(a);
    assertInRange(b);
    const a_x: i64 = @as(i64, a.x) - origin.x;
    const a_y: i64 = @as(i64, a.y) - origin.y;
    const b_x: i64 = @as(i64, b.x) - origin.x;
    const b_y: i64 = @as(i64, b.y) - origin.y;
    return a_x * b_y - a_y * b_x;
}

/// (a - origin) · (b - origin).
pub fn dot(origin: Point, a: Point, b: Point) i64 {
    assertInRange(origin);
    assertInRange(a);
    assertInRange(b);
    const a_x: i64 = @as(i64, a.x) - origin.x;
    const a_y: i64 = @as(i64, a.y) - origin.y;
    const b_x: i64 = @as(i64, b.x) - origin.x;
    const b_y: i64 = @as(i64, b.y) - origin.y;
    return a_x * b_x + a_y * b_y;
}

pub fn distanceSquared(a: Point, b: Point) i64 {
    return dot(a, b, b);
}

pub fn lengthFloor(a: Point, b: Point) u32 {
    return isqrt(@intCast(distanceSquared(a, b)));
}

/// `num_a / den_a < num_b / den_b`, for positive denominators.
pub fn fractionLess(num_a: i64, den_a: i64, num_b: i64, den_b: i64) bool {
    assert(den_a > 0);
    assert(den_b > 0);
    return num_a * den_b < num_b * den_a;
}

/// Distance from `p` to the segment is at most `distance`.
pub fn pointSegmentWithin(p: Point, s: Segment, distance: i32) bool {
    return pointSegmentOrder(p, s, distance) != .gt;
}

/// Distance from `p` to the segment is under `distance`.
pub fn pointSegmentCloser(p: Point, s: Segment, distance: i32) bool {
    return pointSegmentOrder(p, s, distance) == .lt;
}

/// How the distance from `p` to the segment compares with `distance`, without a square root.
fn pointSegmentOrder(p: Point, s: Segment, distance: i32) std.math.Order {
    assert(distance >= 0);
    // Query distances plus base radii: far below what would overflow the product below.
    assert(distance <= limits.coordinate_abs_max);
    const squared = @as(i64, distance) * distance;
    const length_squared = distanceSquared(s.a, s.b);
    const along = dot(s.a, s.b, p);
    if (along <= 0) return std.math.order(distanceSquared(s.a, p), squared);
    if (along >= length_squared) return std.math.order(distanceSquared(s.b, p), squared);
    const across = cross(s.a, s.b, p);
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
