//! Content data as a given rules version prints it (ADR-0003): the one place that picks a
//! version's tables.

const std = @import("std");
const data = @import("data");
const RulesVersion = @import("rules_version.zig").RulesVersion;

/// `data` does not export it by name.
pub const Weapon = @typeInfo(@FieldType(data.UnitProfile, "weapons")).pointer.child;

/// Each table is indexed by its id.
pub const Tables = struct {
    units: []const data.UnitProfile,
    faction_cards: []const data.FactionCard,
    tactical_cards: []const data.TacticalCard,
    creep_cards: []const data.CreepCard,
    deployment_cards: []const data.DeploymentCard,
    mission_cards: []const data.MissionCard,
};

const tables_v2026_12: Tables = .{
    .units = &data.units,
    .faction_cards = &data.faction_cards,
    .tactical_cards = &data.tactical_cards,
    .creep_cards = &data.creep_cards,
    .deployment_cards = &data.deployment_cards,
    .mission_cards = &data.mission_cards,
};

pub fn tables(version: RulesVersion) *const Tables {
    return switch (version) {
        .v2026_12 => &tables_v2026_12,
    };
}

pub fn unitProfile(version: RulesVersion, id: data.UnitProfileId) *const data.UnitProfile {
    return &tables(version).units[@backingInt(id)];
}

pub fn factionCard(version: RulesVersion, id: data.FactionCardId) *const data.FactionCard {
    return &tables(version).faction_cards[@backingInt(id)];
}

pub fn tacticalCard(version: RulesVersion, id: data.TacticalCardId) *const data.TacticalCard {
    return &tables(version).tactical_cards[@backingInt(id)];
}

pub fn creepCard(version: RulesVersion, id: data.CreepCardId) *const data.CreepCard {
    return &tables(version).creep_cards[@backingInt(id)];
}

pub fn deploymentCard(
    version: RulesVersion,
    id: data.DeploymentCardId,
) *const data.DeploymentCard {
    return &tables(version).deployment_cards[@backingInt(id)];
}

pub fn missionCard(version: RulesVersion, id: data.MissionCardId) *const data.MissionCard {
    return &tables(version).mission_cards[@backingInt(id)];
}

test "the current version holds the newest data" {
    const current = tables(.current);
    try std.testing.expectEqual(data.units.len, current.units.len);
    try std.testing.expectEqualStrings("Marauder", unitProfile(.current, .marauder).name);
}

test "every lookup returns the id asked for, in every live version" {
    for (std.enums.values(RulesVersion)) |version| {
        if (@backingInt(version) < @backingInt(RulesVersion.oldest_supported)) continue;
        try expectIds(version, data.UnitProfileId, unitProfile);
        try expectIds(version, data.FactionCardId, factionCard);
        try expectIds(version, data.TacticalCardId, tacticalCard);
        try expectIds(version, data.CreepCardId, creepCard);
        try expectIds(version, data.DeploymentCardId, deploymentCard);
        try expectIds(version, data.MissionCardId, missionCard);
    }
}

fn expectIds(version: RulesVersion, comptime Id: type, comptime lookup: anytype) !void {
    for (std.enums.values(Id)) |id| {
        try std.testing.expectEqual(id, lookup(version, id).id);
    }
}
