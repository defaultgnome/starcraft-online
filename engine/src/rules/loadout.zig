//! What a Unit carries with its upgrades (rules 9.1.7): which Models have which weapon, its Hit
//! Points and what it counts as against the Supply Pool.

const std = @import("std");
const data = @import("data");
const content = @import("../content.zig");
const effect = @import("../effect.zig");
const keywords = @import("../attack/keywords.zig");
const limits = @import("../geometry.zig").limits;
const lists = @import("../lists.zig");
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const Unit = @import("../unit.zig").Unit;

/// Hard limit: weapon slots of one Unit; a card with all its upgrades needs fewer.
pub const weapon_slot_count_max = 8;
/// Hard limit: keywords upgrades add to one weapon.
pub const keywords_added_count_max = 4;

/// `data` does not export it by name.
const Upgrade = @typeInfo(@FieldType(data.UnitProfile, "upgrades")).pointer.child;

pub const Loadout = struct {
    /// The card's weapons at their card indices, then those upgrades bring.
    weapons: [weapon_slot_count_max]WeaponSlot,
    count: u8,
    hit_points: u8,
    /// Counted against the Supply Pool in place of the Current Supply Value (R-086).
    pool_supply: ?u8,
    /// The Unit is in SIEGE MODE, which decides which weapons it may use (`usableNow`).
    siege_mode: bool = false,

    pub fn slots(carried: *const Loadout) []const WeaponSlot {
        return carried.weapons[0..carried.count];
    }

    /// Part 11, SIEGE MODE: a Unit in SIEGE MODE uses only its Siege weapons, otherwise none.
    pub fn usableNow(carried: *const Loadout, slot: *const WeaponSlot) bool {
        return keywords.has(slot.weapon.keywords, .siege_mode) == carried.siege_mode;
    }

    /// Whether some Model has a weapon of `phase` the Unit may use now.
    pub fn armed(carried: *const Loadout, phase: @FieldType(content.Weapon, "phase")) bool {
        for (carried.slots()) |*slot| {
            if (slot.carriers == 0 or slot.weapon.phase != phase) continue;
            if (carried.usableNow(slot)) return true;
        }
        return false;
    }

    /// A slot's index holds only until an upgrade is lost; a weapon is kept by its id.
    pub fn slotOf(carried: *const Loadout, id: data.WeaponId) ?u8 {
        for (carried.slots(), 0..) |*slot, index| {
            if (slot.weapon.id == id) return @intCast(index);
        }
        return null;
    }
};

pub const WeaponSlot = struct {
    weapon: content.Weapon,
    keywords_added: [keywords_added_count_max]effect.WeaponKeyword,
    keywords_added_count: u8,
    /// One bit per Model; 0 when no Model has it.
    carriers: u32,
    sidearm: bool,
    upgrade: ?data.UpgradeId,
};

/// Whether the card prints the weapon, on the Unit or on any upgrade it lists.
pub fn prints(profile: *const data.UnitProfile, id: data.WeaponId) bool {
    for (profile.weapons) |weapon| {
        if (weapon.id == id) return true;
    }
    for (profile.upgrades) |upgrade| {
        for (upgrade.effects) |change| {
            const brought = switch (change) {
                .add_weapon => |weapon| weapon.id,
                .replace_weapon => |replace| replace.weapon.id,
                .add_hit_points, .set_supply => continue,
                .add_weapon_keyword, .set_surge_tags, .set_surge_dice => continue,
            };
            if (brought == id) return true;
        }
    }
    return false;
}

/// What the Unit carries now. A Unit in Reserves retains its equipment (rules 8.5.5), so the
/// count is the Models it has or would deploy with. This is the one place a Unit's loadout is
/// derived; `loadout` is the list-time primitive.
pub fn ofUnit(version: RulesVersion, unit: *const Unit) Loadout {
    const profile = content.unitProfile(version, unit.profile);
    var carried = loadout(profile, unit.upgrades, unit.modelCount());
    carried.siege_mode = unit.statuses.siege_mode;
    return carried;
}

/// `upgrades` in list order; one the card does not list, or named twice, counts for nothing.
pub fn loadout(
    profile: *const data.UnitProfile,
    upgrades: []const data.UpgradeId,
    model_count: u8,
) Loadout {
    var carried: Loadout = .{
        .weapons = undefined,
        .count = 0,
        .hit_points = profile.hit_points,
        .pool_supply = null,
    };
    const everyone = allModels(model_count);
    for (profile.weapons) |weapon| addSlot(&carried, weapon, everyone, null);
    var specialist_count: u8 = 0;
    for (upgrades, 0..) |_, index| {
        const upgrade = taken(profile, upgrades, index) orelse continue;
        var mask = everyone;
        if (upgrade.specialist) {
            mask = specialistMask(model_count, specialist_count);
            specialist_count += 1;
        }
        applyWeapons(&carried, upgrade, mask);
    }
    // After every weapon is there: an upgrade may change one that a later upgrade brings.
    for (upgrades, 0..) |_, index| {
        const upgrade = taken(profile, upgrades, index) orelse continue;
        applyChanges(&carried, upgrade);
    }
    return carried;
}

/// The Specialist upgrade the Model carries, or null.
pub fn specialistOf(
    profile: *const data.UnitProfile,
    upgrades: []const data.UpgradeId,
    model_count: u8,
    model: u8,
) ?data.UpgradeId {
    if (model >= @min(model_count, limits.unit_model_count_max)) return null;
    var specialist_count: u8 = 0;
    for (upgrades, 0..) |_, index| {
        const upgrade = taken(profile, upgrades, index) orelse continue;
        if (!upgrade.specialist) continue;
        const mask = specialistMask(model_count, specialist_count);
        if (mask >> @intCast(model) == 1) return upgrade.id;
        specialist_count += 1;
    }
    return null;
}

/// The card's upgrade that `upgrades[index]` names for the first time.
fn taken(
    profile: *const data.UnitProfile,
    upgrades: []const data.UpgradeId,
    index: usize,
) ?*const Upgrade {
    const id = upgrades[index];
    if (std.mem.findScalar(data.UpgradeId, upgrades[0..index], id) != null) return null;
    return lists.findUpgrade(profile, id);
}

/// R-045: the last Model for the first Specialist upgrade, the one before it for the next.
fn specialistMask(model_count: u8, earlier_count: u8) u32 {
    const held = @min(model_count, limits.unit_model_count_max);
    if (earlier_count >= held) return 0;
    return @as(u32, 1) << @intCast(held - 1 - earlier_count);
}

/// A view from outside may claim more Models than a Unit has; the mask stops at the limit.
fn allModels(model_count: u8) u32 {
    comptime std.debug.assert(limits.unit_model_count_max == @bitSizeOf(u32));
    if (model_count >= limits.unit_model_count_max) return std.math.maxInt(u32);
    return (@as(u32, 1) << @intCast(model_count)) - 1;
}

fn applyWeapons(carried: *Loadout, upgrade: *const Upgrade, mask: u32) void {
    for (upgrade.effects) |change| switch (change) {
        .add_weapon => |weapon| addSlot(carried, weapon, mask, upgrade.id),
        .replace_weapon => |replace| {
            // Only the Models that had the named weapon trade it.
            var traded: u32 = 0;
            for (carried.weapons[0..carried.count]) |*slot| {
                if (slot.weapon.id != replace.replaced) continue;
                traded |= slot.carriers & mask;
                slot.carriers &= ~mask;
            }
            addSlot(carried, replace.weapon, traded, upgrade.id);
        },
        .add_hit_points => |added| carried.hit_points +|= added,
        .set_supply => |supply| carried.pool_supply = supply,
        .add_weapon_keyword, .set_surge_tags, .set_surge_dice => {},
    };
}

fn applyChanges(carried: *Loadout, upgrade: *const Upgrade) void {
    for (upgrade.effects) |change| switch (change) {
        .add_weapon_keyword => |added| {
            for (carried.weapons[0..carried.count]) |*slot| {
                if (slot.weapon.id != added.weapon) continue;
                addKeyword(slot, added.keyword);
            }
        },
        .set_surge_tags => |set| {
            for (carried.weapons[0..carried.count]) |*slot| {
                if (slot.weapon.id != set.weapon) continue;
                slot.weapon.surge_tags = set.tags;
            }
        },
        .set_surge_dice => |set| {
            for (carried.weapons[0..carried.count]) |*slot| {
                if (slot.weapon.id != set.weapon) continue;
                slot.weapon.surge_dice = set.dice;
            }
        },
        .add_weapon, .replace_weapon, .add_hit_points, .set_supply => {},
    };
}

fn addKeyword(slot: *WeaponSlot, keyword: effect.WeaponKeyword) void {
    std.debug.assert(slot.keywords_added_count < keywords_added_count_max);
    slot.keywords_added[slot.keywords_added_count] = keyword;
    slot.keywords_added_count += 1;
    if (keyword == .sidearm) slot.sidearm = true;
}

fn addSlot(carried: *Loadout, weapon: content.Weapon, mask: u32, upgrade: ?data.UpgradeId) void {
    std.debug.assert(carried.count < weapon_slot_count_max);
    carried.weapons[carried.count] = .{
        .weapon = weapon,
        .keywords_added = undefined,
        .keywords_added_count = 0,
        .carriers = mask,
        .sidearm = keywords.has(weapon.keywords, .sidearm),
        .upgrade = upgrade,
    };
    carried.count += 1;
}

fn card(id: data.UnitProfileId) *const data.UnitProfile {
    return content.unitProfile(.current, id);
}

fn expectCarriers(carried: Loadout, id: data.WeaponId, mask: u32) !void {
    for (carried.slots()) |slot| {
        if (slot.weapon.id != id) continue;
        return std.testing.expectEqual(mask, slot.carriers);
    }
    return error.NoSuchWeapon;
}

fn expectNamed(carried: Loadout, id: data.WeaponId) !void {
    for (carried.slots()) |slot| {
        if (slot.weapon.id == id) return;
    }
    return error.NoSuchWeapon;
}

test "R-045 Specialist upgrades go to the last Models, the first listed to the last" {
    const carried = loadout(card(.marine), &.{ .agg_12, .rocket_launcher }, 6);
    // The AGG-12 carrier gives up its rifle; the Rocket Launcher's keeps it.
    try expectCarriers(carried, .c_14_rifle, 0b011111);
    try expectCarriers(carried, .agg_12, 0b100000);
    try expectCarriers(carried, .rocket_launcher, 0b010000);
    try expectCarriers(carried, .strike, 0b111111);
    // The card's weapons keep their indices; upgrade weapons follow.
    try std.testing.expectEqualStrings("C-14 Rifle", carried.weapons[0].weapon.name);
    try std.testing.expectEqualStrings("Strike", carried.weapons[1].weapon.name);
    try std.testing.expect(carried.weapons[3].sidearm);
    try std.testing.expect(!carried.weapons[0].sidearm);
}

test "R-045 the Model carrying each Specialist upgrade is known" {
    const upgrades: []const data.UpgradeId = &.{ .agg_12, .bayonet, .rocket_launcher };
    try std.testing.expectEqual(.agg_12, specialistOf(card(.marine), upgrades, 6, 5));
    try std.testing.expectEqual(.rocket_launcher, specialistOf(card(.marine), upgrades, 6, 4));
    try std.testing.expectEqual(null, specialistOf(card(.marine), upgrades, 6, 0));
    try std.testing.expectEqual(null, specialistOf(card(.marine), upgrades, 6, 6));
}

test "a Unit that never deployed carries the Specialist upgrades of its starting Models" {
    var unit: Unit = .{
        .id = 1,
        .owner = 0,
        .profile = .marine,
        .deployed = false,
        .models = &.{},
        .upgrades = &.{.agg_12},
        .model_count_starting = 6,
    };
    const waiting = ofUnit(.current, &unit);
    const deployed = loadout(card(.marine), &.{.agg_12}, 6);
    try std.testing.expectEqual(deployed.count, waiting.count);
    for (waiting.slots(), deployed.slots()) |held, wanted| {
        try std.testing.expectEqual(wanted.carriers, held.carriers);
    }
    try expectCarriers(waiting, .agg_12, 0b100000);
}

test "an upgrade for every Model replaces the weapon on all of them" {
    const carried = loadout(card(.marine), &.{.bayonet}, 9);
    try expectCarriers(carried, .strike, 0);
    try expectCarriers(carried, .bayonet, 0b111111111);
}

test "upgrades raise Hit Points and add weapon keywords" {
    const marauder = loadout(card(.marauder), &.{ .kinetic_foam, .laser_targeting_systems }, 2);
    try std.testing.expectEqual(6, marauder.hit_points);
    try std.testing.expectEqual(1, marauder.weapons[0].keywords_added_count);
    try std.testing.expectEqual(16, marauder.weapons[0].keywords_added[0].long_range_inches);
    try std.testing.expectEqual(null, marauder.pool_supply);
    // Named twice or not on the card: counted once or not at all.
    const odd = loadout(card(.marauder), &.{ .kinetic_foam, .kinetic_foam, .agg_12 }, 2);
    try std.testing.expectEqual(6, odd.hit_points);
    try std.testing.expectEqual(2, odd.count);
}

test "every card with all its upgrades fits, and every named weapon exists" {
    for (content.tables(.current).units) |profile| {
        var all: [16]data.UpgradeId = undefined;
        for (profile.upgrades, 0..) |upgrade, index| all[index] = upgrade.id;
        const carried = loadout(&profile, all[0..profile.upgrades.len], 32);
        for (profile.upgrades) |upgrade| {
            for (upgrade.effects) |change| switch (change) {
                .replace_weapon => |replace| try expectNamed(carried, replace.replaced),
                .add_weapon_keyword => |added| try expectNamed(carried, added.weapon),
                .set_surge_tags => |set| try expectNamed(carried, set.weapon),
                .set_surge_dice => |set| try expectNamed(carried, set.weapon),
                else => {},
            };
        }
    }
}
