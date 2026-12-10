//! The size of a Unit's Bases.

const std = @import("std");
const builtin = @import("builtin");
const data = @import("data");
const geometry = @import("geometry.zig");

/// The Base of a Model of `card`. Every card is round until the data names an oval or a cross.
pub fn baseOf(card: *const data.UnitProfile) geometry.Base {
    return .{ .circle = .{ .radius = radiusOf(card) } };
}

/// The radius, in 1/100 inch, of the Base of a Model of `card`.
pub fn radiusOf(card: *const data.UnitProfile) i32 {
    if (builtin.is_test) {
        if (test_fixture_sizes) return fixtureRadius(card.id);
    }
    return geometry.baseRadiusFromMillimetres(card.base_diameter_mm);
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
