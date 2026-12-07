//! Upgrades on the reverse of a Unit Card (rules 5.2, 9.1.7).

const AbilityText = @import("ability_text.zig").AbilityText;
const weapon = @import("weapon.zig");

pub const UpgradeId = @import("upgrade_id.zig").UpgradeId;

pub const Upgrade = struct {
    id: UpgradeId,
    name: []const u8,
    /// One cost per Composition Option of the Unit, in the same order.
    cost_minerals: []const u16,
    /// SPECIALIST: only one nominated model carries it.
    specialist: bool = false,
    /// The ability the upgrade grants, if any.
    ability: ?AbilityText = null,
    effects: []const UpgradeEffect = &.{},
};

/// What an upgrade changes on the Unit's profile. Weapons are named as printed.
pub const UpgradeEffect = union(enum) {
    /// "⇄ FOR <weapon>": the new weapon replaces the named one.
    replace_weapon: ReplaceWeapon,
    add_weapon: weapon.Weapon,
    add_weapon_keyword: AddWeaponKeyword,
    set_surge_tags: SetSurgeTags,
    set_surge_dice: SetSurgeDice,
    add_hit_points: u8,
    /// The Unit counts as this much against the Supply Pool, whatever its model count; its
    /// Current Supply Value is unchanged.
    set_supply: u8,

    pub const ReplaceWeapon = struct {
        replaced: []const u8,
        weapon: weapon.Weapon,
    };
    pub const AddWeaponKeyword = struct {
        weapon: []const u8,
        keyword: weapon.WeaponKeyword,
    };
    pub const SetSurgeTags = struct {
        weapon: []const u8,
        tags: []const weapon.CombatTag,
    };
    pub const SetSurgeDice = struct {
        weapon: []const u8,
        dice: weapon.Weapon.SurgeDice,
    };
};
