//! Abilities the Medic Unit prints, upgrades included: add one here.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const data = @import("data");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const selection_distance = shared.selection_distance;

/// Optical Flare's with the A-13 Flash Grenade Launcher, in 1/100 inch.
const a_13_distance = 1600;

/// DEBUFF Range (X) of Optical Flare, in inches.
const optical_flare_range = 4;

/// How near Medics must be for Medpack and Life Support, in 1/100 inch.
const medic_distance = 400;

/// Optical Flare reads it for its Range.
pub const a_13_flash_grenade_launcher: Ability = .{ .kind = .passive };
pub const advanced_medic_facilities: Ability = .{ .kind = .passive };
pub const life_support: Ability = .{
    .kind = .reaction,
    .triggers = &.{.damage_total},
    .eligible = lifeSupportEligible,
    .resolve = lifeSupportResolve,
};
pub const medpack: Ability = .{
    .kind = .active,
    .check = medpackCheck,
    .target_kind = .unit,
    .resolve = medpackResolve,
};
pub const optical_flare: Ability = .{
    .kind = .active,
    .check = opticalFlareCheck,
    .target_kind = .unit,
    .resolve = opticalFlareResolve,
    .answer = opticalFlareAnswer,
};
/// Medpack and Life Support read it.
pub const stabilizer_medpacks: Ability = .{ .kind = .passive };

fn opticalFlareCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const upgrades = reader.unit(use.acting_unit.?).upgrades;
    const launcher = std.mem.findScalar(data.UpgradeId, upgrades, .a_13_flash_grenade_launcher);
    return aim.oneUnitRefusal(reader, use, .{
        .side = .enemy,
        .range = if (launcher == null) selection_distance else a_13_distance,
    });
}

fn opticalFlareResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = use.ability,
        .from_unit = use.acting_unit,
        .kind = .{ .weapon_debuff = .{
            .weapon = null,
            .phase = .assault,
            .change = .{ .characteristic = .range, .amount = optical_flare_range },
        } },
    });
}

/// The DEBUFF is the Effect itself; this is the rest of the card, which stays when Restoration
/// takes the DEBUFF.
fn opticalFlareAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon or holder != .effect) return;
    if (question.weapon.attacker == holder.effect.unit) question.weapon.long_range_denied = true;
}

/// Another friendly Biological Unit Within 4" that the Medics see (rules 10.1).
fn medpackCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{
        .side = .other_friend,
        .tag = .biological,
        .range = medic_distance,
    });
}

fn medpackResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const friend = use.targets[0].unit;
    try ctx.heal(friend, medicCount(&ctx.reader, use.owner.unit, friend));
}

/// Another friendly Biological Unit Within 4" that the Medics see takes Damage.
fn lifeSupportEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const medics = occasion.owner.unitOrNull() orelse return false;
    const hurt = occasion.trigger.damage_total.unit;
    if (hurt == medics or reader.isEnemy(medics, hurt)) return false;
    if (!reader.hasTag(hurt, .biological)) return false;
    if (!reader.unitWithin(medics, hurt, medic_distance)) return false;
    // R-128
    return reader.unitVisible(medics, hurt);
}

/// FAQ: it comes off the Total Damage, so Damage the Unit already had can go too.
fn lifeSupportResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const hurt = use.trigger.?.damage_total.unit;
    try ctx.reducePendingDamage(medicCount(&ctx.reader, use.owner.unit, hurt));
}

/// The Medics' Models Within 4" of `friend`, and one more with Stabilizer Medpacks.
fn medicCount(reader: *const Reader, medics: ids.UnitId, friend: ids.UnitId) u8 {
    const near = reader.modelsWithin(medics, friend, medic_distance);
    const upgrades = reader.unit(medics).upgrades;
    const stabilized = std.mem.findScalar(data.UpgradeId, upgrades, .stabilizer_medpacks) != null;
    return near + @intFromBool(stabilized);
}
