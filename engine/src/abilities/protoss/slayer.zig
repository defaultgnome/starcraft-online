//! Abilities the Slayer Unit prints: add one here. `todo` marks an ability not written yet.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const characteristics = @import("../../rules/characteristics.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const shared = @import("shared.zig");

/// In 1/100 inch.
const seek_distance = 1200;

/// The player's choice rides on the PLACE's path (`LeaderPath.towards`, judged in
/// `abilities/place.zig`); the Effect it leaves is read here.
pub const bloodshard_blink: Ability = .{ .kind = .passive, .answer = blinkAnswer };
pub const seek_bloodshed: Ability = .{
    .kind = .reaction,
    .triggers = &.{.supply_reduced},
    .eligible = seekEligible,
    .resolve = seekResolve,
};

/// R-215: BUFF RoA (1) against the Enemy Unit the last PLACE went towards, until the End of the
/// Round.
fn blinkAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .weapon) return;
    const weapon = &question.weapon;
    if (weapon.attacker != holder.effect.unit) return;
    const named = holder.effect.effect.kind.ability_defined[0];
    if (weapon.target == null or weapon.target.? != named) return;
    weapon.rate_of_attack.addBuff(1);
}

/// Another Friendly Unit Within 12" of this one lost Supply, and this one is Unengaged.
fn seekEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const slayer = occasion.owner.unitOrNull() orelse return false;
    const reduced = occasion.trigger.supply_reduced;
    if (!reduced.lost() or reduced.unit == slayer or reduced.owner != occasion.player) return false;
    if (!reader.onBattlefield(slayer) or reader.engaged(slayer)) return false;
    return shared.stoodWithin(reader, slayer, reduced.stood, seek_distance);
}

/// R-123: a Move of its full Speed Directly Towards the Friendly Unit, or the spot it stood at
/// when it was Destroyed.
fn seekResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const slayer = use.owner.unitOrNull().?;
    const reduced = use.trigger.?.supply_reduced;
    const speed = characteristics.speed(&ctx.reader, slayer) orelse return;
    const gone = !ctx.reader.onBattlefield(reduced.unit);
    try ctx.moveDirectly(.{
        .unit = slayer,
        .target = if (gone) .{ .point = nearest(&ctx.reader, slayer, reduced.stood) } else .{
            .unit = reduced.unit,
        },
        .direction = .towards,
        .distance = @as(i32, speed) * geometry.limits.units_per_inch,
    });
}

/// Rules 4.5: the line runs to the circle closest to a Model of the mover.
fn nearest(
    reader: *const Reader,
    slayer: ids.UnitId,
    stood: []const geometry.Circle,
) geometry.Point {
    var best = stood[0].centre;
    var best_gap: i64 = std.math.maxInt(i64);
    for (reader.unit(slayer).models) |model| {
        for (stood) |circle| {
            const dx: i64 = circle.centre.x - model.position.x;
            const dy: i64 = circle.centre.y - model.position.y;
            if (dx * dx + dy * dy >= best_gap) continue;
            best_gap = dx * dx + dy * dy;
            best = circle.centre;
        }
    }
    return best;
}
