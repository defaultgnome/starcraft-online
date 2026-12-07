//! The shapes the geometry measures between.

const std = @import("std");
const assert = std.debug.assert;
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");

pub const Point = struct {
    x: i32,
    y: i32,
};

pub const Segment = struct {
    a: Point,
    b: Point,
};

/// A Model's Base as it crosses the wire; its centre is the Model's position.
pub const Base = union(enum) {
    circle: Base.Circle,

    pub const Circle = struct {
        radius: i32,
    };
};

/// A base placed on the battlefield.
pub const Circle = struct {
    centre: Point,
    radius: i32,
};

/// An axis-aligned rectangle, edges included.
pub const Box = struct {
    min: Point,
    max: Point,
};

pub fn baseRadiusFromMillimetres(diameter_mm: u8) i32 {
    // 1/100 inch is 0.254 mm; the radius is half the diameter. Rounds half up (R-041).
    const radius: i32 = @intCast((@as(u32, diameter_mm) * 500 + 127) / 254);
    assert(radius <= limits.base_radius_max);
    return radius;
}

/// The interiors overlap; touching is fine.
pub fn circlesOverlap(a: Circle, b: Circle) bool {
    const reach: i64 = a.radius + b.radius;
    return int_math.distanceSquared(a.centre, b.centre) < reach * reach;
}

/// The gap between the edges is at most `distance`.
pub fn circlesWithin(a: Circle, b: Circle, distance: i32) bool {
    assertQueryDistance(distance);
    const reach: i64 = a.radius + b.radius + distance;
    return int_math.distanceSquared(a.centre, b.centre) <= reach * reach;
}

/// All of `inner` is at most `distance` from the edge of `outer`.
pub fn circleWhollyWithin(inner: Circle, outer: Circle, distance: i32) bool {
    assertQueryDistance(distance);
    const reach: i64 = @as(i64, outer.radius) + distance - inner.radius;
    if (reach < 0) return false;
    return int_math.distanceSquared(inner.centre, outer.centre) <= reach * reach;
}

/// The gap between the edges, rounded down; 0 when touching or overlapping.
pub fn edgeDistanceFloor(a: Circle, b: Circle) u32 {
    const radii: u32 = @intCast(a.radius + b.radius);
    return int_math.lengthFloor(a.centre, b.centre) -| radii;
}

pub fn inBaseContact(a: Circle, b: Circle) bool {
    if (circlesOverlap(a, b)) return false;
    return circlesWithin(a, b, limits.base_contact_gap_max);
}

fn assertQueryDistance(distance: i32) void {
    assert(distance >= 0);
    assert(distance <= limits.distance_query_max);
}

fn circle(x: i32, radius: i32) Circle {
    return .{ .centre = .{ .x = x, .y = 0 }, .radius = radius };
}

test "R-041 base radius rounds half up" {
    try std.testing.expectEqual(49, baseRadiusFromMillimetres(25));
    try std.testing.expectEqual(63, baseRadiusFromMillimetres(32));
    try std.testing.expectEqual(79, baseRadiusFromMillimetres(40));
    try std.testing.expectEqual(98, baseRadiusFromMillimetres(50));
}

test "touching circles do not overlap" {
    try std.testing.expect(!circlesOverlap(circle(0, 63), circle(126, 63)));
    try std.testing.expect(circlesOverlap(circle(0, 63), circle(125, 63)));
}

test "circle distances are measured edge to edge" {
    const a = circle(1000, 63);
    const b = circle(1500, 63);
    try std.testing.expectEqual(374, edgeDistanceFloor(a, b));
    try std.testing.expect(circlesWithin(a, b, 374));
    try std.testing.expect(!circlesWithin(a, b, 373));
    try std.testing.expectEqual(0, edgeDistanceFloor(a, circle(1010, 63)));
}

test "wholly within needs the far edge inside" {
    const outer = circle(2000, 63);
    try std.testing.expect(circleWhollyWithin(circle(2314, 49), outer, 300));
    try std.testing.expect(!circleWhollyWithin(circle(2315, 49), outer, 300));
    try std.testing.expect(!circleWhollyWithin(circle(2000, 200), circle(2000, 49), 100));
}

test "R-024 base contact allows a gap of 2" {
    const a = circle(1000, 63);
    try std.testing.expect(inBaseContact(a, circle(1126, 63)));
    try std.testing.expect(inBaseContact(a, circle(1128, 63)));
    try std.testing.expect(!inBaseContact(a, circle(1129, 63)));
    try std.testing.expect(!inBaseContact(a, circle(1125, 63)));
}
