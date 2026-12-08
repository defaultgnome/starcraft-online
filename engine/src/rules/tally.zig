//! The changes to one Characteristic, in the order of R-046: printed, upgrades, the sum of
//! modifiers, the highest BUFF, the highest DEBUFF, the clamp. Questions carry one, and the
//! arithmetic in `characteristics.zig` reads it.

const std = @import("std");
const ids = @import("../ids.zig");

/// Rules 3.4: no Target Number goes below 2+ or above 6+.
pub const target_number_min = 2;
pub const target_number_max = 6;

/// The changes to one Characteristic. Positive is better for its Unit, so a bonus lowers a
/// Target Number and raises a value.
pub const Tally = struct {
    /// Whose Characteristic is asked, for a card's passive; null for a weapon's or a roll's.
    unit: ?ids.UnitId = null,
    modifier: i16 = 0,
    buff: u8 = 0,
    debuff: u8 = 0,

    pub fn addModifier(tally: *Tally, amount: i8) void {
        tally.modifier +|= amount;
    }

    pub fn addBuff(tally: *Tally, amount: u8) void {
        tally.buff = @max(tally.buff, amount);
    }

    pub fn addDebuff(tally: *Tally, amount: u8) void {
        tally.debuff = @max(tally.debuff, amount);
    }

    pub fn value(tally: Tally, printed: u8) u8 {
        const changed = @as(i32, printed) + tally.modifier + tally.buff - tally.debuff;
        return @intCast(std.math.clamp(changed, 0, std.math.maxInt(u8)));
    }

    pub fn targetNumber(tally: Tally, printed: u8) u8 {
        return clampTargetNumber(tally.unclamped(printed));
    }

    pub fn unclamped(tally: Tally, printed: u8) i32 {
        return @as(i32, printed) - tally.modifier - tally.buff + tally.debuff;
    }
};

pub fn clampTargetNumber(value: i32) u8 {
    return @intCast(std.math.clamp(value, target_number_min, target_number_max));
}
