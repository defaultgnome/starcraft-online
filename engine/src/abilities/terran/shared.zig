//! Helpers more than one Terran ability file uses.

const abilities = @import("../../abilities.zig");
const data = @import("data");
const ids = @import("../../ids.zig");
const Ctx = @import("../ctx.zig").Ctx;
const Trigger = @import("../../trigger.zig").Trigger;

/// How near the enemy selected by Optical Flare and Target Lock must be, in 1/100 inch.
pub const selection_distance = 1200;

pub fn leave(ctx: *Ctx, use: abilities.Use, carrier: ids.UnitId) Ctx.Error!void {
    try ctx.addEffect(carrier, .{
        .source = use.ability,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// Whether the Effect is the one this file leaves, and not another of the same source.
pub fn isOwnEffect(holder: abilities.Holder) bool {
    const held = holder.heldEffect() orelse return false;
    return held.kind == .ability_defined;
}

/// An Effect on the active Unit that the source's `answer` reads until the End of the Round.
pub fn rememberOnSelf(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try remember(ctx, use.ability, use.acting_unit.?);
}

pub fn remember(ctx: *Ctx, source: data.AbilityId, unit: ids.UnitId) Ctx.Error!void {
    try ctx.addEffect(unit, .{ .source = source, .kind = .{ .ability_defined = .{ 0, 0 } } });
}

/// The `attack_declared` of the Unit that prints the ability.
pub fn ownAttack(occasion: abilities.Occasion) ?Trigger.Attack {
    const attack = occasion.trigger.attack_declared;
    if (occasion.owner != .unit or occasion.owner.unit != attack.unit) return null;
    return attack;
}
