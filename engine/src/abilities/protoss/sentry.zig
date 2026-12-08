//! Abilities the Sentry Unit prints, upgrades included: add one here.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const coversFriend = shared.coversFriend;
const ownUnit = shared.ownUnit;
const setTokens = shared.setTokens;
const spotsRefusal = shared.spotsRefusal;

// Distances in 1/100 inch, as the cards print them.
const force_field_distance = 800;
const guardian_shield_distance = 400;
const hallucination_distance = 400;

pub const force_field_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = forceFieldCheck,
    .resolve = forceFieldResolve,
};
pub const force_field = Ability.sizedBy(&.{.force_field}, force_field_written);
pub const guardian_shield: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = guardianShieldResolve,
    .aura = true,
    .answer = guardianShieldAnswer,
};
pub const hallucination: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = hallucinationEligible,
    .resolve = hallucinationResolve,
};
pub const solid_field_projectors_written = force_field_written;
pub const solid_field_projectors = Ability.sizedBy(&.{.force_field}, force_field_written);

fn forceFieldCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .force_field, 1, .{
        .unoccupied = true,
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = force_field_distance },
    });
}

fn forceFieldResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    _ = try setTokens(ctx, use, .force_field, use.acting_unit);
}

fn guardianShieldResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .guardian_shield,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

fn guardianShieldAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .target_keywords) return;
    const asked = &question.target_keywords;
    if (asked.attack_kind != .ranged) return;
    const sentry = holder.effect.unit;
    if (reader.isEnemy(sentry, asked.defender)) return;
    if (!reader.unitWithin(sentry, asked.defender, guardian_shield_distance)) return;
    asked.addAttackDiceOnce(.guardian_shield, -1);
}

/// The friend is measured and seen as the FAQ reads Concussive Shells.
fn hallucinationEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const sentry = ownUnit(occasion) orelse return false;
    const attack = occasion.trigger.attack_declared;
    return coversFriend(reader, sentry, attack, hallucination_distance);
}

fn hallucinationResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .evade_granted = true });
}
