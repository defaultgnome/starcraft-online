//! Schema of one Unit Card (rules Part 5.1). Each `units/<faction>/<unit>.zon` file is typed
//! by `UnitProfile`, so the struct is the schema.

const AbilityId = @import("ability_id.zig").AbilityId;

/// One id per unit card. A card's ZON file sets `.id` to its own id.
pub const UnitProfileId = enum {
    marine,
    marauder,
};

pub const UnitProfile = struct {
    id: UnitProfileId,
    name: []const u8,
    faction: Faction,
    slot: ArmySlot,
    /// `null` is the card's null value: the unit cannot move or be repositioned.
    speed_inches: ?u8,
    /// Second split value (e.g. the 7 of 4"/7"), used once a single model remains.
    speed_alone_inches: ?u8 = null,
    /// Target number on a D6 (4 means 4+).
    armour: u8,
    /// Target number on a D6. `null` is the card's null value: no Evade rolls.
    evade: ?u8,
    hit_points: u8,
    shield: ?u8 = null,
    size: u8,
    base_diameter_mm: u8,
    models_min: u8,
    models_max: u8,
    cost_minerals: u16,
    /// Ordered by `models_min`, ascending.
    supply: []const SupplyBracket,
    combat_tags: []const CombatTag,
    weapons: []const Weapon,
    abilities: []const AbilityId = &.{},
};

/// From `models_min` remaining models up, the unit's Current Supply Value is `supply`.
pub const SupplyBracket = struct {
    models_min: u8,
    supply: u8,
};

pub const Faction = enum { terran, zerg, protoss };

pub const ArmySlot = enum { core, elite, support, air, hero };

/// Rules 2.4.2 type tags.
pub const CombatTag = enum { armoured, biological, light, mechanical, psionic, flying, ground };

pub const Weapon = struct {
    name: []const u8,
    phase: Phase,
    range: Range,
    target: Target,
    rate_of_attack: u8,
    /// Target number on a D6 (3 means 3+).
    hit: u8,
    surge_tag: ?CombatTag,
    surge_dice: SurgeDice,
    damage: u8,
    keywords: []const WeaponKeyword = &.{},

    pub const Phase = enum { assault, combat };
    pub const Target = enum { ground, flying, all };
    pub const SurgeDice = enum { d3, d6 };
    pub const Range = union(enum) {
        inches: u8,
        /// "E" on the card: Engagement Range.
        engagement,
        /// "FT" on the card: the flamer template.
        flamer_template,
    };
};

pub const WeaponKeyword = union(enum) {
    /// PIERCE <tag> (n): each die deals `damage` against units with `tag`.
    pierce: Pierce,
    precision: u8,
    sidearm,

    pub const Pierce = struct {
        tag: CombatTag,
        damage: u8,
    };
};
