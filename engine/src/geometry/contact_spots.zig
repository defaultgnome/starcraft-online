//! Where a Base's centre goes to be in Base-to-Base contact: round one Base, or touching two at
//! once, which is how a ring of Bases is closed.

const std = @import("std");
const assert = std.debug.assert;
const directions = @import("directions.zig");
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const shapes = @import("shapes.zig");
const Circle = shapes.Circle;
const Point = shapes.Point;

/// The directions `directions.direction` knows.
pub const direction_count = 64;
/// How far past touching a contact spot's centre is aimed, so rounding to the grid cannot overlap.
const contact_gap_hundredths: i32 = 1;
/// The points tried around each crossing: rounding it can lose either contact.
pub const crossing_count = 2 * 9;
/// Hard limit: halvings of the widest search, down to 1. A grown Base (Displacement) reaches
/// base_radius_max + 500, so up to 1101 apart is searched.
const bisection_count_max = 12;

/// The centre of a round Base of `radius` touching `other`, in direction `index`.
pub fn touching(other: Circle, radius: i32, index: u32) Point {
    return touchingBase(other, .{ .centre = other.centre, .radius = radius }, index);
}

/// The centre for `mover` (its shape and facing; its centre is not read) touching `other`, in
/// direction `index` from `other`'s centre.
pub fn touchingBase(other: Circle, mover: Circle, index: u32) Point {
    if (other.half_spine == 0 and mover.half_spine == 0) {
        return alongRay(other.centre, other.radius + mover.radius + contact_gap_hundredths, index);
    }
    // Both bases are unions of capsules through their centres, so along a ray out of `other`'s
    // centre they overlap up to one distance and are apart past it: bisect for the first grid
    // point apart. At the sum of the reaches they are apart even after rounding.
    const widest = other.reach() + mover.reach() + contact_gap_hundredths;
    assert(widest <= 1 << (bisection_count_max - 1));
    var overlapping: i32 = 0;
    var apart: i32 = other.reach() + mover.reach() + contact_gap_hundredths;
    var placed = mover;
    // Each turn halves the gap.
    for (0..bisection_count_max) |_| {
        if (apart - overlapping <= 1) break;
        const middle = overlapping + @divFloor(apart - overlapping, 2);
        placed.centre = alongRay(other.centre, middle, index);
        if (shapes.circlesOverlap(other, placed)) overlapping = middle else apart = middle;
    } else unreachable;
    return alongRay(other.centre, apart, index);
}

/// Grid points about where a Base of `radius` touches `target` and `beside` at once, none when
/// they are too far apart. The caller checks each for what it needs.
pub fn touchingBoth(
    target: Circle,
    beside: Circle,
    radius: i32,
    out: *[crossing_count]Point,
) []const Point {
    assert(radius > 0);
    // ponytail: rings close only round of round Bases; a non-round one is reached by `touching`
    // alone. Scan the ring of spots round `target` if a ring of them must close.
    if (target.half_spine != 0 or beside.half_spine != 0) return &.{};
    const reach: i64 = target.radius + radius + contact_gap_hundredths;
    // Bases beside each other may touch exactly: a gap here too would not leave room for six.
    const other_reach: i64 = beside.radius + radius;
    const apart = int_math.distanceSquared(target.centre, beside.centre);
    if (apart == 0 or apart > (reach + other_reach) * (reach + other_reach)) return &.{};
    const along = reach * reach - other_reach * other_reach + apart;
    const across_squared = 4 * apart * reach * reach - along * along;
    if (across_squared < 0) return &.{};
    const across: i64 = int_math.isqrt(@intCast(across_squared));
    const x: i64 = beside.centre.x - target.centre.x;
    const y: i64 = beside.centre.y - target.centre.y;
    var count: usize = 0;
    for ([_]i64{ 1, -1 }) |side| {
        const crossing: Point = .{
            .x = target.centre.x + rounded(x * along - side * y * across, 2 * apart),
            .y = target.centre.y + rounded(y * along + side * x * across, 2 * apart),
        };
        for (0..9) |index| {
            out[count] = .{
                .x = crossing.x + @as(i32, @intCast(index % 3)) - 1,
                .y = crossing.y + @as(i32, @intCast(index / 3)) - 1,
            };
            count += 1;
        }
    }
    return out[0..count];
}

/// The most spots `touchingBothBase` returns: one where `beside` is entered between each two
/// neighbours of the ring round `target`.
pub const both_count_max = direction_count;

/// Steps between two neighbouring directions of a ring, as halvings.
const between_count = 8;

/// `touchingBoth` for a Base of any shape: where `mover` (its shape and facing; its centre is not
/// read) touches `target` and `beside` at once. Round Bases take the exact crossings. Otherwise
/// the ring of spots touching `target` is walked, and where two neighbours lie on either side of
/// `beside` the directions between them are bisected to the first spot clear of `beside`: that
/// spot touches `target` and, to the width of a step of the walk, `beside`. The caller checks
/// each for the contact it needs.
pub fn touchingBothBase(
    target: Circle,
    beside: Circle,
    mover: Circle,
    out: *[both_count_max]Point,
) []const Point {
    if (target.half_spine == 0 and beside.half_spine == 0 and mover.half_spine == 0) {
        return touchingBoth(target, beside, mover.radius, out[0..crossing_count]);
    }
    var inside: [direction_count]bool = undefined;
    for (&inside, 0..) |*is, index| {
        var placed = mover;
        placed.centre = touchingBase(target, mover, @intCast(index));
        is.* = shapes.circlesOverlap(beside, placed);
    }
    var count: usize = 0;
    for (0..direction_count) |index| {
        const next = (index + 1) % direction_count;
        if (inside[index] == inside[next]) continue;
        var low: u32 = 0;
        var high: u32 = 1 << between_count;
        for (0..between_count) |_| {
            const middle = (low + high) / 2;
            var placed = mover;
            placed.centre = touchingBetween(target, mover, index, next, middle);
            const still = shapes.circlesOverlap(beside, placed) == inside[index];
            if (still) low = middle else high = middle;
        }
        out[count] = touchingBetween(target, mover, index, next, if (inside[index]) high else low);
        count += 1;
    }
    return out[0..count];
}

/// `touchingBase` along the direction `step` of `1 << between_count` of the way from direction
/// `from` to `to`.
fn touchingBetween(other: Circle, mover: Circle, from: usize, to: usize, step: u32) Point {
    const a = directions.direction(@intCast(from));
    const b = directions.direction(@intCast(to));
    const rest: i64 = (1 << between_count) - step;
    const vx = rest * a.x + step * @as(i64, b.x);
    const vy = rest * a.y + step * @as(i64, b.y);
    const length: i64 = int_math.isqrt(@intCast(vx * vx + vy * vy));
    const widest = other.reach() + mover.reach() + contact_gap_hundredths;
    assert(widest <= 1 << (bisection_count_max - 1));
    var overlapping: i32 = 0;
    var apart: i32 = other.reach() + mover.reach() + contact_gap_hundredths;
    var placed = mover;
    for (0..bisection_count_max) |_| {
        if (apart - overlapping <= 1) break;
        const middle = overlapping + @divFloor(apart - overlapping, 2);
        placed.centre = alongVector(other.centre, vx, vy, length, middle);
        if (shapes.circlesOverlap(other, placed)) overlapping = middle else apart = middle;
    } else unreachable;
    return alongVector(other.centre, vx, vy, length, apart);
}

/// `reach` from `centre` along (`vx`, `vy`), whose length is `length`, rounded to the grid.
fn alongVector(centre: Point, vx: i64, vy: i64, length: i64, reach: i64) Point {
    return .{
        .x = centre.x + @as(i32, @intCast(@divFloor(2 * reach * vx + length, 2 * length))),
        .y = centre.y + @as(i32, @intCast(@divFloor(2 * reach * vy + length, 2 * length))),
    };
}

/// `reach` from `centre` in direction `index`, rounded to the grid.
fn alongRay(centre: Point, reach: i64, index: u32) Point {
    const way = directions.direction(index);
    return .{
        .x = centre.x + @as(i32, @intCast(@divFloor(reach * way.x + 32768, 65536))),
        .y = centre.y + @as(i32, @intCast(@divFloor(reach * way.y + 32768, 65536))),
    };
}

fn rounded(numerator: i64, denominator: i64) i32 {
    return @intCast(@divFloor(numerator + @divTrunc(denominator, 2), denominator));
}

test "a Base touching two others is found on both sides of them" {
    const target: Circle = .{ .centre = .{ .x = 1000, .y = 1000 }, .radius = 63 };
    const beside: Circle = .{ .centre = .{ .x = 1000, .y = 1127 }, .radius = 63 };
    var out: [crossing_count]Point = undefined;
    var left = false;
    var right = false;
    for (touchingBoth(target, beside, 63, &out)) |centre| {
        const base: Circle = .{ .centre = centre, .radius = 63 };
        if (!shapes.inBaseContact(base, target) or !shapes.inBaseContact(base, beside)) continue;
        left = left or centre.x < 1000;
        right = right or centre.x > 1000;
    }
    try std.testing.expect(left);
    try std.testing.expect(right);
}

test "a Base set by touching is in base contact, whatever the shapes and facings" {
    const centre: shapes.Point = .{ .x = 3000, .y = 3000 };
    for ([_]shapes.Facing{ 0, 5, 8, 16, 45 }) |facing| {
        for ([_][2]shapes.Base{
            .{ oval, round },
            .{ round, oval },
            .{ oval, oval },
            .{ cross, round },
            .{ round, cross },
            .{ cross, oval },
            .{ oval, cross },
            .{ cross, cross },
            // Reach 300 each: the widest search, all 11 halvings.
            .{ widest_cross, widest_oval },
            .{ widest_oval, widest_oval },
        }) |pair| {
            try expectTouchingAllRound(pair[0].at(centre, facing), pair[1], facing +% 3);
        }
    }
}

test "touching measures at the coordinate limits without overflow" {
    // Room for the farthest probe, 300 + 300 + 1 out, and the mover's own reach past it.
    const near = limits.coordinate_abs_max - 901;
    for ([_]shapes.Point{ .{ .x = near, .y = near }, .{ .x = -near, .y = -near } }) |centre| {
        try expectTouchingAllRound(widest_cross.at(centre, 8), widest_oval, 21);
    }
}

test "touchingBoth leaves rings of non-round Bases to touching" {
    var out: [crossing_count]Point = undefined;
    const beside: Circle = .{ .centre = .{ .x = 1000, .y = 1300 }, .radius = 63 };
    const lying = oval.at(.{ .x = 1000, .y = 1000 }, 0);
    try std.testing.expectEqual(0, touchingBoth(lying, beside, 63, &out).len);
    try std.testing.expectEqual(0, touchingBoth(beside, lying, 63, &out).len);
}

test "touchingBothBase finds the spots in contact with both Bases, for any shapes" {
    var out: [both_count_max]Point = undefined;
    // 90 between the oval and the round Base: a Base 98 across touches both.
    const beside: Circle = .{ .centre = .{ .x = 1000, .y = 1232 }, .radius = 63 };
    const lying = oval.at(.{ .x = 1000, .y = 1000 }, 0);
    const pair = [_][2]Circle{ .{ lying, beside }, .{ beside, lying } };
    for (pair) |both| {
        const spots = touchingBothBase(both[0], both[1], round.at(.{ .x = 0, .y = 0 }, 0), &out);
        try std.testing.expect(spots.len >= 2);
        for (spots) |spot| {
            const placed = round.at(spot, 0);
            try std.testing.expect(shapes.inBaseContact(placed, both[0]));
            try std.testing.expect(shapes.inBaseContact(placed, both[1]));
        }
    }
}

const oval: shapes.Base = .{ .oval = .{ .radius = 79, .half_spine = 118 } };
const cross: shapes.Base = .{ .cross = .{ .radius = 4, .half_spine = 193 } };
const round: shapes.Base = .{ .circle = .{ .radius = 49 } };
const widest_oval: shapes.Base = .{ .oval = .{ .radius = 100, .half_spine = 200 } };
const widest_cross: shapes.Base = .{ .cross = .{ .radius = 128, .half_spine = 172 } };

/// `mover`, set by `touchingBase` in each of the 64 directions, is in base contact (R-024).
fn expectTouchingAllRound(other: Circle, mover_base: shapes.Base, facing: shapes.Facing) !void {
    const mover = mover_base.at(other.centre, facing);
    for (0..direction_count) |index| {
        var placed = mover;
        placed.centre = touchingBase(other, mover, @intCast(index));
        try std.testing.expect(shapes.inBaseContact(other, placed));
    }
}

test "a round Base touching another round one is where it was" {
    const other: Circle = .{ .centre = .{ .x = 1000, .y = 1000 }, .radius = 63 };
    try std.testing.expectEqual(Point{ .x = 1127, .y = 1000 }, touching(other, 63, 0));
    try std.testing.expectEqual(Point{ .x = 1000, .y = 1127 }, touching(other, 63, 16));
}
