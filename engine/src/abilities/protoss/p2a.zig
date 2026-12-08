//! Protoss abilities, batch P2A, one declaration per `AbilityId`.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const ids = @import("../../ids.zig");
const sequence = @import("../../attack/sequence.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;

// Distances in 1/100 inch, as the cards print them.
const hallucination_distance = 400;
const hierarchs_stand_distance = 800;
const psi_lightning_distance = 200;

pub const ground_armor: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = groundEligible,
    .for_unit = rolling,
    .resolve = groundArmorResolve,
};
pub const guardian_shell: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = groundEligible,
    .for_unit = rolling,
    .resolve = guardianShellResolve,
};
pub const hallucination: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = hallucinationEligible,
    .resolve = hallucinationResolve,
};
pub const hierarchs_stand: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = hierarchsStandEligible,
    .resolve = hierarchsStandResolve,
    .redirects = true,
    .intercept = hierarchsStandIntercept,
};
pub const improved_barrier: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = improvedBarrierEligible,
    .resolve = improvedBarrierResolve,
};
pub const plasma_shields: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = plasmaShieldsEligible,
    .for_unit = rolling,
    .resolve = plasmaShieldsResolve,
};
pub const prophetic_vision: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = targetedEligible,
    .resolve = propheticVisionResolve,
};
pub const psi_lightning: Ability = .{
    .kind = .active,
    .check = psiLightningCheck,
    .resolve = psiLightningResolve,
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

fn rolling(trigger: Trigger) ids.UnitId {
    return trigger.armour_roll.unit;
}

/// A card's: "before a Friendly Ground Unit makes an Armour Roll".
fn groundEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const defender = rolling(occasion.trigger);
    if (reader.owner(defender) != occasion.player) return false;
    return reader.hasTag(defender, .ground);
}

fn plasmaShieldsEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (!groundEligible(reader, occasion)) return false;
    const defender = rolling(occasion.trigger);
    return reader.hasTag(defender, .mechanical) and reader.hasStatus(defender, .shielded);
}

fn groundArmorResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .tough = 1 });
}

fn guardianShellResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .dodge = 2 });
}

fn plasmaShieldsResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .tough = 1, .dodge = 1 });
}

/// "When this Unit is selected as the target of an attack".
fn targetedEligible(_: *const Reader, occasion: abilities.Occasion) bool {
    const unit = ownUnit(occasion) orelse return false;
    return occasion.trigger.attack_declared.target == unit;
}

fn improvedBarrierEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (!targetedEligible(reader, occasion)) return false;
    return reader.hasStatus(occasion.owner.unit, .shielded);
}

fn improvedBarrierResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .damage_max = 1 });
}

fn propheticVisionResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .evade_fixed = 4 });
}

/// The friend is measured and seen as the FAQ reads Concussive Shells.
fn hallucinationEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const sentry = ownUnit(occasion) orelse return false;
    const attack = occasion.trigger.attack_declared;
    return coversFriend(reader, sentry, attack, hallucination_distance);
}

fn hallucinationResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .evade_granted = true });
}

/// Only where Artanis is a valid target.
fn hierarchsStandEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const artanis = ownUnit(occasion) orelse return false;
    const attack = occasion.trigger.attack_declared;
    if (std.mem.findScalar(ids.UnitId, attack.redirectable, artanis) == null) return false;
    return coversFriend(reader, artanis, attack, hierarchs_stand_distance);
}

fn hierarchsStandResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const artanis = use.owner.unit;
    // Refused here, the whole command is: nothing is paid.
    if (try ctx.redirectAttack(artanis)) |why| {
        ctx.rejected = why;
        return;
    }
    try ctx.attackModifiers(.{ .evade_granted = true });
    try ctx.addEffect(artanis, .{
        .source = .hierarchs_stand,
        .from_unit = artanis,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_activation,
    });
}

/// R-117.
fn hierarchsStandIntercept(
    reader: *const Reader,
    artanis: ids.UnitId,
    attack: Trigger.Attack,
) ?sequence.Modifiers {
    if (attack.target == artanis) return null;
    if (!coversFriend(reader, artanis, attack, hierarchs_stand_distance)) return null;
    return .{ .evade_granted = true };
}

/// An enemy's attack on `guard`, or on a friend it sees within `distance`.
fn coversFriend(
    reader: *const Reader,
    guard: ids.UnitId,
    attack: Trigger.Attack,
    distance: i32,
) bool {
    if (!reader.isEnemy(guard, attack.unit)) return false;
    if (reader.isEnemy(guard, attack.target)) return false;
    if (attack.target == guard) return true;
    if (!reader.unitWithin(guard, attack.target, distance)) return false;
    return reader.unitVisible(guard, attack.target);
}

fn psiLightningCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    for (reader.view.units) |unit| {
        if (nearForceWall(reader, use.player, unit.id)) return null;
    }
    return .target_illegal;
}

fn psiLightningResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    for (ctx.exec.view().units) |unit| {
        if (nearForceWall(&ctx.reader, use.player, unit.id)) try ctx.damage(unit.id, 1);
    }
}

fn nearForceWall(reader: *const Reader, player: ids.PlayerId, unit: ids.UnitId) bool {
    for (reader.view.tokens) |token| {
        if (token.kind != .force_wall or token.owner != player) continue;
        if (reader.tokenWithin(unit, token.id, psi_lightning_distance)) return true;
    }
    return false;
}

/// The Praetor Guard's own Armour Roll, the first of the Round. A pool whose dice all went past
/// it is no roll. The marker it leaves is asked too, and does nothing.
fn shieldOverchargeEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (occasion.effect != null) return false;
    const guard = ownUnit(occasion) orelse return false;
    const roll = occasion.trigger.armour_roll;
    if (roll.unit != guard or roll.amount == 0) return false;
    return reader.findEffect(guard, .shield_overcharge) == null;
}

fn shieldOverchargeOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try ctx.addEffect(occasion.owner.unit, .{
        .source = .shield_overcharge,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
    try ctx.attackModifiers(.{ .tough = 2 });
}

fn overchargeReactionEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const immortal = ownUnit(occasion) orelse return false;
    if (occasion.trigger.armour_roll.unit != immortal) return false;
    return reader.hasStatus(immortal, .shielded);
}

fn overchargeReactionResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .tough = 2 });
}

/// The Unit that prints the ability; null for a card.
fn ownUnit(occasion: abilities.Occasion) ?ids.UnitId {
    return switch (occasion.owner) {
        .unit => |id| id,
        .card => null,
    };
}
