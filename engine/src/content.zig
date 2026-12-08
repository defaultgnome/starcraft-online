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

/// The name `version` prints for `id`. Every id has exactly one (checked below).
pub fn weaponName(version: RulesVersion, id: data.WeaponId) []const u8 {
    return switch (version) {
        inline else => |running| weaponNames(running)[@backingInt(id)],
    };
}

/// The id of the weapon `version` prints as `name`, if any.
pub fn weaponIdNamed(version: RulesVersion, name: []const u8) ?data.WeaponId {
    for (std.enums.values(data.WeaponId)) |id| {
        if (std.mem.eql(u8, weaponName(version, id), name)) return id;
    }
    return null;
}

const weapon_id_count = @typeInfo(data.WeaponId).@"enum".field_names.len;

fn weaponNames(comptime version: RulesVersion) *const [weapon_id_count][]const u8 {
    const built = comptime buildWeaponNames(version);
    return &built;
}

/// Stops the build when one id has two names or one name two ids, or an id is unused.
fn buildWeaponNames(comptime version: RulesVersion) [weapon_id_count][]const u8 {
    @setEvalBranchQuota(1_000_000);
    var names: [weapon_id_count][]const u8 = @splat("");
    for (tables(version).units) |profile| {
        for (profile.weapons) |weapon| noteWeapon(&names, weapon);
        for (profile.upgrades) |upgrade| {
            for (upgrade.effects) |effect| switch (effect) {
                .replace_weapon => |replace| noteWeapon(&names, replace.weapon),
                .add_weapon => |weapon| noteWeapon(&names, weapon),
                else => {},
            };
        }
    }
    for (names, 0..) |name, index| {
        if (name.len == 0) {
            @compileError("weapon id is used by no weapon: " ++
                @typeInfo(data.WeaponId).@"enum".field_names[index]);
        }
    }
    return names;
}

fn noteWeapon(names: *[weapon_id_count][]const u8, weapon: Weapon) void {
    const known = names[@backingInt(weapon.id)];
    if (known.len != 0 and !std.mem.eql(u8, known, weapon.name)) {
        @compileError("weapon id has two names: " ++ known ++ " and " ++ weapon.name);
    }
    names[@backingInt(weapon.id)] = weapon.name;
    for (names, 0..) |other, index| {
        if (index == @backingInt(weapon.id)) continue;
        if (std.mem.eql(u8, other, weapon.name)) {
            @compileError("weapon name has two ids: " ++ weapon.name);
        }
    }
}

test "the current version holds the newest data" {
    const current = tables(.current);
    try std.testing.expectEqual(data.units.len, current.units.len);
    try std.testing.expectEqualStrings("Marauder", unitProfile(.current, .marauder).name);
}

test "a weapon id names the weapon it tags" {
    try std.testing.expectEqualStrings("C-14 Rifle", weaponName(.current, .c_14_rifle));
    try std.testing.expectEqualStrings("Quad K12", weaponName(.current, .quad_k12));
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
