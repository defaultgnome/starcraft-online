//! Abilities the Queen Unit prints, upgrades included: add one here.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const ids = @import("../../ids.zig");
const tokens = @import("../tokens.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const setTumor = shared.setTumor;
const spawnRefusal = shared.spawnRefusal;

// Distances in 1/100 inch, as the cards print them.
const domineering_distance = 600;
const psionic_link_distance = 600;

const psionic_link_models_min = 7;

/// How near the hurt friend must be for Transfusion, in 1/100 inch.
const transfusion_distance = 400;

const transfusion_reduction = 2;

pub const creep_speed: Ability = .{ .kind = .passive, .answer = creepSpeedAnswer };
pub const domineering_presence: Ability = .{
    .kind = .active,
    .check = domineeringCheck,
    .resolve = markResolve,
    .answer = domineeringAnswer,
};
pub const psionic_link: Ability = .{ .kind = .passive, .answer = psionicLinkAnswer };
pub const spawn_creep_tumor_written: Ability = .{
    .kind = .active,
    .check = spawnCheck,
    .resolve = spawnResolve,
    .open_aim = true,
};
pub const spawn_creep_tumor = Ability.sizedBy(&.{.creep_tumor}, spawn_creep_tumor_written);
pub const transfusion: Ability = .{
    .kind = .reaction,
    .triggers = &.{.damage_total},
    .eligible = transfusionEligible,
    .resolve = transfusionResolve,
};

fn creepSpeedAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .speed) return;
    const unit = question.speed.unit orelse return;
    if (holder.owner.owner != .unit or holder.owner.owner.unit != unit) return;
    if (reader.onCreep(unit)) question.speed.addModifier(2);
}

/// "Set a Creep Tumor token in base-to-base contact with this Unit."
fn spawnCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const radius = tokens.radius(.creep_tumor) orelse return .ability_not_implemented;
    return spawnRefusal(reader, use, radius);
}

fn spawnResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try setTumor(ctx, use, tokens.radius(.creep_tumor).?, use.acting_unit);
}

/// "Another Friendly Unit Within 6" (Line of Sight is not required)."
fn domineeringCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{
        .side = .other_friend,
        .range = domineering_distance,
        .line_of_sight = false,
    });
}

/// An Effect on the selected Unit whose source answers for it.
fn markResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = use.ability,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

fn domineeringAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .objective_supply) return;
    if (question.objective_supply.unit != holder.effect.unit) return;
    question.objective_supply.addOnce(.domineering_presence, 1);
}

fn psionicLinkAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or holder.owner.owner != .unit) return;
    if (question.* != .ability_cost) return;
    const asked = &question.ability_cost;
    const unit = holder.owner.owner.unit;
    // A free ability does not use up the once a Round.
    if (asked.unit != unit or asked.cost == 0) return;
    if (reader.findEffect(unit, .psionic_link) != null) return;
    if (friendlyModelsNear(reader, unit) < psionic_link_models_min) return;
    asked.reduction +|= 1;
    asked.spend(.{ .source = .psionic_link, .lasts = .end_of_round });
}

/// The Unit's own Models are among them.
fn friendlyModelsNear(reader: *const Reader, unit: ids.UnitId) u32 {
    var count: u32 = 0;
    for (reader.view.units) |friend| {
        if (friend.owner != reader.owner(unit)) continue;
        count += reader.modelsWithin(friend.id, unit, psionic_link_distance);
    }
    return count;
}

/// Another friendly Biological Unit within 4" that the user sees, as Concussive Shells sees the
/// friend it is used for (FAQ).
fn transfusionEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const healer = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    const hurt = occasion.trigger.damage_total.unit;
    if (hurt == healer or reader.isEnemy(healer, hurt)) return false;
    if (!reader.hasTag(hurt, .biological)) return false;
    const options: Reader.TargetOptions = .{ .untargetable_allowed = true };
    return reader.targetRefusal(occasion.owner, hurt, transfusion_distance, options) == null;
}

fn transfusionResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.reducePendingDamage(transfusion_reduction);
}
