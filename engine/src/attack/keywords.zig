//! What weapon and defence keywords do to dice (rules 8.7.4 and Part 11). Pure arithmetic on
//! pools and Target Numbers; `sequence.zig` says when each applies.

const std = @import("std");
const data = @import("data");
const dice = @import("../dice.zig");
const effect = @import("../effect.zig");

const Tag = std.meta.Tag(effect.WeaponKeyword);

/// The value of PRECISION (X), CRITICAL HIT (X), ANTI-EVADE (X), LOCKED IN (X) or CONCENTRATED
/// FIRE (X); null when the weapon does not have it.
pub fn value(held: []const effect.WeaponKeyword, comptime keyword: Tag) ?u8 {
    for (held) |one| {
        if (one == keyword) return @field(one, @tagName(keyword));
    }
    return null;
}

pub fn has(held: []const effect.WeaponKeyword, keyword: Tag) bool {
    for (held) |one| {
        if (one == keyword) return true;
    }
    return false;
}

pub const BurstFire = @FieldType(effect.WeaponKeyword, "burst_fire");

pub fn burstFire(held: []const effect.WeaponKeyword) ?BurstFire {
    for (held) |one| {
        if (one == .burst_fire) return one.burst_fire;
    }
    return null;
}

/// PIERCE replaces the printed Damage against its tag; changes to Damage still count.
pub fn damagePerDie(
    held: []const effect.WeaponKeyword,
    printed: u8,
    changed: u8,
    target_tags: []const data.CombatTag,
) u8 {
    var pierce: ?u8 = null;
    for (held) |one| {
        if (one != .pierce) continue;
        if (std.mem.findScalar(data.CombatTag, target_tags, one.pierce.tag) == null) continue;
        pierce = @max(pierce orelse 0, one.pierce.damage);
    }
    const replaced = pierce orelse return changed;
    const result = @as(i16, replaced) + changed - printed;
    return @intCast(std.math.clamp(result, 0, std.math.maxInt(u8)));
}

/// What Surge and CRITICAL HIT take from an Armour Pool past the Armour Roll.
pub const Bypass = struct {
    moved: u8,
    /// How much of `critical` the pool used up; the rest may go to another pool.
    critical_used: u8,
};

/// Neither moves more dice than the pool holds; DODGE then takes from what would move (FAQ).
pub fn bypass(armour_pool: u8, surge: u8, critical: u8, dodge: u8) Bypass {
    const surged = @min(surge, armour_pool);
    const critical_used = @min(critical, armour_pool - surged);
    return .{ .moved = (surged + critical_used) -| dodge, .critical_used = critical_used };
}

/// ANTI-EVADE worsens the Evade Target Number, never past 6+.
pub fn evadeTargetNumber(evade: u8, anti_evade: u8) u8 {
    return dice.clampTargetNumber(@as(i16, evade) + anti_evade);
}

test "FAQ: Surge and CRITICAL HIT stop at the Armour Pool, then DODGE subtracts" {
    try std.testing.expectEqual(Bypass{ .moved = 2, .critical_used = 0 }, bypass(2, 3, 2, 0));
    try std.testing.expectEqual(Bypass{ .moved = 1, .critical_used = 0 }, bypass(2, 3, 0, 1));
    try std.testing.expectEqual(Bypass{ .moved = 3, .critical_used = 2 }, bypass(5, 1, 2, 0));
    try std.testing.expectEqual(Bypass{ .moved = 0, .critical_used = 0 }, bypass(4, 1, 0, 2));
}

test "FAQ: ANTI-EVADE never takes Evade past 6+" {
    try std.testing.expectEqual(5, evadeTargetNumber(4, 1));
    try std.testing.expectEqual(6, evadeTargetNumber(5, 3));
}

test "PIERCE replaces Damage against its tag only, keeping changes to it" {
    const pierce: effect.WeaponKeyword = .{ .pierce = .{ .tag = .armoured, .damage = 2 } };
    try std.testing.expectEqual(2, damagePerDie(&.{pierce}, 1, 1, &.{.armoured}));
    try std.testing.expectEqual(3, damagePerDie(&.{pierce}, 1, 2, &.{.armoured}));
    try std.testing.expectEqual(1, damagePerDie(&.{pierce}, 1, 1, &.{.light}));
}
