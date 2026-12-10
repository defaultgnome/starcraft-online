//! Abilities the Immortal Unit prints, upgrades included: add one here.

const abilities = @import("../../abilities.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const reader_file = @import("../reader.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const shared = @import("shared.zig");
const attackOf = shared.attackOf;
const hasWeapon = shared.hasWeapon;
const targetedEligible = shared.targetedEligible;

// Distances in 1/100 inch, as the cards print them.
const for_the_ancients_distance = 800;
const fury_unyielding_distance = 300;

pub const for_the_ancients: Ability = .{ .kind = .passive, .answer = forTheAncientsAnswer };
pub const fury_unyielding: Ability = .{ .kind = .passive, .answer = furyUnyieldingAnswer };
pub const improved_barrier: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = improvedBarrierEligible,
    .resolve = improvedBarrierResolve,
};
pub const shield_overcharge: Ability = .{
    .kind = .passive,
    .triggers = &.{.armour_roll},
    .eligible = shieldOverchargeEligible,
    .on = shieldOverchargeOn,
};
pub const shield_overcharge_reaction: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = overchargeReactionEligible,
    .resolve = overchargeReactionResolve,
};

fn improvedBarrierEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (!targetedEligible(reader, occasion)) return false;
    return reader.hasStatus(occasion.owner.unit, .shielded);
}

fn improvedBarrierResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .damage_max = 1 } });
}

/// The Praetor Guard's own Armour Roll, the first of the Round. A pool whose dice all went past
/// it is no roll. The marker it leaves is asked too, and does nothing.
fn shieldOverchargeEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (occasion.effect != null) return false;
    const guard = occasion.owner.unitOrNull() orelse return false;
    const roll = occasion.trigger.armour_roll;
    if (roll.unit != guard or roll.amount == 0) return false;
    return reader.findEffect(guard, .shield_overcharge) == null;
}

fn shieldOverchargeOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    try ctx.addEffect(occasion.owner.unit, .{
        .source = .shield_overcharge,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
    try ctx.attackModifiers(.{ .guard = .{ .tough = 2 } });
}

fn overchargeReactionEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const immortal = occasion.owner.unitOrNull() orelse return false;
    if (occasion.trigger.armour_roll.unit != immortal) return false;
    return reader.hasStatus(immortal, .shielded);
}

fn overchargeReactionResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .tough = 2 } });
}

fn forTheAncientsAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const attack = attackOf(holder, question) orelse return;
    const attacker = attack.weapon.attacker;
    if (!hasWeapon(reader, attacker, attack.weapon.id, .assault)) return;
    if (reader.unitWithin(attacker, attack.target, for_the_ancients_distance)) return;
    attack.weapon.addKeyword(.{ .precision = 1 });
}

fn furyUnyieldingAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const attack = attackOf(holder, question) orelse return;
    const attacker = attack.weapon.attacker;
    if (!hasWeapon(reader, attacker, attack.weapon.id, .assault)) return;
    if (!reader.isEnemy(attacker, attack.target)) return;
    for (reader.view.markers) |marker| {
        if (!marker.on_battlefield) continue;
        if (!nearPoint(reader, attacker, marker.position)) continue;
        if (!nearPoint(reader, attack.target, marker.position)) continue;
        attack.weapon.addKeyword(.{ .critical_hit = 1 });
        return;
    }
}

/// Any Model within Fury Unyielding's distance of the Mission Marker at `position`.
fn nearPoint(reader: *const Reader, id: ids.UnitId, position: geometry.Point) bool {
    const marker: geometry.Circle = .{
        .centre = position,
        .radius = geometry.limits.marker_radius,
    };
    for (reader.unit(id).models) |model| {
        const circle = reader_file.circleOf(model);
        if (geometry.circlesWithin(circle, marker, fury_unyielding_distance)) return true;
    }
    return false;
}
