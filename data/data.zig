//! Content data of the newest rules version, embedded at build time with comptime `@import`.
//! Older versions will resolve through `overrides/<version>/` once a second version exists.
//! Each table is indexed by its id: `units[@backingInt(id)].id == id`.

const std = @import("std");
const ability_text = @import("ability_text.zig");
const creep_card = @import("creep_card.zig");
const deployment_card = @import("deployment_card.zig");
const faction_card = @import("faction_card.zig");
const map = @import("map.zig");
const mission_card = @import("mission_card.zig");
const tactical_card = @import("tactical_card.zig");
const unit_profile = @import("unit_profile.zig");
const virus_card = @import("virus_card.zig");

pub const AbilityId = @import("ability_id.zig").AbilityId;
pub const AbilityText = ability_text.AbilityText;
pub const ArmySlot = @import("army_slots.zig").ArmySlot;
pub const CombatTag = unit_profile.CombatTag;
pub const CreepCard = creep_card.CreepCard;
pub const CreepCardId = creep_card.CreepCardId;
pub const DeploymentCard = deployment_card.DeploymentCard;
pub const DeploymentCardId = deployment_card.DeploymentCardId;
pub const engagement_scale = @import("engagement_scale.zig");
pub const EngagementScale = engagement_scale.EngagementScale;
pub const FactionCard = faction_card.FactionCard;
pub const FactionCardId = faction_card.FactionCardId;
pub const Map = map.Map;
pub const MapId = @import("map_id.zig").MapId;
pub const MissionCard = mission_card.MissionCard;
pub const MissionCardId = mission_card.MissionCardId;
pub const TacticalCard = tactical_card.TacticalCard;
pub const TacticalCardId = tactical_card.TacticalCardId;
pub const UnitProfile = unit_profile.UnitProfile;
pub const UnitProfileId = unit_profile.UnitProfileId;
pub const UpgradeId = @import("upgrade.zig").UpgradeId;
pub const VirusCard = virus_card.VirusCard;
pub const VirusCardId = virus_card.VirusCardId;
pub const WeaponId = @import("weapon_id.zig").WeaponId;
pub const blast_template_inches = @import("weapon.zig").blast_template_inches;
pub const flamer_template_length_inches = @import("weapon.zig").flamer_template_length_inches;
pub const flamer_template_narrow_inches = @import("weapon.zig").flamer_template_narrow_inches;
pub const flamer_template_wide_inches = @import("weapon.zig").flamer_template_wide_inches;

/// What the browser loads as `data-<rules_version>.json`.
pub const ContentData = struct {
    /// Label of the rules version, e.g. "2026.12.0".
    rules_version: []const u8,
    units: []const UnitProfile,
    faction_cards: []const FactionCard,
    tactical_cards: []const TacticalCard,
    creep_cards: []const CreepCard,
    virus_cards: []const VirusCard,
    deployment_cards: []const DeploymentCard,
    mission_cards: []const MissionCard,
    maps: []const ContentMap,
};

/// A map as the browser loads it: `Map` with its id. Not named `Map` in the generated TS, which
/// would shadow JS `Map`.
pub const ContentMap = struct {
    id: MapId,
    name: []const u8,
    /// 1/100 inch.
    width: i32,
    height: i32,
    terrain: []const map.Terrain,
};

pub const units = [_]UnitProfile{
    @import("units/terran/marine.zon"),
    @import("units/terran/marauder.zon"),
    @import("units/terran/medic.zon"),
    @import("units/terran/jim_raynor.zon"),
    @import("units/terran/raynors_raider.zon"),
    @import("units/terran/goliath.zon"),
    @import("units/terran/siege_tank.zon"),
    @import("units/terran/nova_stealth.zon"),
    @import("units/terran/nova_assault.zon"),
    @import("units/terran/spec_ops_marauder.zon"),
    @import("units/terran/raven.zon"),
    @import("units/zerg/zergling.zon"),
    @import("units/zerg/raptor.zon"),
    @import("units/zerg/swarmling.zon"),
    @import("units/zerg/kerrigan_swarm_raptor.zon"),
    @import("units/zerg/roach.zon"),
    @import("units/zerg/vile.zon"),
    @import("units/zerg/corpser.zon"),
    @import("units/zerg/hydralisk.zon"),
    @import("units/zerg/queen.zon"),
    @import("units/zerg/kerrigan.zon"),
    @import("units/zerg/ravager.zon"),
    @import("units/zerg/zagara.zon"),
    @import("units/zerg/defiler.zon"),
    @import("units/zerg/vileling.zon"),
    @import("units/zerg/bile_launcher.zon"),
    @import("units/protoss/zealot.zon"),
    @import("units/protoss/praetor_guard.zon"),
    @import("units/protoss/stalker.zon"),
    @import("units/protoss/sentry.zon"),
    @import("units/protoss/adept.zon"),
    @import("units/protoss/artanis.zon"),
    @import("units/protoss/immortal.zon"),
    @import("units/protoss/zeratul.zon"),
    @import("units/protoss/nerazim_watchers.zon"),
    @import("units/protoss/tassadar.zon"),
    @import("units/protoss/high_templar.zon"),
    @import("units/protoss/twilight_templar.zon"),
    @import("units/terran/auto_turret.zon"),
    @import("units/terran/holo_decoy.zon"),
    @import("units/terran/point_defense_drone.zon"),
    @import("units/terran/sabotage_drone.zon"),
    @import("units/zerg/roachling.zon"),
    @import("units/zerg/omega_worm.zon"),
    @import("units/protoss/pylon.zon"),
    @import("units/terran/tauren_marine.zon"),
    @import("units/terran/firebat.zon"),
    @import("units/protoss/alarak.zon"),
    @import("units/protoss/tal_darim_pylon.zon"),
    @import("units/protoss/slayer.zon"),
    @import("units/protoss/reaver.zon"),
    @import("units/protoss/scarab.zon"),
    @import("units/protoss/solarite_scarab.zon"),
    @import("units/protoss/phasing_scarab.zon"),
    @import("units/zerg/stukov.zon"),
    @import("units/zerg/infested_marine.zon"),
    @import("units/zerg/infested_trooper.zon"),
    @import("units/zerg/infested_missile_turret.zon"),
};

pub const faction_cards = [_]FactionCard{
    @import("cards/faction/terran/terran_armed_forces.zon"),
    @import("cards/faction/terran/raynors_raiders.zon"),
    @import("cards/faction/terran/nova_covert_ops.zon"),
    @import("cards/faction/zerg/zerg_swarm.zon"),
    @import("cards/faction/zerg/kerrigans_swarm.zon"),
    @import("cards/faction/zerg/zagaras_swarm.zon"),
    @import("cards/faction/protoss/khalai.zon"),
    @import("cards/faction/protoss/daelaam.zon"),
    @import("cards/faction/protoss/nerazim.zon"),
    @import("cards/faction/protoss/templar_caste.zon"),
    @import("cards/faction/protoss/tal_darim.zon"),
    @import("cards/faction/zerg/stukovs_forces.zon"),
};

pub const tactical_cards = [_]TacticalCard{
    @import("cards/tactical/terran/barracks.zon"),
    @import("cards/tactical/terran/barracks_tech_lab.zon"),
    @import("cards/tactical/terran/barracks_proxy.zon"),
    @import("cards/tactical/terran/academy.zon"),
    @import("cards/tactical/terran/engineering_bay.zon"),
    @import("cards/tactical/terran/supply_depot.zon"),
    @import("cards/tactical/terran/dropship.zon"),
    @import("cards/tactical/terran/orbital_command.zon"),
    @import("cards/tactical/terran/factory.zon"),
    @import("cards/tactical/terran/armory.zon"),
    @import("cards/tactical/terran/factory_tech_lab.zon"),
    @import("cards/tactical/terran/vanadium_plating.zon"),
    @import("cards/tactical/zerg/spawning_pool.zon"),
    @import("cards/tactical/zerg/spawning_pool_six_pool.zon"),
    @import("cards/tactical/zerg/roach_warren.zon"),
    @import("cards/tactical/zerg/hydralisk_den.zon"),
    @import("cards/tactical/zerg/evolution_chamber.zon"),
    @import("cards/tactical/zerg/hatchery.zon"),
    @import("cards/tactical/zerg/lair.zon"),
    @import("cards/tactical/zerg/overseer.zon"),
    @import("cards/tactical/zerg/overlord.zon"),
    @import("cards/tactical/zerg/cocoon.zon"),
    @import("cards/tactical/zerg/defiler_mound.zon"),
    @import("cards/tactical/protoss/gateway.zon"),
    @import("cards/tactical/protoss/gate_chronoboosted.zon"),
    @import("cards/tactical/protoss/warp_gate.zon"),
    @import("cards/tactical/protoss/warp_prism.zon"),
    @import("cards/tactical/protoss/nexus.zon"),
    @import("cards/tactical/protoss/overcharged_nexus.zon"),
    @import("cards/tactical/protoss/forge.zon"),
    @import("cards/tactical/protoss/observer.zon"),
    @import("cards/tactical/protoss/power_field.zon"),
    @import("cards/tactical/protoss/twilight_council.zon"),
    @import("cards/tactical/protoss/robotics_facility.zon"),
    @import("cards/tactical/protoss/void_seeker.zon"),
    @import("cards/tactical/protoss/templar_archives.zon"),
    @import("cards/tactical/terran/barracks_reactor.zon"),
    @import("cards/tactical/protoss/robotics_support_bay.zon"),
    @import("cards/tactical/zerg/infested_barracks.zon"),
    @import("cards/tactical/zerg/infested_command_center.zon"),
    @import("cards/tactical/zerg/hive.zon"),
};

pub const creep_cards = [_]CreepCard{
    @import("cards/creep/accelerating_creep.zon"),
    @import("cards/creep/malignant_creep.zon"),
    @import("cards/creep/reactive_creep.zon"),
};

pub const virus_cards = [_]VirusCard{
    @import("cards/virus/healing_pathogen.zon"),
    @import("cards/virus/weighted_pustule.zon"),
    @import("cards/virus/hungering_infestation.zon"),
};

pub const deployment_cards = [_]DeploymentCard{
    @import("cards/deployment/acropolis.zon"),
    @import("cards/deployment/breach.zon"),
    @import("cards/deployment/gauntlet.zon"),
    @import("cards/deployment/proving_grounds.zon"),
    @import("cards/deployment/typhoon.zon"),
    @import("cards/deployment/one_bridge_too_close.zon"),
    @import("cards/deployment/meeting_engagement.zon"),
    @import("cards/deployment/abandoned_camp.zon"),
    @import("cards/deployment/agria_valley.zon"),
    @import("cards/deployment/char_plains.zon"),
    @import("cards/deployment/dirt_side.zon"),
    @import("cards/deployment/frontier.zon"),
    @import("cards/deployment/power_lines.zon"),
    @import("cards/deployment/blood_bath.zon"),
    @import("cards/deployment/the_long_march_for_aiur.zon"),
};

pub const mission_cards = [_]MissionCard{
    @import("cards/mission/artefact_hunt.zon"),
    @import("cards/mission/divide_and_conquer.zon"),
    @import("cards/mission/supply_drop.zon"),
    @import("cards/mission/fire_in_the_sky.zon"),
    @import("cards/mission/frontlines.zon"),
    @import("cards/mission/gather_the_resources.zon"),
    @import("cards/mission/hold_position.zon"),
    @import("cards/mission/artefact_hunt_skirmish.zon"),
    @import("cards/mission/divide_and_conquer_skirmish.zon"),
    @import("cards/mission/supply_drop_skirmish.zon"),
    @import("cards/mission/fire_in_the_sky_skirmish.zon"),
    @import("cards/mission/frontlines_skirmish.zon"),
    @import("cards/mission/gather_the_resources_skirmish.zon"),
    @import("cards/mission/hold_position_skirmish.zon"),
    @import("cards/mission/media_blitz.zon"),
    @import("cards/mission/media_blitz_skirmish.zon"),
};

/// Battlefield maps (`maps/*.zon`), indexed by `MapId`. Each file is named by its tag, so the
/// order of neither list matters. A map saved by the map builder ships once it has a tag there and
/// a line here.
pub const maps = std.enums.directEnumArray(MapId, Map, 0, .{
    .hollowmere_divide = @import("maps/hollowmere_divide.zon"),
    .default_skirmish = @import("maps/default_skirmish.zon"),
});

pub const content_maps: [maps.len]ContentMap = blk: {
    var entries: [maps.len]ContentMap = undefined;
    for (&entries, maps, 0..) |*entry, source, index| entry.* = .{
        .id = @fromBackingInt(index),
        .name = source.name,
        .width = source.width,
        .height = source.height,
        .terrain = source.terrain,
    };
    break :blk entries;
};

comptime {
    @setEvalBranchQuota(1_000_000);
    checkIndexed(UnitProfileId, &units);
    checkIndexed(FactionCardId, &faction_cards);
    checkIndexed(TacticalCardId, &tactical_cards);
    checkIndexed(CreepCardId, &creep_cards);
    checkIndexed(VirusCardId, &virus_cards);
    checkIndexed(DeploymentCardId, &deployment_cards);
    checkIndexed(MissionCardId, &mission_cards);
    for (deployment_cards) |card| checkDeployment(card);
    for (mission_cards) |card| checkMission(card);
    for (units) |profile| checkProfile(profile);
    checkAbilityKinds();
}

/// Every id has exactly one entry, at the index of its id.
fn checkIndexed(comptime Id: type, comptime table: anytype) void {
    const id_count = @typeInfo(Id).@"enum".field_names.len;
    if (table.len != id_count) @compileError("every " ++ @typeName(Id) ++ " needs one file");
    for (table, 0..) |entry, index| {
        if (@backingInt(entry.id) != index) {
            @compileError(entry.name ++ ": table must be ordered like " ++ @typeName(Id));
        }
    }
}

fn checkProfile(comptime profile: UnitProfile) void {
    if (!isTargetNumber(profile.armour)) @compileError(profile.name ++ ": armour not 2..6");
    if (profile.evade) |evade| {
        if (!isTargetNumber(evade)) @compileError(profile.name ++ ": evade not 2..6");
    }
    checkComposition(profile);
    checkSupply(profile);
    for (profile.weapons) |weapon| checkWeapon(profile.name, weapon);
    for (profile.upgrades) |upgrade| {
        if (upgrade.cost_minerals.len != profile.composition.len) {
            @compileError(profile.name ++ ": " ++ upgrade.name ++ " needs one cost per option");
        }
        for (upgrade.effects) |effect| switch (effect) {
            .replace_weapon => |replace| checkWeapon(profile.name, replace.weapon),
            .add_weapon => |weapon| checkWeapon(profile.name, weapon),
            else => {},
        };
    }
}

fn checkComposition(comptime profile: UnitProfile) void {
    if (profile.composition.len == 0) @compileError(profile.name ++ ": no Composition Option");
    if (profile.composition[0].models == 0) @compileError(profile.name ++ ": option of 0 models");
    for (profile.composition[1..], profile.composition[0 .. profile.composition.len - 1]) |
        option,
        previous,
    | {
        if (option.models <= previous.models) {
            @compileError(profile.name ++ ": Composition Options must ascend by models");
        }
    }
}

fn checkSupply(comptime profile: UnitProfile) void {
    if (profile.supply.len == 0) @compileError(profile.name ++ ": supply profile is empty");
    if (profile.supply[0].models_min != 1) {
        @compileError(profile.name ++ ": supply profile must start at 1 model");
    }
    for (profile.supply[1..], profile.supply[0 .. profile.supply.len - 1]) |bracket, previous| {
        if (bracket.models_min <= previous.models_min) {
            @compileError(profile.name ++ ": supply brackets must ascend by models_min");
        }
    }
}

fn checkWeapon(comptime unit_name: []const u8, comptime weapon: unit_profile.Weapon) void {
    if (!isTargetNumber(weapon.hit)) @compileError(unit_name ++ ": " ++ weapon.name ++ " hit");
}

/// Cards sharing an ability id print the same kind, which the engine's implementation has.
fn checkAbilityKinds() void {
    var kinds: [@typeInfo(AbilityId).@"enum".field_names.len]?AbilityText.Kind = @splat(null);
    for (units) |profile| {
        for (profile.abilities) |ability| noteKind(&kinds, ability);
        for (profile.upgrades) |upgrade| {
            if (upgrade.ability) |ability| noteKind(&kinds, ability);
        }
    }
    for (faction_cards) |card| for (card.abilities) |ability| noteKind(&kinds, ability);
    for (tactical_cards) |card| for (card.abilities) |ability| noteKind(&kinds, ability);
    for (creep_cards) |card| for (card.abilities) |ability| noteKind(&kinds, ability);
    for (virus_cards) |card| for (card.abilities) |ability| noteKind(&kinds, ability);
}

fn noteKind(comptime kinds: []?AbilityText.Kind, comptime ability: AbilityText) void {
    const index = @backingInt(ability.id);
    if (kinds[index]) |kind| {
        if (kind != ability.kind) @compileError(ability.name ++ ": printed with two kinds");
    } else {
        kinds[index] = ability.kind;
    }
}

/// Entry Edges lie along the battlefield's edges and markers lie on it. Standard cards place all
/// five Mission Markers, Skirmish cards only Markers 1, 2 and 5.
fn checkDeployment(comptime card: DeploymentCard) void {
    if (card.entry_edges.len == 0) @compileError(card.name ++ ": no Entry Edge");
    var colours_seen: [2]bool = .{ false, false };
    for (card.entry_edges) |edge| {
        colours_seen[@backingInt(edge.colour)] = true;
        const edge_length = switch (edge.side) {
            .top, .bottom => card.battlefield_width_inches,
            .left, .right => card.battlefield_height_inches,
        };
        if (edge.from_inches >= edge.to_inches) @compileError(card.name ++ ": empty Entry Edge");
        if (edge.to_inches > edge_length) @compileError(card.name ++ ": Entry Edge off the edge");
    }
    if (!colours_seen[0] or !colours_seen[1]) {
        @compileError(card.name ++ ": both Colours need an Entry Edge");
    }
    for (card.mission_markers, 1..) |maybe_marker, number| {
        const placed = switch (card.engagement_scale) {
            .standard => true,
            .skirmish => number != 3 and number != 4,
        };
        if ((maybe_marker != null) != placed) {
            @compileError(card.name ++ ": wrong Mission Markers for its Engagement Scale");
        }
        const marker = maybe_marker orelse continue;
        if (marker.x_inches > card.battlefield_width_inches) {
            @compileError(card.name ++ ": Mission Marker off the battlefield");
        }
        if (marker.y_inches > card.battlefield_height_inches) {
            @compileError(card.name ++ ": Mission Marker off the battlefield");
        }
    }
}

fn checkMission(comptime card: MissionCard) void {
    if (card.game_length_rounds == 0) @compileError(card.name ++ ": Game Length of 0 Rounds");
    if (card.starting_supply == 0) @compileError(card.name ++ ": Starting Supply of 0");
    if (card.instant_win_lead_vp) |lead| {
        if (lead == 0) @compileError(card.name ++ ": instant win at a 0 VP lead");
    }
}

fn isTargetNumber(value: u8) bool {
    return value >= 2 and value <= 6;
}

test "tables are indexed by id" {
    for (units, 0..) |profile, index| {
        try std.testing.expectEqual(index, @backingInt(profile.id));
    }
    try std.testing.expectEqualStrings("Marauder", units[@backingInt(UnitProfileId.marauder)].name);
    const barracks = tactical_cards[@backingInt(TacticalCardId.barracks)];
    try std.testing.expectEqualStrings("Barracks", barracks.name);
    const typhoon = deployment_cards[@backingInt(DeploymentCardId.typhoon)];
    try std.testing.expectEqual(48, typhoon.mission_markers[2].?.x_inches);
    try std.testing.expectEqual(30, typhoon.mission_markers[2].?.y_inches);
    const power_lines = deployment_cards[@backingInt(DeploymentCardId.power_lines)];
    try std.testing.expectEqual(null, power_lines.mission_markers[3]);
    try std.testing.expectEqual(30, power_lines.mission_markers[4].?.y_inches);
    const supply_drop = mission_cards[@backingInt(MissionCardId.supply_drop)];
    try std.testing.expectEqual(12, supply_drop.instant_win_lead_vp.?);
    try std.testing.expectEqual(.deactivated, supply_drop.mission_markers_start);
}

test "the Standard map shows as Default_Standard" {
    const standard = maps[@backingInt(MapId.hollowmere_divide)];
    try std.testing.expectEqualStrings("Default_Standard", standard.name);
}

test "the Skirmish map is 36 by 36 inches" {
    const skirmish = maps[@backingInt(MapId.default_skirmish)];
    try std.testing.expectEqualStrings("Default_Skirmish", skirmish.name);
    try std.testing.expectEqual(3600, skirmish.width);
    try std.testing.expectEqual(3600, skirmish.height);
}

test "a Summoned Unit card has no slot and costs nothing" {
    for (units) |profile| {
        try std.testing.expectEqual(profile.summoned, profile.slot == null);
        if (!profile.summoned) continue;
        for (profile.composition) |option| try std.testing.expectEqual(0, option.cost_minerals);
        for (profile.supply) |bracket| try std.testing.expectEqual(0, bracket.supply);
    }
}

test "a card that prints Structure counts for 0 Supply" {
    for (units) |profile| {
        for (profile.abilities) |printed| {
            if (printed.id != .structure) continue;
            for (profile.supply) |bracket| try std.testing.expectEqual(0, bracket.supply);
        }
    }
}
