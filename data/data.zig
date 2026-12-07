//! Content data of the newest rules version, embedded at build time with comptime `@import`.
//! Older versions will resolve through `overrides/<version>/` once a second version exists.

const std = @import("std");
const unit_profile = @import("unit_profile.zig");

pub const AbilityId = @import("ability_id.zig").AbilityId;
pub const UnitProfileId = unit_profile.UnitProfileId;
pub const UnitProfile = unit_profile.UnitProfile;

/// What the browser loads as `data-<rules_version>.json`.
pub const ContentData = struct {
    /// Label of the rules version, e.g. "2026.12.0".
    rules_version: []const u8,
    units: []const UnitProfile,
};

/// Indexed by `UnitProfileId`: `units[@backingInt(id)].id == id`.
pub const units = [_]UnitProfile{
    @import("units/terran/marine.zon"),
    @import("units/terran/marauder.zon"),
};

comptime {
    const id_count = @typeInfo(UnitProfileId).@"enum".field_names.len;
    if (units.len != id_count) @compileError("every UnitProfileId needs exactly one unit file");
    for (units, 0..) |profile, index| checkProfile(profile, index);
}

fn checkProfile(comptime profile: UnitProfile, comptime index: usize) void {
    if (@backingInt(profile.id) != index) {
        @compileError(profile.name ++ ": `units` must be ordered like UnitProfileId");
    }
    if (profile.models_min == 0) @compileError(profile.name ++ ": models_min is 0");
    if (profile.models_min > profile.models_max) {
        @compileError(profile.name ++ ": models_min exceeds models_max");
    }
    if (!isTargetNumber(profile.armour)) @compileError(profile.name ++ ": armour not 2..6");
    if (profile.evade) |evade| {
        if (!isTargetNumber(evade)) @compileError(profile.name ++ ": evade not 2..6");
    }
    if (profile.supply.len == 0) @compileError(profile.name ++ ": supply profile is empty");
    if (profile.supply[0].models_min != 1) {
        @compileError(profile.name ++ ": supply profile must start at 1 model");
    }
    for (profile.supply[1..], profile.supply[0 .. profile.supply.len - 1]) |bracket, previous| {
        if (bracket.models_min <= previous.models_min) {
            @compileError(profile.name ++ ": supply brackets must ascend by models_min");
        }
    }
    for (profile.weapons) |weapon| {
        if (!isTargetNumber(weapon.hit)) @compileError(profile.name ++ ": weapon hit not 2..6");
    }
}

fn isTargetNumber(value: u8) bool {
    return value >= 2 and value <= 6;
}

test "units are indexed by id" {
    for (units, 0..) |profile, index| {
        try std.testing.expectEqual(index, @backingInt(profile.id));
    }
    try std.testing.expectEqualStrings("Marauder", units[@backingInt(UnitProfileId.marauder)].name);
}
