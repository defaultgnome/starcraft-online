//! The size of a Unit's Bases.

const std = @import("std");
const builtin = @import("builtin");
const data = @import("data");
const geometry = @import("geometry.zig");

/// The Base of a Model of `card`: round, an oval (R-193) or a cross (R-194). A fixture size
/// (tests only) is always round.
pub fn baseOf(card: *const data.UnitProfile) geometry.Base {
    if (builtin.is_test) {
        if (test_fixture_sizes) return .{ .circle = .{ .radius = fixtureRadius(card.id) } };
    }
    const length = geometry.baseRadiusFromMillimetres(card.base_diameter_mm);
    return switch (card.base_shape) {
        .round => .{ .circle = .{ .radius = length } },
        .oval => |oval| .{ .oval = capsule(length, oval.width_mm) },
        .cross => |arms| .{ .cross = capsule(length, arms.arm_width_mm) },
    };
}

/// A capsule whose reach is `length` (the radius of the card's length) and which is `width_mm`
/// wide.
fn capsule(length: i32, width_mm: u8) geometry.Base.Capsule {
    const radius = geometry.baseRadiusFromMillimetres(width_mm);
    return .{ .radius = radius, .half_spine = length - radius };
}

/// Tests only: set while a test runs a scenario whose coordinates are laid out for the fixture
/// sizes, so that a correction of the data does not move them.
pub var test_fixture_sizes: if (builtin.is_test) bool else void =
    if (builtin.is_test) false else {};

/// Tests only: the radius of the profile's fixture Base. A frozen copy of the placeholder sizes
/// the data had before #22: not game data, so never update it to match the data.
pub fn fixtureRadius(id: data.UnitProfileId) i32 {
    const diameter_mm: u8 = switch (id) {
        .kerrigan_swarm_raptor, .raptor, .sentry, .swarmling, .vileling, .zergling => 25,
        .raven => 40,
        .bile_launcher, .goliath, .immortal, .queen, .ravager, .stalker, .zagara => 50,
        else => 32,
    };
    return geometry.baseRadiusFromMillimetres(diameter_mm);
}

test "the data's Hydralisk is a 100 x 40 mm oval and the Raven two crossed 100 x 2 mm pills" {
    const hydralisk = &data.units[@backingInt(data.UnitProfileId.hydralisk)];
    try std.testing.expectEqual(
        geometry.Base{ .oval = .{ .radius = 79, .half_spine = 118 } },
        baseOf(hydralisk),
    );
    const raven = &data.units[@backingInt(data.UnitProfileId.raven)];
    try std.testing.expectEqual(
        geometry.Base{ .cross = .{ .radius = 4, .half_spine = 193 } },
        baseOf(raven),
    );
}

/// The Blast Template's radius, in 1/100 inch.
const blast_radius: i32 = @as(i32, data.blast_template_inches) * geometry.limits.units_per_inch / 2;

test "no Base in the data reaches farther than a Blast Template's radius" {
    for (&data.units) |*card| {
        const base = baseOf(card);
        try std.testing.expect(base.valid());
        // A Blast Template wider than the Base's reach covers it whole (`template.coversMost`); a
        // longer Base would be refused every placement.
        if (base != .circle) try std.testing.expect(base.reach() <= blast_radius);
    }
}
