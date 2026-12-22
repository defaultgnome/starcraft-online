//! Convex polygons. Every predicate but the load checks takes a footprint with positive winding;
//! footprints are closed, so their edges are part of them.

const std = @import("std");
const assert = std.debug.assert;
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const shapes = @import("shapes.zig");
const Point = shapes.Point;
const Segment = shapes.Segment;
const Circle = shapes.Circle;
const Box = shapes.Box;

/// Load check for terrain footprints: strictly convex and simple (winds exactly once).
pub fn isConvex(footprint: []const Point) bool {
    if (footprint.len < 3) return false;
    var turn_sign: i64 = 0;
    var x_direction: i64 = 0;
    var x_direction_flips: u32 = 0;
    for (footprint, 0..) |a, index| {
        const b = footprint[(index + 1) % footprint.len];
        const c = footprint[(index + 2) % footprint.len];
        const turned = std.math.sign(int_math.turn(a, b, c));
        if (turned == 0) return false;
        if (turn_sign == 0) turn_sign = turned;
        if (turned != turn_sign) return false;
        const step = std.math.sign(@as(i64, b.x) - a.x);
        if (step != 0) {
            if (x_direction != 0 and step != x_direction) x_direction_flips += 1;
            x_direction = step;
        }
    }
    // The flip between the last and first x step is not counted above, hence 2 not 3.
    return x_direction_flips <= 2;
}

/// Convex, with `turn > 0` at every vertex: clockwise on screen, where y points down.
pub fn hasPositiveWinding(footprint: []const Point) bool {
    if (!isConvex(footprint)) return false;
    return int_math.turn(footprint[0], footprint[1], footprint[2]) > 0;
}

pub fn containsPoint(footprint: []const Point, p: Point) bool {
    assertWinding(footprint);
    for (0..footprint.len) |index| {
        const side = edge(footprint, index);
        if (int_math.cross(side.a, side.b, p) < 0) return false;
    }
    return true;
}

/// The whole base is inside the footprint. Footprints are convex (`containsPoint` needs it), so a
/// spine is inside when both its ends are.
pub fn holdsBase(footprint: []const Point, c: Circle) bool {
    if (c.half_spine == 0) return containsPointDeflated(footprint, c.centre, c.radius);
    var spines: [2]Segment = undefined;
    for (shapes.spines(c, &spines)) |spine| {
        if (!containsPointDeflated(footprint, spine.a, c.radius)) return false;
        if (!containsPointDeflated(footprint, spine.b, c.radius)) return false;
    }
    return true;
}

/// `p` is inside the footprint and at least `inset` from every edge.
pub fn containsPointDeflated(footprint: []const Point, p: Point, inset: i32) bool {
    assertWinding(footprint);
    assert(inset >= 0);
    assert(inset <= limits.distance_query_max);
    const inset_squared = @as(i64, inset) * inset;
    for (0..footprint.len) |index| {
        const side = edge(footprint, index);
        const across = int_math.cross(side.a, side.b, p);
        if (across < 0) return false;
        if (across * across < inset_squared * int_math.distanceSquared(side.a, side.b)) {
            return false;
        }
    }
    return true;
}

/// Some grid point is inside the footprint and at least `radius` from every edge: a Base of that
/// radius fits wholly on it.
pub fn holdsCircle(footprint: []const Point, radius: i32) bool {
    assertWinding(footprint);
    assert(radius >= 0);
    assert(radius <= limits.distance_query_max);
    if (containsPointDeflated(footprint, middle(footprint), radius)) return true;
    // Per column, `containsPointDeflated` is a range of y: edge a→b needs
    // dx·(y - a.y) - dy·(x - a.x) ≥ k, the least integer with k² ≥ radius²·length².
    const box = boundingBox(footprint);
    var x = box.min.x;
    while (x <= box.max.x) : (x += 1) {
        var low: i64 = box.min.y;
        var high: i64 = box.max.y;
        for (0..footprint.len) |index| {
            const side = edge(footprint, index);
            const dx: i64 = @as(i64, side.b.x) - side.a.x;
            const dy: i64 = @as(i64, side.b.y) - side.a.y;
            const length_squared: u64 = @intCast(int_math.distanceSquared(side.a, side.b));
            const k = ceilSqrt(@as(u64, @intCast(radius)) * @as(u64, @intCast(radius)) *
                length_squared);
            const need = k + dy * (@as(i64, x) - side.a.x);
            if (dx > 0) low = @max(low, side.a.y + divCeil(need, dx));
            if (dx < 0) high = @min(high, side.a.y + @divFloor(need, dx));
            if (dx == 0 and need > 0) low = high + 1;
        }
        if (low <= high) return true;
    }
    return false;
}

fn middle(footprint: []const Point) Point {
    var x: i64 = 0;
    var y: i64 = 0;
    for (footprint) |p| {
        x += p.x;
        y += p.y;
    }
    const count: i64 = @intCast(footprint.len);
    return .{ .x = @intCast(@divFloor(x, count)), .y = @intCast(@divFloor(y, count)) };
}

fn ceilSqrt(value: u64) i64 {
    const root: u64 = int_math.isqrt(value);
    return @intCast(if (root * root == value) root else root + 1);
}

fn divCeil(numerator: i64, denominator: i64) i64 {
    return -@divFloor(-numerator, denominator);
}

/// `p` is inside the footprint or at most `distance` from it.
pub fn pointWithin(footprint: []const Point, p: Point, distance: i32) bool {
    assert(distance >= 0);
    assert(distance <= limits.distance_query_max);
    if (containsPoint(footprint, p)) return true;
    for (0..footprint.len) |index| {
        if (int_math.pointSegmentWithin(p, edge(footprint, index), distance)) return true;
    }
    return false;
}

/// The base covers part of the footprint; touching is not overlapping.
pub fn circleOverlaps(footprint: []const Point, c: Circle) bool {
    if (c.half_spine != 0) {
        var spines: [2]Segment = undefined;
        for (shapes.spines(c, &spines)) |spine| {
            if (!segmentClearBy(footprint, spine, c.radius)) return true;
        }
        return false;
    }
    if (containsPoint(footprint, c.centre)) return true;
    for (0..footprint.len) |index| {
        if (int_math.pointSegmentCloser(c.centre, edge(footprint, index), c.radius)) return true;
    }
    return false;
}

/// The gap between the base's edge and the footprint is at most `distance`, which with the
/// radius stays within `distance_query_max`.
pub fn circleWithin(footprint: []const Point, c: Circle, distance: i32) bool {
    assert(distance >= 0);
    if (c.half_spine == 0) return pointWithin(footprint, c.centre, c.radius + distance);
    var spines: [2]Segment = undefined;
    for (shapes.spines(c, &spines)) |spine| {
        if (segmentWithin(footprint, spine, c.radius + distance)) return true;
    }
    return false;
}

/// Some point of the segment is inside the footprint or at most `distance` from it.
pub fn segmentWithin(footprint: []const Point, s: Segment, distance: i32) bool {
    assert(distance >= 0);
    assert(distance <= limits.distance_query_max);
    if (segmentTouches(footprint, s)) return true;
    for (footprint, 0..) |vertex, index| {
        if (int_math.pointSegmentWithin(vertex, s, distance)) return true;
        const side = edge(footprint, index);
        if (int_math.pointSegmentWithin(s.a, side, distance)) return true;
        if (int_math.pointSegmentWithin(s.b, side, distance)) return true;
    }
    return false;
}

/// The segment and the footprint share a point (Cyrus-Beck over the edges' half planes).
pub fn segmentTouches(footprint: []const Point, s: Segment) bool {
    assertWinding(footprint);
    // The segment's parameter range still inside, as fractions with positive denominators.
    var low_num: i64 = 0;
    var low_den: i64 = 1;
    var high_num: i64 = 1;
    var high_den: i64 = 1;
    for (0..footprint.len) |index| {
        const side = edge(footprint, index);
        const start = int_math.cross(side.a, side.b, s.a);
        const slope = int_math.cross(side.a, side.b, s.b) - start;
        if (slope == 0) {
            if (start < 0) return false;
        } else if (slope > 0) {
            if (int_math.fractionLess(low_num, low_den, -start, slope)) {
                low_num = -start;
                low_den = slope;
            }
        } else if (int_math.fractionLess(start, -slope, high_num, high_den)) {
            high_num = start;
            high_den = -slope;
        }
    }
    return !int_math.fractionLess(high_num, high_den, low_num, low_den);
}

/// The segment misses the footprint and stays at least `distance` from it.
pub fn segmentClearBy(footprint: []const Point, s: Segment, distance: i32) bool {
    if (segmentTouches(footprint, s)) return false;
    for (footprint, 0..) |vertex, index| {
        if (int_math.pointSegmentCloser(vertex, s, distance)) return false;
        const side = edge(footprint, index);
        if (int_math.pointSegmentCloser(s.a, side, distance)) return false;
        if (int_math.pointSegmentCloser(s.b, side, distance)) return false;
    }
    return true;
}

/// The interiors cross at one point; touching ends and collinear overlap do not count.
pub fn segmentsCross(a: Segment, b: Segment) bool {
    return straddles(a, b) and straddles(b, a);
}

/// The closed segments share a point.
pub fn segmentsIntersect(a: Segment, b: Segment) bool {
    if (segmentsCross(a, b)) return true;
    if (int_math.pointSegmentWithin(a.a, b, 0)) return true;
    if (int_math.pointSegmentWithin(a.b, b, 0)) return true;
    if (int_math.pointSegmentWithin(b.a, a, 0)) return true;
    return int_math.pointSegmentWithin(b.b, a, 0);
}

/// The segments do not meet and stay at least `distance` apart. Two bases with these spines
/// overlap exactly when the spines are not clear by the sum of the radii.
pub fn segmentsClearBy(a: Segment, b: Segment, distance: i32) bool {
    if (segmentsIntersect(a, b)) return false;
    if (int_math.pointSegmentCloser(a.a, b, distance)) return false;
    if (int_math.pointSegmentCloser(a.b, b, distance)) return false;
    if (int_math.pointSegmentCloser(b.a, a, distance)) return false;
    return !int_math.pointSegmentCloser(b.b, a, distance);
}

/// The segments come at most `distance` apart.
pub fn segmentsWithin(a: Segment, b: Segment, distance: i32) bool {
    if (segmentsCross(a, b)) return true;
    if (int_math.pointSegmentWithin(a.a, b, distance)) return true;
    if (int_math.pointSegmentWithin(a.b, b, distance)) return true;
    if (int_math.pointSegmentWithin(b.a, a, distance)) return true;
    return int_math.pointSegmentWithin(b.b, a, distance);
}

/// The least distance between the segments, rounded down: apart, it is from an end of one.
pub fn segmentsDistanceFloor(a: Segment, b: Segment) u32 {
    if (segmentsIntersect(a, b)) return 0;
    const from_a = @min(
        int_math.pointSegmentDistanceFloor(a.a, b),
        int_math.pointSegmentDistanceFloor(a.b, b),
    );
    const from_b = @min(
        int_math.pointSegmentDistanceFloor(b.a, a),
        int_math.pointSegmentDistanceFloor(b.b, a),
    );
    return @min(from_a, from_b);
}

pub fn boundingBox(footprint: []const Point) Box {
    assert(footprint.len > 0);
    var box: Box = .{ .min = footprint[0], .max = footprint[0] };
    for (footprint[1..]) |p| {
        box.min = .{ .x = @min(box.min.x, p.x), .y = @min(box.min.y, p.y) };
        box.max = .{ .x = @max(box.max.x, p.x), .y = @max(box.max.y, p.y) };
    }
    return box;
}

/// Andrew's monotone chain, positive winding. Sorts `points`; `out` holds the work stack, so it
/// needs twice their length. Collinear input yields fewer than 3 vertices.
pub fn convexHull(points: []Point, out: []Point) []const Point {
    assert(points.len > 0);
    assert(out.len >= 2 * points.len);
    std.mem.sort(Point, points, {}, lessThan);
    var count: usize = 0;
    for (points) |p| count = pushHull(out, count, 1, p);
    const lower_count = count;
    var index = points.len - 1;
    while (index > 0) {
        index -= 1;
        count = pushHull(out, count, lower_count, points[index]);
    }
    // The upper chain ends where the lower one began.
    return out[0..@max(count - 1, 1)];
}

/// Adds `p` to the chain after popping what no longer turns positively; keeps `floor` points.
fn pushHull(out: []Point, count: usize, floor: usize, p: Point) usize {
    var kept = count;
    while (kept > floor and int_math.cross(out[kept - 2], out[kept - 1], p) <= 0) kept -= 1;
    out[kept] = p;
    return kept + 1;
}

/// Points by `x`, then `y`, for `std.mem.sort`.
pub fn lessThan(_: void, a: Point, b: Point) bool {
    if (a.x != b.x) return a.x < b.x;
    return a.y < b.y;
}

/// The ends of `b` lie strictly on opposite sides of the line through `a`.
fn straddles(a: Segment, b: Segment) bool {
    const first = std.math.sign(int_math.cross(a.a, a.b, b.a));
    const second = std.math.sign(int_math.cross(a.a, a.b, b.b));
    return first * second < 0;
}

fn edge(footprint: []const Point, index: usize) Segment {
    return .{ .a = footprint[index], .b = footprint[(index + 1) % footprint.len] };
}

/// Safe builds only: the check costs as much as the predicate it guards.
fn assertWinding(footprint: []const Point) void {
    if (std.debug.runtime_safety) assert(hasPositiveWinding(footprint));
}

const square = [_]Point{
    .{ .x = 0, .y = 0 },     .{ .x = 100, .y = 0 },
    .{ .x = 100, .y = 100 }, .{ .x = 0, .y = 100 },
};

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn segment(ax: i32, ay: i32, bx: i32, by: i32) Segment {
    return .{ .a = at(ax, ay), .b = at(bx, by) };
}

fn circle(x: i32, y: i32, radius: i32) Circle {
    return .{ .centre = at(x, y), .radius = radius };
}

test "isConvex accepts convex polygons in either winding" {
    try std.testing.expect(isConvex(&square));
    const reversed = [_]Point{ square[3], square[2], square[1], square[0] };
    try std.testing.expect(isConvex(&reversed));
    try std.testing.expect(hasPositiveWinding(&square));
    try std.testing.expect(!hasPositiveWinding(&reversed));
}

test "isConvex rejects concave, degenerate and self-intersecting polygons" {
    const l_shape = [_]Point{
        at(0, 0), at(200, 0), at(200, 100), at(100, 100), at(100, 200), at(0, 200),
    };
    try std.testing.expect(!isConvex(&l_shape));
    const line = [_]Point{ at(0, 0), at(50, 0), at(100, 0) };
    try std.testing.expect(!isConvex(&line));
    try std.testing.expect(!isConvex(line[0..2]));
    // Regular pentagon visited every second vertex: a pentagram, turns all one way.
    const pentagram = [_]Point{
        at(0, 100), at(59, -81), at(-95, 31), at(95, 31), at(-59, -81),
    };
    try std.testing.expect(!isConvex(&pentagram));
}

test "a footprint contains its edges" {
    try std.testing.expect(containsPoint(&square, at(50, 50)));
    try std.testing.expect(containsPoint(&square, at(100, 100)));
    try std.testing.expect(!containsPoint(&square, at(101, 50)));
    try std.testing.expect(containsPointDeflated(&square, at(10, 50), 10));
    try std.testing.expect(!containsPointDeflated(&square, at(9, 50), 10));
    try std.testing.expect(!containsPointDeflated(&square, at(-20, 50), 10));
}

test "holdsCircle finds room for a whole circle" {
    try std.testing.expect(holdsCircle(&square, 50));
    try std.testing.expect(!holdsCircle(&square, 51));
    // A thin triangle: inradius 47.5, but its vertex average is only 33 from the long side.
    const sliver = [_]Point{ at(0, 0), at(1000, 0), at(0, 100) };
    try std.testing.expect(!containsPointDeflated(&sliver, at(333, 33), 40));
    try std.testing.expect(holdsCircle(&sliver, 47));
    try std.testing.expect(!holdsCircle(&sliver, 48));
}

test "points and circles near a footprint" {
    try std.testing.expect(pointWithin(&square, at(50, 50), 0));
    try std.testing.expect(pointWithin(&square, at(103, 104), 5));
    try std.testing.expect(!pointWithin(&square, at(103, 104), 4));
    try std.testing.expect(circleOverlaps(&square, circle(149, 50, 50)));
    try std.testing.expect(!circleOverlaps(&square, circle(150, 50, 50)));
    try std.testing.expect(circleWithin(&square, circle(250, 50, 50), 100));
    try std.testing.expect(!circleWithin(&square, circle(251, 50, 50), 100));
}

test "segmentTouches is closed" {
    try std.testing.expect(segmentTouches(&square, segment(-50, 50, 150, 50)));
    try std.testing.expect(segmentTouches(&square, segment(20, 20, 80, 80)));
    try std.testing.expect(segmentTouches(&square, segment(-50, 0, 150, 0)));
    try std.testing.expect(segmentTouches(&square, segment(50, -50, 150, 50)));
    try std.testing.expect(!segmentTouches(&square, segment(51, -50, 151, 50)));
    try std.testing.expect(!segmentTouches(&square, segment(-50, -1, 150, -1)));
    try std.testing.expect(!segmentTouches(&square, segment(110, 50, 200, 50)));
}

test "segmentClearBy keeps a distance from every part" {
    // Beside an edge, and passing a corner.
    try std.testing.expect(segmentClearBy(&square, segment(-50, -49, 150, -49), 49));
    try std.testing.expect(!segmentClearBy(&square, segment(-50, -48, 150, -48), 49));
    try std.testing.expect(segmentClearBy(&square, segment(106, 200, 106, -200), 6));
    try std.testing.expect(!segmentClearBy(&square, segment(106, 200, 106, -200), 7));
    try std.testing.expect(!segmentClearBy(&square, segment(-50, 50, 150, 50), 0));
    // Only an end of the segment comes near.
    try std.testing.expect(segmentClearBy(&square, segment(50, -80, 50, -49), 49));
    try std.testing.expect(!segmentClearBy(&square, segment(50, -80, 50, -48), 49));
}

test "segments cross properly or merely intersect" {
    const flat = segment(0, 0, 100, 0);
    try std.testing.expect(segmentsCross(flat, segment(50, -10, 50, 10)));
    try std.testing.expect(!segmentsCross(flat, segment(50, 0, 50, 10)));
    try std.testing.expect(!segmentsCross(flat, segment(50, 0, 150, 0)));
    try std.testing.expect(segmentsIntersect(flat, segment(50, -10, 50, 10)));
    try std.testing.expect(segmentsIntersect(flat, segment(50, 0, 50, 10)));
    try std.testing.expect(segmentsIntersect(flat, segment(100, 0, 150, 0)));
    try std.testing.expect(!segmentsIntersect(flat, segment(101, 0, 150, 0)));
    try std.testing.expect(!segmentsIntersect(flat, segment(50, 1, 50, 10)));
}

test "boundingBox spans the vertices" {
    const box = boundingBox(&.{ at(5, -3), at(40, 7), at(12, 30) });
    try std.testing.expectEqual(at(5, -3), box.min);
    try std.testing.expectEqual(at(40, 30), box.max);
}

test "convexHull drops inner and collinear points and winds positively" {
    var points = [_]Point{
        at(100, 100), at(0, 0), at(50, 50), at(0, 100), at(50, 0), at(100, 0), at(0, 0),
    };
    var out: [2 * points.len]Point = undefined;
    const hull = convexHull(&points, &out);
    try std.testing.expectEqualSlices(Point, &square, hull);
}

test "segments clear or within a distance, exact at the boundary" {
    const flat = segment(0, 0, 100, 0);
    // Parallel, beside: 5 apart.
    try std.testing.expect(segmentsClearBy(flat, segment(20, 5, 80, 5), 5));
    try std.testing.expect(!segmentsClearBy(flat, segment(20, 5, 80, 5), 6));
    try std.testing.expect(segmentsWithin(flat, segment(20, 5, 80, 5), 5));
    try std.testing.expect(!segmentsWithin(flat, segment(20, 5, 80, 5), 4));
    try std.testing.expectEqual(5, segmentsDistanceFloor(flat, segment(20, 5, 80, 5)));
    // End to end, a 3-4-5 apart.
    try std.testing.expect(segmentsClearBy(flat, segment(103, 4, 200, 4), 5));
    try std.testing.expect(!segmentsClearBy(flat, segment(103, 4, 200, 4), 6));
    try std.testing.expect(segmentsWithin(flat, segment(103, 4, 200, 4), 5));
    try std.testing.expect(!segmentsWithin(flat, segment(103, 4, 200, 4), 4));
    try std.testing.expectEqual(5, segmentsDistanceFloor(flat, segment(103, 4, 200, 4)));
    // Crossing, and touching end on: 0 apart.
    for ([_]Segment{ segment(50, -10, 50, 10), segment(50, 0, 50, 10) }) |other| {
        try std.testing.expect(!segmentsClearBy(flat, other, 0));
        try std.testing.expect(segmentsWithin(flat, other, 0));
        try std.testing.expectEqual(0, segmentsDistanceFloor(flat, other));
    }
    // Collinear: overlapping, and 7 past the end.
    try std.testing.expect(segmentsWithin(flat, segment(50, 0, 150, 0), 0));
    try std.testing.expect(segmentsClearBy(flat, segment(107, 0, 150, 0), 7));
    try std.testing.expect(!segmentsClearBy(flat, segment(107, 0, 150, 0), 8));
    try std.testing.expect(segmentsWithin(flat, segment(107, 0, 150, 0), 7));
    try std.testing.expect(!segmentsWithin(flat, segment(107, 0, 150, 0), 6));
    // Slanted past an end: the nearest point is inside the other segment.
    try std.testing.expectEqual(3, segmentsDistanceFloor(flat, segment(50, 3, -50, 103)));
    try std.testing.expect(segmentsClearBy(flat, segment(50, 3, -50, 103), 3));
    try std.testing.expect(!segmentsClearBy(flat, segment(50, 3, -50, 103), 4));
}

test "segmentWithin measures from the nearest part of the footprint" {
    try std.testing.expect(segmentWithin(&square, segment(-50, 50, 150, 50), 0));
    try std.testing.expect(segmentWithin(&square, segment(20, 20, 30, 30), 0));
    try std.testing.expect(segmentWithin(&square, segment(-50, -49, 150, -49), 49));
    try std.testing.expect(!segmentWithin(&square, segment(-50, -49, 150, -49), 48));
    // Past a corner: 3-4-5.
    try std.testing.expect(segmentWithin(&square, segment(103, 104, 200, 300), 5));
    try std.testing.expect(!segmentWithin(&square, segment(103, 104, 200, 300), 4));
    // Only the segment's end comes near an edge.
    try std.testing.expect(segmentWithin(&square, segment(50, -80, 50, -10), 10));
    try std.testing.expect(!segmentWithin(&square, segment(50, -80, 50, -10), 9));
}

test "an oval overlaps a footprint with its tip alone, and comes within by its side" {
    const lying: Circle = (shapes.Base{ .oval = .{ .radius = 79, .half_spine = 118 } })
        .at(at(300, 50), 0);
    // The tip reaches 300 - 118 - 79 = 103: 3 short of the square's edge.
    try std.testing.expect(!circleOverlaps(&square, lying));
    try std.testing.expect(circleWithin(&square, lying, 3));
    try std.testing.expect(!circleWithin(&square, lying, 2));
    var nearer = lying;
    nearer.centre.x = 296;
    try std.testing.expect(circleOverlaps(&square, nearer));
    nearer.centre.x = 297;
    try std.testing.expect(!circleOverlaps(&square, nearer));
    // Standing, it is 79 wide: it overlaps only once the centre is that near.
    const standing: Circle = (shapes.Base{ .oval = .{ .radius = 79, .half_spine = 118 } })
        .at(at(179, 50), 16);
    try std.testing.expect(!circleOverlaps(&square, standing));
    try std.testing.expect(circleWithin(&square, standing, 0));
    // A round base as long would cover the square from there.
    try std.testing.expect(circleOverlaps(&square, circle(179, 50, 197)));
    nearer = standing;
    nearer.centre.x = 178;
    try std.testing.expect(circleOverlaps(&square, nearer));
}

test "holdsBase needs both ends of a capsule's spine inside" {
    const yard: [4]Point = .{ at(0, 0), at(1000, 0), at(1000, 1000), at(0, 1000) };
    const inside: Circle = .{ .centre = at(500, 500), .radius = 100, .half_spine = 300 };
    try std.testing.expect(holdsBase(&yard, inside));
    const hanging: Circle = .{ .centre = at(200, 200), .radius = 100, .half_spine = 300 };
    try std.testing.expect(!holdsBase(&yard, hanging));
}
