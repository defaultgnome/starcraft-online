//! Terran abilities, batch T2A, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const data = @import("data");
const ids = @import("../../ids.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = @import("../../rules/characteristics.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;

const smart_shells_long_range_inches = 24;

pub const combat_shield: Ability = .{
    .kind = .active,
    .check = combatShieldCheck,
    .resolve = combatShieldResolve,
    .answer = combatShieldAnswer,
};
pub const crystalline_alloy: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = mechanicalEligible,
    .for_unit = rolling,
    .resolve = crystallineAlloyResolve,
};
pub const head_shot: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = headShotEligible,
    .resolve = headShotResolve,
};
pub const infantry_armor: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = biologicalEligible,
    .for_unit = rolling,
    .resolve = toughResolve,
};
pub const shaped_blast: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = siegeAttackEligible,
    .resolve = shapedBlastResolve,
    .answer = shapedBlastAnswer,
};
pub const smart_shells: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = siegeAttackEligible,
    .resolve = smartShellsResolve,
    .answer = smartShellsAnswer,
};
pub const vehicle_plating: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = mechanicalEligible,
    .for_unit = rolling,
    .resolve = toughResolve,
};

fn combatShieldCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    return null;
}

fn combatShieldResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .combat_shield,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// R-130: against Close Combat Attacks and every Damage of an enemy's Special Ability.
fn combatShieldAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .evade_granted) return;
    const grant = &question.evade_granted;
    if (grant.defender != holder.effect.unit) return;
    // No Unit behind it: a card's, which only an opponent aims at this Unit.
    if (grant.attacker) |attacker| {
        if (!reader.isEnemy(attacker, grant.defender)) return;
    }
    switch (grant.attack_kind orelse return) {
        .ranged => return,
        .close_combat, .impact, .hits => grant.granted = true,
        .ability => {
            grant.granted = true;
            grant.outside_attack = true;
        },
    }
}

fn biologicalEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    return friendWithTag(reader, occasion, .biological);
}

fn mechanicalEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    return friendWithTag(reader, occasion, .mechanical);
}

fn friendWithTag(reader: *const Reader, occasion: abilities.Occasion, tag: data.CombatTag) bool {
    const defender = occasion.trigger.armour_roll.unit;
    if (reader.owner(defender) != occasion.player) return false;
    return reader.hasTag(defender, tag);
}

fn rolling(trigger: Trigger) ids.UnitId {
    return trigger.armour_roll.unit;
}

fn toughResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .tough = 1 });
}

fn crystallineAlloyResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .dodge = 2 });
}

fn headShotEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const attack = ownAttack(occasion) orelse return false;
    if (!std.mem.eql(u8, attack.weapon, "C-20A Canister Rifle")) return false;
    return reader.hasStatus(attack.unit, .stationary) and !reader.engaged(attack.unit);
}

fn headShotResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{
        .damage_fixed = 3,
        .keywords = &.{.{ .concentrated_fire = 1 }},
    });
}

fn siegeAttackEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const attack = ownAttack(occasion) orelse return false;
    return reader.hasStatus(attack.unit, .siege_mode);
}

/// The `attack_declared` of the Unit that prints the ability.
fn ownAttack(occasion: abilities.Occasion) ?Trigger.Attack {
    const attack = occasion.trigger.attack_declared;
    if (occasion.owner != .unit or occasion.owner.unit != attack.unit) return null;
    return attack;
}

fn shapedBlastAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .targeting_grant) return;
    question.targeting_grant.pinpoint = true;
}

fn shapedBlastResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .keywords = &.{ .pinpoint, .{ .locked_in = 4 } } });
}

fn smartShellsAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .targeting_grant) return;
    question.targeting_grant.indirect_fire = true;
    question.targeting_grant.long_range_inches = smart_shells_long_range_inches;
}

fn smartShellsResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .keywords = &.{
        .indirect_fire,
        .{ .long_range_inches = smart_shells_long_range_inches },
    } });
}
