//! Abilities the Adept Unit prints, upgrades included: add one here.
//! Its variants are here too: Nerazim Watchers.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const command = @import("../../command.zig");
const ids = @import("../../ids.zig");
const tokens = @import("../tokens.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const grant = @import("../self_effects.zig").grant;
const setTokens = shared.setTokens;
const spotsRefusal = shared.spotsRefusal;

// Distances in 1/100 inch, as the cards print them.
const nerazim_farsight_distance = 600;
const psionic_presence_distance = 400;
const psionic_transfer_distance = 1200;

pub const nerazim_farsight: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = nerazimFarsightAnswer,
};
pub const psionic_presence: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = psionicPresenceAnswer,
};
pub const psionic_transfer_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = psionicTransferCheck,
    .answer_path = .{ .at_token = .shade },
    .target_kind = .point,
    .resolve = psionicTransferResolve,
    .triggers = &.{.round_ending},
    .eligible = hasShade,
    .on = psionicTransferOn,
};
pub const psionic_transfer = Ability.sizedBy(&.{.shade}, psionic_transfer_written);
pub const resonating_glaives: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = resonatingGlaivesResolve,
};

fn resonatingGlaivesResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .weapon_buff = .{
        .weapon = .glaive_cannon,
        .change = .{ .characteristic = .rate_of_attack, .amount = 1 },
    } });
}

/// The Shade need not be in an unoccupied space: it has DISPLACEMENT.
fn psionicTransferCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .shade, 1, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .wholly_within = psionic_transfer_distance },
    });
}

fn psionicTransferResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    _ = try setTokens(ctx, use, .shade, use.acting_unit);
}

fn shadeOf(reader: *const Reader, unit: ids.UnitId) ?u16 {
    return tokens.madeBy(reader.view, .shade, unit);
}

fn hasShade(reader: *const Reader, occasion: abilities.Occasion) bool {
    const unit = occasion.owner.unitOrNull() orelse return false;
    return shadeOf(reader, unit) != null;
}

/// "May": the answer takes the Transfer or declines it.
fn psionicTransferOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    if (!hasShade(&ctx.reader, occasion)) return;
    try ctx.askInput(.{ .player = occasion.player, .kind = .generic }, psionicTransferInput);
}

fn psionicTransferInput(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Ctx.Error!void {
    // Nothing reads targets, or a path beside declining.
    if (answer.targets.len != 0) return ctx.refuse(.target_illegal);
    if (answer.decline) {
        if (answer.path != null) return ctx.refuse(.end_illegal);
        return;
    }
    const unit = waiting.owner.unit;
    const shade = shadeOf(&ctx.reader, unit) orelse return;
    // A refusal refuses the answer, and the player may still decline.
    try ctx.setAtTokenAs(unit, shade, answer.path);
}

/// Whether `holder` is a Unit's passive, and that Unit's Shade is within `distance` of `unit`.
fn nearOwnShade(
    reader: *const Reader,
    holder: abilities.Holder,
    unit: ids.UnitId,
    distance: i32,
) bool {
    if (holder != .owner or holder.owner.owner != .unit) return false;
    if (reader.owner(unit) == holder.owner.player) return false;
    const shade = shadeOf(reader, holder.owner.owner.unit) orelse return false;
    return reader.tokenWithin(unit, shade, distance);
}

fn psionicPresenceAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or question.* != .weapon) return;
    const asked = &question.weapon;
    const target = asked.target orelse return;
    // "Weapons of Friendly Units".
    if (reader.owner(asked.attacker) != holder.owner.player) return;
    if (!nearOwnShade(reader, holder, target, psionic_presence_distance)) return;
    asked.addKeyword(.{ .precision = 1 });
}

fn nerazimFarsightAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (question.* != .detection) return;
    const unit = question.detection.unit;
    if (!nearOwnShade(reader, holder, unit, nerazim_farsight_distance)) return;
    question.detection.detected = true;
}
