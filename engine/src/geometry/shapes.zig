//! The shapes the geometry measures between. A Base is a union of at most two capsules: every
//! point within `radius` of a spine, a segment through its centre (R-193, R-194). A round Base
//! has one spine of length 0.

const std = @import("std");
const assert = std.debug.assert;
const directions = @import("directions.zig");
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const polygon = @import("polygon.zig");
const shapes = @This();

pub const Facing = directions.Facing;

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
    /// A stadium along the facing: two half circles joined by straight sides (R-193).
    /// ponytail: holds the true oval, at most 4.9 mm (0.19") from it; a convex polygon
    /// base is the upgrade.
    oval: Capsule,
    /// Two pills crossed at right angles at the centre (R-194): the Raven's two 100 x 2 mm arms,
    /// each end rounded to the arm's width. ponytail: the printed ends are only slightly rounded,
    /// so a model's corner can be at most 1 mm out; no wider arm is in the data.
    cross: Capsule,

    pub const Circle = struct {
        radius: i32,
    };

    pub const Capsule = struct {
        /// Half the width.
        radius: i32,
        /// From the centre to the middle of a round end.
        half_spine: i32,
    };

    /// The base set at `centre`, its spine along `facing`.
    pub fn at(base: Base, centre: Point, facing: Facing) shapes.Circle {
        const placed: shapes.Circle = switch (base) {
            .circle => |plain| .{ .centre = centre, .radius = plain.radius },
            .oval => |capsule| .{
                .centre = centre,
                .radius = capsule.radius,
                .half_spine = capsule.half_spine,
                .facing = facing,
            },
            .cross => |arms| .{
                .centre = centre,
                .radius = arms.radius,
                .half_spine = arms.half_spine,
                .facing = facing,
                .cross = true,
            },
        };
        assertBase(placed);
        return placed;
    }

    /// The geometry can measure it: sized, reaching no farther than `base_radius_max`, and with
    /// a spine unless it is round.
    pub fn valid(base: Base) bool {
        return switch (base) {
            .circle => |plain| plain.radius >= 1 and plain.radius <= limits.base_radius_max,
            .oval, .cross => |capsule| capsule.radius >= 1 and capsule.half_spine >= 1 and
                base.reach() <= limits.base_radius_max,
        };
    }

    /// What a path keeps from walls and gaps: half the width, as an oval turns lengthwise to
    /// move. A cross has no narrow way, so its reach.
    pub fn pathRadius(base: Base) i32 {
        return switch (base) {
            .circle => |plain| plain.radius,
            .oval => |capsule| capsule.radius,
            .cross => base.reach(),
        };
    }

    /// From the centre to the farthest point, whichever way the base faces.
    pub fn reach(base: Base) i32 {
        return switch (base) {
            .circle => |plain| plain.radius,
            .oval, .cross => |capsule| capsule.radius + capsule.half_spine,
        };
    }
};

/// A base placed on the battlefield. The defaults are a round base.
pub const Circle = struct {
    centre: Point,
    /// Half the width: how far the base reaches from its spines.
    radius: i32,
    /// From the centre to each end of a spine; 0 for a round base.
    half_spine: i32 = 0,
    /// Which way the spine points; a cross's second spine is a quarter turn on.
    facing: Facing = 0,
    /// A second spine at right angles to the first.
    cross: bool = false,

    /// From the centre to the farthest point.
    pub fn reach(c: Circle) i32 {
        return c.radius + c.half_spine;
    }

    /// The Base this is a placing of, whichever way it faces.
    pub fn base(c: Circle) Base {
        if (c.half_spine == 0) return .{ .circle = .{ .radius = c.radius } };
        const capsule: Base.Capsule = .{ .radius = c.radius, .half_spine = c.half_spine };
        return if (c.cross) .{ .cross = capsule } else .{ .oval = capsule };
    }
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

/// The base's spines, one or two: the base is every point within its radius of them. Ends are
/// `centre ± half_spine · direction(facing)`, truncated alike both ways so the base stays
/// symmetric about its centre.
pub fn spines(c: Circle, out: *[2]Segment) []const Segment {
    assertBase(c);
    out[0] = spine(c.centre, c.half_spine, c.facing);
    if (!c.cross) return out[0..1];
    out[1] = spine(c.centre, c.half_spine, c.facing +% 16);
    return out[0..2];
}

/// The interiors overlap; touching is fine.
pub fn circlesOverlap(a: Circle, b: Circle) bool {
    if (a.half_spine == 0 and b.half_spine == 0) {
        const reach: i64 = a.radius + b.radius;
        return int_math.distanceSquared(a.centre, b.centre) < reach * reach;
    }
    var a_spines: [2]Segment = undefined;
    var b_spines: [2]Segment = undefined;
    for (spines(a, &a_spines)) |a_spine| {
        for (spines(b, &b_spines)) |b_spine| {
            if (!polygon.segmentsClearBy(a_spine, b_spine, a.radius + b.radius)) return true;
        }
    }
    return false;
}

/// The straight way `leg` of a centre comes closer than `margin` to the base's edge.
pub fn legNearBase(leg: Segment, c: Circle, margin: i32) bool {
    if (c.half_spine == 0) return int_math.pointSegmentCloser(c.centre, leg, c.radius + margin);
    var buffer: [2]Segment = undefined;
    for (spines(c, &buffer)) |arm| {
        if (!polygon.segmentsClearBy(leg, arm, c.radius + margin)) return true;
    }
    return false;
}

/// The gap between the edges is at most `distance`.
pub fn circlesWithin(a: Circle, b: Circle, distance: i32) bool {
    assertQueryDistance(distance);
    const reach = a.radius + b.radius + distance;
    if (a.half_spine == 0 and b.half_spine == 0) {
        const reach_wide: i64 = reach;
        return int_math.distanceSquared(a.centre, b.centre) <= reach_wide * reach_wide;
    }
    var a_spines: [2]Segment = undefined;
    var b_spines: [2]Segment = undefined;
    for (spines(a, &a_spines)) |a_spine| {
        for (spines(b, &b_spines)) |b_spine| {
            if (polygon.segmentsWithin(a_spine, b_spine, reach)) return true;
        }
    }
    return false;
}

/// All of `inner` is at most `distance` from the edge of `outer`. A capsule is the hull of the
/// circles at its spine's ends, so it lies in a convex shape exactly when both of them do: exact
/// for a round or oval `outer`. ponytail: a cross `outer` needs each capsule of `inner` inside
/// one arm, so it refuses a few shapes that fit only across both arms; split the cross into
/// convex parts if a rule ever needs them.
pub fn circleWhollyWithin(inner: Circle, outer: Circle, distance: i32) bool {
    assertQueryDistance(distance);
    const reach: i64 = @as(i64, outer.radius) + distance - inner.radius;
    if (reach < 0) return false;
    if (inner.half_spine == 0 and outer.half_spine == 0) {
        return int_math.distanceSquared(inner.centre, outer.centre) <= reach * reach;
    }
    var inner_spines: [2]Segment = undefined;
    var outer_spines: [2]Segment = undefined;
    const arms = spines(outer, &outer_spines);
    for (spines(inner, &inner_spines)) |inner_spine| {
        if (!inOneArm(inner_spine, arms, @intCast(reach))) return false;
    }
    return true;
}

/// The gap between the edges, rounded down; 0 when touching or overlapping.
pub fn edgeDistanceFloor(a: Circle, b: Circle) u32 {
    const radii: u32 = @intCast(a.radius + b.radius);
    if (a.half_spine == 0 and b.half_spine == 0) {
        return int_math.lengthFloor(a.centre, b.centre) -| radii;
    }
    var a_spines: [2]Segment = undefined;
    var b_spines: [2]Segment = undefined;
    var least: u32 = std.math.maxInt(u32);
    for (spines(a, &a_spines)) |a_spine| {
        for (spines(b, &b_spines)) |b_spine| {
            least = @min(least, polygon.segmentsDistanceFloor(a_spine, b_spine));
        }
    }
    return least -| radii;
}

pub fn inBaseContact(a: Circle, b: Circle) bool {
    if (circlesOverlap(a, b)) return false;
    return circlesWithin(a, b, limits.base_contact_gap_max);
}

/// All of the base is on a battlefield of `width` by `height`, edges included.
pub fn insideBattlefield(c: Circle, width: i32, height: i32) bool {
    var buffer: [2]Segment = undefined;
    for (spines(c, &buffer)) |s| {
        for ([_]Point{ s.a, s.b }) |end| {
            if (end.x < c.radius or end.x > width - c.radius) return false;
            if (end.y < c.radius or end.y > height - c.radius) return false;
        }
    }
    return true;
}

/// Both ends of `inner_spine` are within `reach` of the same arm.
fn inOneArm(inner_spine: Segment, arms: []const Segment, reach: i32) bool {
    for (arms) |arm| {
        if (!int_math.pointSegmentWithin(inner_spine.a, arm, reach)) continue;
        if (int_math.pointSegmentWithin(inner_spine.b, arm, reach)) return true;
    }
    return false;
}

fn spine(centre: Point, half_spine: i32, facing: Facing) Segment {
    const way = directions.direction(facing);
    const x: i32 = @intCast(@divTrunc(@as(i64, half_spine) * way.x, directions.scale));
    const y: i32 = @intCast(@divTrunc(@as(i64, half_spine) * way.y, directions.scale));
    return .{
        .a = .{ .x = centre.x - x, .y = centre.y - y },
        .b = .{ .x = centre.x + x, .y = centre.y + y },
    };
}

fn assertBase(c: Circle) void {
    assert(c.radius >= 0);
    assert(c.half_spine >= 0);
    assert(c.half_spine <= limits.base_radius_max);
    // A round base has no second spine.
    if (c.half_spine == 0) assert(!c.cross);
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

/// R-193: a 100 x 40 mm oval (Hydralisk, Force Wall).
const oval_base: Base = .{ .oval = .{ .radius = 79, .half_spine = 118 } };
/// R-194: two 2 x 100 mm capsules, crossed (Raven): radius r(2) = 4, half spine r(100) - 4.
const cross_base: Base = .{ .cross = .{ .radius = 4, .half_spine = 193 } };

fn round(x: i32, y: i32, radius: i32) Circle {
    return .{ .centre = .{ .x = x, .y = y }, .radius = radius };
}

fn oval(x: i32, y: i32, facing: Facing) Circle {
    return oval_base.at(.{ .x = x, .y = y }, facing);
}

fn raven(x: i32, y: i32, facing: Facing) Circle {
    return cross_base.at(.{ .x = x, .y = y }, facing);
}

fn dot(p: Point) Segment {
    return .{ .a = p, .b = p };
}

test "Base sizes: half the width to walk, the farthest point to reach" {
    try std.testing.expectEqual(79, oval_base.pathRadius());
    try std.testing.expectEqual(197, oval_base.reach());
    try std.testing.expectEqual(197, cross_base.pathRadius());
    try std.testing.expectEqual(197, cross_base.reach());
    try std.testing.expectEqual(197, raven(0, 0, 5).reach());
    const plain: Base = .{ .circle = .{ .radius = 63 } };
    try std.testing.expectEqual(63, plain.pathRadius());
    try std.testing.expectEqual(round(5, 6, 63), plain.at(.{ .x = 5, .y = 6 }, 40));
}

test "Facing turns round both ways" {
    const last: Facing = 63;
    try std.testing.expectEqual(0, last +% 1);
    try std.testing.expectEqual(48, @as(Facing, 0) -% 16);
    try std.testing.expectEqual(8, @as(Facing, 40) +% 32);
}

test "spines are symmetric about the centre at every facing, a cross's at right angles" {
    const centre: Point = .{ .x = 3000, .y = -2000 };
    for (0..64) |index| {
        const facing: Facing = @intCast(index);
        var buffer: [2]Segment = undefined;
        const found = spines(raven(centre.x, centre.y, facing), &buffer);
        try std.testing.expectEqual(2, found.len);
        for (found) |s| {
            try std.testing.expectEqual(2 * centre.x, s.a.x + s.b.x);
            try std.testing.expectEqual(2 * centre.y, s.a.y + s.b.y);
            // Truncating each axis keeps an end within 1.5 of the true half spine.
            const half = int_math.lengthFloor(centre, s.b);
            try std.testing.expect(half >= 191);
            try std.testing.expect(half <= 193);
        }
        // A quarter turn: (x, y) becomes (-y, x).
        try std.testing.expectEqual(-(found[0].b.y - centre.y), found[1].b.x - centre.x);
        try std.testing.expectEqual(found[0].b.x - centre.x, found[1].b.y - centre.y);
        // A half turn is the same oval, its ends swapped.
        var turned: [2]Segment = undefined;
        const ahead = spines(oval(centre.x, centre.y, facing), &buffer)[0];
        const behind = spines(oval(centre.x, centre.y, facing +% 32), &turned)[0];
        try std.testing.expectEqual(ahead.a, behind.b);
        try std.testing.expectEqual(ahead.b, behind.a);
    }
}

test "a round base is a capsule with a spine of length 0" {
    // The capsule tests on zero-length spines agree with the circle tests everywhere near.
    const a = round(1000, 1000, 63);
    const lying = oval(1000, 1000, 0);
    var buffer: [2]Segment = undefined;
    const lying_spine = spines(lying, &buffer)[0];
    var y: i32 = 860;
    while (y <= 1140) : (y += 7) {
        var x: i32 = 860;
        while (x <= 1140) : (x += 3) {
            const b = round(x, y, 49);
            const spine_a = dot(a.centre);
            const spine_b = dot(b.centre);
            const overlap = !polygon.segmentsClearBy(spine_a, spine_b, 112);
            try std.testing.expectEqual(circlesOverlap(a, b), overlap);
            const within = polygon.segmentsWithin(spine_a, spine_b, 112 + 5);
            try std.testing.expectEqual(circlesWithin(a, b, 5), within);
            const gap = polygon.segmentsDistanceFloor(spine_a, spine_b) -| 112;
            try std.testing.expectEqual(edgeDistanceFloor(a, b), gap);
            // Against an oval, the round base goes through the capsule tests.
            const by_hand = !polygon.segmentsClearBy(lying_spine, spine_b, 79 + 49);
            try std.testing.expectEqual(by_hand, circlesOverlap(lying, b));
        }
    }
}

test "an oval and a circle touch exactly at the tip, the side and the shoulder" {
    const lying = oval(1000, 1000, 0);
    const standing = oval(1000, 1000, 16);
    // Tip: 118 + 79 + 63.
    try std.testing.expect(!circlesOverlap(lying, round(1260, 1000, 63)));
    try std.testing.expect(circlesOverlap(lying, round(1259, 1000, 63)));
    try std.testing.expect(!circlesOverlap(standing, round(1000, 1260, 63)));
    try std.testing.expect(circlesOverlap(standing, round(1000, 1259, 63)));
    try std.testing.expect(!circlesOverlap(standing, round(1142, 1000, 63)));
    try std.testing.expect(circlesOverlap(standing, round(1141, 1000, 63)));
    // Side: 79 + 63, anywhere along the spine.
    for ([_]i32{ 882, 1000, 1118 }) |x| {
        try std.testing.expect(!circlesOverlap(lying, round(x, 1142, 63)));
        try std.testing.expect(circlesOverlap(lying, round(x, 1141, 63)));
        try std.testing.expect(!circlesOverlap(lying, round(x, 858, 63)));
        try std.testing.expect(circlesOverlap(lying, round(x, 859, 63)));
    }
    // Shoulder: 79 + 66 = 145 = 5 * 29, a 3-4-5 off the spine's end.
    try std.testing.expect(!circlesOverlap(lying, round(1118 + 87, 1000 + 116, 66)));
    try std.testing.expect(circlesOverlap(lying, round(1118 + 87, 1000 + 115, 66)));
    try std.testing.expect(!circlesOverlap(lying, round(882 - 87, 1000 - 116, 66)));
    try std.testing.expect(circlesOverlap(lying, round(882 - 86, 1000 - 116, 66)));
    // A round base of the oval's length would have overlapped there.
    try std.testing.expect(circlesOverlap(round(1000, 1000, 197), round(1205, 1116, 66)));
}

test "oval distances are measured edge to edge" {
    const lying = oval(1000, 1000, 0);
    try std.testing.expectEqual(0, edgeDistanceFloor(lying, round(1260, 1000, 63)));
    try std.testing.expectEqual(0, edgeDistanceFloor(lying, round(1200, 1000, 63)));
    try std.testing.expectEqual(37, edgeDistanceFloor(lying, round(1297, 1000, 63)));
    try std.testing.expectEqual(37, edgeDistanceFloor(lying, round(1000, 1179, 63)));
    try std.testing.expect(circlesWithin(lying, round(1297, 1000, 63), 37));
    try std.testing.expect(!circlesWithin(lying, round(1297, 1000, 63), 36));
    try std.testing.expect(circlesWithin(lying, round(1000, 1179, 63), 37));
    try std.testing.expect(!circlesWithin(lying, round(1000, 1180, 63), 37));
    // R-024 by the side.
    try std.testing.expect(inBaseContact(lying, round(1000, 1142, 63)));
    try std.testing.expect(inBaseContact(lying, round(1000, 1144, 63)));
    try std.testing.expect(!inBaseContact(lying, round(1000, 1145, 63)));
    try std.testing.expect(!inBaseContact(lying, round(1000, 1141, 63)));
}

test "two ovals touch tip to tip, side by side and crossed" {
    const lying = oval(1000, 1000, 0);
    // Tip to tip: 118 + 79 + 79 + 118.
    try std.testing.expect(!circlesOverlap(lying, oval(1394, 1000, 0)));
    try std.testing.expect(circlesOverlap(lying, oval(1393, 1000, 0)));
    try std.testing.expectEqual(10, edgeDistanceFloor(lying, oval(1404, 1000, 32)));
    try std.testing.expect(circlesWithin(lying, oval(1404, 1000, 0), 10));
    try std.testing.expect(!circlesWithin(lying, oval(1405, 1000, 0), 10));
    // Side by side, offset along the spine: still 79 + 79 apart.
    try std.testing.expect(!circlesOverlap(lying, oval(1200, 1158, 0)));
    try std.testing.expect(circlesOverlap(lying, oval(1200, 1157, 0)));
    // Crossed: the standing oval's side against the lying one's tip.
    try std.testing.expect(!circlesOverlap(lying, oval(1276, 1000, 16)));
    try std.testing.expect(circlesOverlap(lying, oval(1275, 1000, 16)));
    try std.testing.expect(!circlesOverlap(lying, oval(1276, 1100, 16)));
    try std.testing.expect(inBaseContact(lying, oval(1278, 1050, 16)));
    try std.testing.expect(!inBaseContact(lying, oval(1279, 1050, 16)));
}

test "a circle fits in a cross's notch where an arm would hit it" {
    const upright = raven(2000, 2000, 0);
    // Notch: 4 + 49 from both arms.
    for ([_][2]i32{ .{ 1, 1 }, .{ -1, 1 }, .{ -1, -1 }, .{ 1, -1 } }) |sign| {
        const x = 2000 + sign[0] * 53;
        const y = 2000 + sign[1] * 53;
        try std.testing.expect(!circlesOverlap(upright, round(x, y, 49)));
        try std.testing.expect(inBaseContact(upright, round(x, y, 49)));
        try std.testing.expect(circlesOverlap(upright, round(x - sign[0], y, 49)));
    }
    // Arm tips: 193 + 4 + 49.
    try std.testing.expect(!circlesOverlap(upright, round(2246, 2000, 49)));
    try std.testing.expect(circlesOverlap(upright, round(2245, 2000, 49)));
    try std.testing.expect(!circlesOverlap(upright, round(2000, 1754, 49)));
    try std.testing.expect(circlesOverlap(upright, round(2000, 1755, 49)));
    // Turned an eighth, an arm lies where the notch was.
    try std.testing.expect(circlesOverlap(raven(2000, 2000, 8), round(2053, 2053, 49)));
    try std.testing.expectEqual(0, edgeDistanceFloor(upright, round(2053, 2053, 49)));
    try std.testing.expectEqual(10, edgeDistanceFloor(upright, round(2063, 2063, 49)));
}

test "two crosses fit into each other's notches" {
    const upright = raven(2000, 2000, 0);
    // Turned an eighth, its arm points along the diagonal into the notch: the arm's end is at
    // 193 / sqrt(2), truncated to 136, and must stay 4 + 4 off both arms.
    try std.testing.expect(!circlesOverlap(upright, raven(2144, 2144, 8)));
    try std.testing.expect(circlesOverlap(upright, raven(2143, 2144, 8)));
    try std.testing.expect(inBaseContact(upright, raven(2146, 2146, 8)));
    try std.testing.expect(!inBaseContact(upright, raven(2147, 2147, 8)));
    // Tip to tip: 193 + 4 + 4 + 193.
    try std.testing.expect(!circlesOverlap(upright, raven(2394, 2000, 0)));
    try std.testing.expect(circlesOverlap(upright, raven(2393, 2000, 0)));
}

test "overlap is symmetric under a half turn round the base, at every facing" {
    const x = 1000;
    const y = 1000;
    for (0..64) |index| {
        const facing: Facing = @intCast(index);
        const lying = oval(x, y, facing);
        const upright = raven(x, y, facing);
        for (0..64) |way_index| {
            const way = directions.direction(@intCast(way_index));
            for ([_]i64{ 150, 200, 236, 260 }) |distance| {
                const dx: i32 = @intCast(@divTrunc(distance * way.x, directions.scale));
                const dy: i32 = @intCast(@divTrunc(distance * way.y, directions.scale));
                const ahead = round(x + dx, y + dy, 63);
                const behind = round(x - dx, y - dy, 63);
                const overlap = circlesOverlap(lying, ahead);
                try std.testing.expectEqual(overlap, circlesOverlap(lying, behind));
                const half_turn = oval(x, y, facing +% 32);
                try std.testing.expectEqual(overlap, circlesOverlap(half_turn, ahead));
                const gap = edgeDistanceFloor(lying, ahead);
                try std.testing.expectEqual(gap, edgeDistanceFloor(lying, behind));
                const crossed = circlesOverlap(upright, ahead);
                const quarter_turn = raven(x, y, facing +% 16);
                try std.testing.expectEqual(crossed, circlesOverlap(quarter_turn, ahead));
                try std.testing.expectEqual(crossed, circlesOverlap(upright, behind));
            }
        }
    }
}

test "wholly within: an oval in a template, a circle in an oval, an oval in an oval" {
    const lying = oval(1000, 1000, 0);
    // Spine ends within 250 - 79 of the template's centre.
    try std.testing.expect(circleWhollyWithin(lying, round(1053, 1000, 250), 0));
    try std.testing.expect(!circleWhollyWithin(lying, round(1054, 1000, 250), 0));
    // 118² + 123² <= 171² < 118² + 124².
    try std.testing.expect(circleWhollyWithin(lying, round(1000, 1123, 250), 0));
    try std.testing.expect(!circleWhollyWithin(lying, round(1000, 1124, 250), 0));
    try std.testing.expect(circleWhollyWithin(lying, round(1054, 1000, 250), 1));
    // A circle within 79 - 63 of the spine.
    try std.testing.expect(circleWhollyWithin(round(1134, 1000, 63), lying, 0));
    try std.testing.expect(!circleWhollyWithin(round(1135, 1000, 63), lying, 0));
    try std.testing.expect(circleWhollyWithin(round(1000, 1016, 63), lying, 0));
    try std.testing.expect(!circleWhollyWithin(round(1000, 1017, 63), lying, 0));
    try std.testing.expect(circleWhollyWithin(round(1000, 1017, 63), lying, 1));
    try std.testing.expect(!circleWhollyWithin(round(1000, 1000, 80), lying, 0));
    // A smaller oval, the same way and turned.
    const small: Base = .{ .oval = .{ .radius = 50, .half_spine = 100 } };
    try std.testing.expect(circleWhollyWithin(small.at(.{ .x = 1047, .y = 1000 }, 0), lying, 0));
    try std.testing.expect(!circleWhollyWithin(small.at(.{ .x = 1048, .y = 1000 }, 0), lying, 0));
    try std.testing.expect(!circleWhollyWithin(small.at(.{ .x = 1000, .y = 1000 }, 16), lying, 0));
    try std.testing.expect(circleWhollyWithin(small.at(.{ .x = 1000, .y = 1000 }, 16), lying, 71));
}

test "wholly within a template: a cross inside, a template inside a base" {
    const upright = raven(2000, 2000, 0);
    // Arm ends within 250 - 4 of the template's centre.
    try std.testing.expect(circleWhollyWithin(upright, round(2053, 2000, 250), 0));
    try std.testing.expect(!circleWhollyWithin(upright, round(2054, 2000, 250), 0));
    try std.testing.expect(circleWhollyWithin(upright, round(2000, 1947, 250), 0));
    try std.testing.expect(!circleWhollyWithin(upright, round(2000, 1946, 250), 0));
    // A small circle inside one arm of the cross.
    try std.testing.expect(circleWhollyWithin(round(2194, 2000, 3), upright, 0));
    try std.testing.expect(!circleWhollyWithin(round(2195, 2000, 3), upright, 0));
    try std.testing.expect(circleWhollyWithin(round(2000, 2194, 3), upright, 0));
    try std.testing.expect(!circleWhollyWithin(round(2001, 2001, 4), upright, 0));
    // ponytail: fits across both arms at the centre, but no single arm holds it.
    try std.testing.expect(!circleWhollyWithin(round(2000, 2000, 5), upright, 0));
}

test "insideBattlefield keeps the whole base on, at every facing" {
    const side = 1000;
    try std.testing.expect(insideBattlefield(oval(197, 79, 0), side, side));
    try std.testing.expect(!insideBattlefield(oval(196, 79, 0), side, side));
    try std.testing.expect(!insideBattlefield(oval(197, 78, 0), side, side));
    try std.testing.expect(insideBattlefield(oval(79, 197, 16), side, side));
    try std.testing.expect(!insideBattlefield(oval(79, 196, 16), side, side));
    try std.testing.expect(insideBattlefield(oval(803, 921, 32), side, side));
    try std.testing.expect(!insideBattlefield(oval(804, 921, 32), side, side));
    try std.testing.expect(insideBattlefield(round(63, 937, 63), side, side));
    try std.testing.expect(!insideBattlefield(round(63, 938, 63), side, side));
    for (0..64) |index| {
        const facing: Facing = @intCast(index);
        for ([_]i32{ 79, 120, 160, 197 }) |x| {
            try std.testing.expectEqual(
                insideBattlefield(oval(x, 500, facing), side, side),
                insideBattlefield(oval(x, 500, facing +% 32), side, side),
            );
        }
        try std.testing.expect(insideBattlefield(raven(197, 197, facing), side, side));
        try std.testing.expect(insideBattlefield(oval(197, 197, facing), side, side));
        try std.testing.expect(!insideBattlefield(oval(78, 500, facing), side, side));
    }
}

test "the widest bases measure at the coordinate limits without overflow" {
    const far = limits.coordinate_abs_max;
    const wide: Base = .{ .cross = .{ .radius = 128, .half_spine = 172 } };
    const corner = wide.at(.{ .x = far - 172, .y = far - 172 }, 0);
    const other = wide.at(.{ .x = -far + 172, .y = -far + 172 }, 8);
    const query_max = limits.distance_query_max;
    try std.testing.expect(!circlesOverlap(corner, other));
    try std.testing.expect(!circlesWithin(corner, other, query_max));
    try std.testing.expect(!circleWhollyWithin(corner, other, query_max));
    try std.testing.expect(edgeDistanceFloor(corner, other) > 40000);
    const tip = oval(far - 118, 0, 0);
    // 2 * far - 236 from the spine's near end to the point, less both radii.
    const gap: u32 = @intCast(2 * far - 236 - 80);
    try std.testing.expectEqual(gap, edgeDistanceFloor(tip, round(-far, 0, 1)));
    // Wholly within a template beside the far corner, and just not.
    const corner_oval = oval(far - 197, far - 79, 0);
    const fits = round(far - 197 + 53, far - 79, 250);
    try std.testing.expect(circleWhollyWithin(corner_oval, fits, 0));
    const too_far = round(far - 197 + 54, far - 79, 250);
    try std.testing.expect(!circleWhollyWithin(corner_oval, too_far, 0));
    const below = round(far - 118, 79 + 1 + query_max, 1);
    try std.testing.expect(circlesWithin(tip, below, query_max));
    try std.testing.expect(!circlesWithin(tip, below, query_max - 1));
}
