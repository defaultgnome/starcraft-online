//! What an ability changes about one attack, and Damage dealt outside one. Not written yet.

const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

/// Changes that last as long as the attack waiting on a Reaction.
pub const AttackModifiers = struct {
    /// TOUGH (X) and DODGE (X) of the defender.
    tough: u8 = 0,
    dodge: u8 = 0,
    evade_granted: bool = false,
    evade_modifier: i8 = 0,
    /// An Evade Target Number no modifier changes.
    evade_fixed: ?u8 = null,
    damage_max: ?u8 = null,
    damage_fixed: ?u8 = null,
    /// Keywords the attacker's weapon gains.
    keywords: []const effect.WeaponKeyword = &.{},
};

pub fn attackModifiers(_: *Ctx, _: AttackModifiers) Exec.Error!void {
    @panic("M3-X2a");
}

pub fn redirectAttack(_: *Ctx, _: ids.UnitId) Exec.Error!?Rejection {
    @panic("M3-X2a");
}

pub fn damage(_: *Ctx, _: ids.UnitId, _: u16) Exec.Error!void {
    @panic("M3-X2a");
}

pub fn nonLethalDamageFrom(_: *Ctx, _: ?ids.UnitId, _: ids.UnitId, _: u16) Exec.Error!void {
    @panic("M3-X2a");
}
