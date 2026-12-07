//! Where a Base's centre goes to be in Base-to-Base contact: round one Base, or touching two at
//! once, which is how a ring of Bases is closed.

const std = @import("std");
const assert = std.debug.assert;
const directions = @import("directions.zig");
const int_math = @import("int_math.zig");
const shapes = @import("shapes.zig");
const Circle = shapes.Circle;
const Point = shapes.Point;

/// The directions `directions.direction` knows.
pub const direction_count = 64;
/// How far past touching a contact spot's centre is aimed, so rounding to the grid cannot overlap.
const contact_gap_hundredths: i32 = 1;
/// The points tried around each crossing: rounding it can lose either contact.
pub const crossing_count = 2 * 9;

/// The centre of a Base of `radius` touching `other`, in direction `index`.
pub fn touching(other: Circle, radius: i32, index: u32) Point {
    const way = directions.direction(index);
    const reach: i64 = other.radius + radius + contact_gap_hundredths;
    return .{
        .x = other.centre.x + @as(i32, @intCast(@divFloor(reach * way.x + 32768, 65536))),
        .y = other.centre.y + @as(i32, @intCast(@divFloor(reach * way.y + 32768, 65536))),
    };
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
