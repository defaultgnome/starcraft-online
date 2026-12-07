//! What a Unit carries with its upgrades. Today: no weapons, and the printed Hit Points.

const data = @import("data");
const content = @import("../content.zig");
const effect = @import("../effect.zig");

/// Hard limit: weapon slots of one Unit; the data has at most 3 weapons and 2 upgrades.
pub const weapon_slot_count_max = 8;

pub const Loadout = struct {
    weapons: [weapon_slot_count_max]WeaponSlot,
    count: u8,
    hit_points: u8,
    supply_override: ?u8,
};

pub const WeaponSlot = struct {
    weapon: content.Weapon,
    keywords_added: [4]effect.WeaponKeyword,
    /// One bit per Model.
    carriers: u32,
    sidearm: bool,
    upgrade: ?data.UpgradeId,
};

pub fn loadout(
    profile: *const data.UnitProfile,
    upgrades: []const data.UpgradeId,
    model_count: u8,
) Loadout {
    _ = upgrades;
    _ = model_count;
    return .{
        .weapons = undefined,
        .count = 0,
        .hit_points = profile.hit_points,
        .supply_override = null,
    };
}
