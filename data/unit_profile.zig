//! Schema of one Unit Card (rules Part 5.1, 5.2). Each `units/<faction>/<unit>.zon` file is typed
//! by `UnitProfile`, so the struct is the schema.

const AbilityText = @import("ability_text.zig").AbilityText;
const FactionCardId = @import("faction_card_id.zig").FactionCardId;
const Upgrade = @import("upgrade.zig").Upgrade;
const weapon = @import("weapon.zig");

pub const ArmySlot = @import("army_slots.zig").ArmySlot;
pub const CombatTag = weapon.CombatTag;
pub const Faction = @import("faction.zig").Faction;
pub const UnitProfileId = @import("unit_profile_id.zig").UnitProfileId;
pub const Weapon = weapon.Weapon;

pub const UnitProfile = struct {
    id: UnitProfileId,
    name: []const u8,
    faction: Faction,
    /// Release wave of the card (1, 2, 3, …).
    wave: u8,
    /// `null` on a Summoned Unit card.
    slot: ?ArmySlot,
    /// A Summoned Unit card (9.1.9, R-127): an ability brings it in; no Army List may take it.
    summoned: bool = false,
    /// Only one Unit with this card may be in an army.
    unique: bool = false,
    /// The card is a variant of another Unit (Raynor's Raider of Marine): it counts as that Unit
    /// where a card names it.
    variant_of: ?UnitProfileId = null,
    /// The army must use this Faction Card to include the Unit.
    faction_card_required: ?FactionCardId = null,
    /// An army may not include both this Unit and that one.
    exclusive_with: ?UnitProfileId = null,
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
    /// `null` is the card's null value ("-").
    size: ?u8,
    /// The diameter of a round Base; the length of a non-round one (`base_shape`).
    base_diameter_mm: u8,
    /// A Base that is not round: the card prints its length in `base_diameter_mm`.
    base_shape: BaseShape = .round,
    /// Rules 9.1.6 Composition Options, ascending by `models`. An army picks exactly one.
    composition: []const Composition,
    /// Ordered by `models_min`, ascending.
    supply: []const SupplyBracket,
    combat_tags: []const CombatTag,
    weapons: []const Weapon,
    abilities: []const AbilityText = &.{},
    upgrades: []const Upgrade = &.{},
};

/// The shape of a Unit's Base (R-193, R-194).
pub const BaseShape = union(enum) {
    round,
    /// A stadium `base_diameter_mm` long and `width_mm` wide.
    oval: struct { width_mm: u8 },
    /// Two pills `base_diameter_mm` long and `arm_width_mm` wide, crossed at right angles at their
    /// centres.
    cross: struct { arm_width_mm: u8 },
};

/// One Composition Option: field the Unit with `models` models for `cost_minerals`.
pub const Composition = struct {
    models: u8,
    cost_minerals: u16,
};

/// From `models_min` remaining models up, the unit's Current Supply Value is `supply`.
pub const SupplyBracket = struct {
    models_min: u8,
    supply: u8,
};
