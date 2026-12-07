//! Protoss abilities, batch P3, one declaration per `AbilityId`.

const assert = @import("std").debug.assert;
const abilities = @import("../../abilities.zig");
const cards = @import("../cards.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const Ability = abilities.Ability;
const CardIndex = @import("../../player.zig").CardIndex;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = @import("../../rules/characteristics.zig").Question;
const reader_file = @import("../reader.zig");
const Reader = reader_file.Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;

// Distances in 1/100 inch, as the cards print them.
const bound_by_the_khala_distance = 800;
const feedback_distance = 800;
const khalas_gift_distance = 1200;

/// Our Duty Is Unending: "up to two".
const our_duty_cards_max = 2;
/// Our Minds as One: "While this Unit's Current Supply Value is 2".
const our_minds_supply = 2;

pub const anakh_sun: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = shadowsResolve,
};
// Named with the use it discounts (R-104), so no window ever offers it.
pub const ancestral_wisdom: Ability = .{
    .kind = .reaction,
    .triggers = &.{.ability_cost},
    .eligible = never,
    .resolve = nothing,
    .answer = ancestralWisdomAnswer,
};
pub const bound_by_the_khala_reaction: Ability = .{
    .kind = .reaction,
    .triggers = &.{.supply_reduced},
    .eligible = khalaEligible,
    .resolve = khalaResolve,
    .resume_ = khalaResume,
};
pub const darkness_descends: Ability = .{
    .kind = .active,
    .check = darknessCheck,
    .resolve = darknessResolve,
};
pub const feedback: Ability = .{
    .kind = .active,
    .check = feedbackCheck,
    .resolve = feedbackResolve,
    .triggers = &.{.ability_resolved},
    .on = feedbackOn,
};
pub const khalas_gift: Ability = .{
    .kind = .active,
    .check = khalasGiftCheck,
    .resolve = khalasGiftResolve,
    .answer = khalasGiftAnswer,
};
pub const one_with_the_shadows: Ability = .{
    .kind = .passive,
    .triggers = &.{.action_resolved},
    .on = oneWithTheShadowsOn,
};
pub const our_duty_is_unending: Ability = .{
    .kind = .active,
    .check = ourDutyCheck,
    .resolve = ourDutyResolve,
};
pub const our_minds_as_one: Ability = .{ .kind = .passive, .answer = ourMindsAnswer };
pub const path_of_shadows: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = shadowsResolve,
};
pub const veil_of_shadows: Ability = .{
    .kind = .reaction,
    .triggers = &.{.place_resolved},
    .eligible = veilEligible,
    .for_unit = placed,
    .resolve = veilResolve,
};

fn noTargetCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

/// HIDDEN until the Unit performs another action (R-100).
fn shadowsResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = use.ability,
        .kind = .{ .status_grant = .hidden },
        .expires = .until_action,
    });
}

fn never(_: *const Reader, _: abilities.Occasion) bool {
    return false;
}

fn nothing(_: *Ctx, _: abilities.Use) Exec.Error!void {}

/// "When a Friendly Support Unit activates a Special Ability that costs PE". Only the card's
/// own player is asked.
fn ancestralWisdomAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or question.* != .ability_cost) return;
    const asked = &question.ability_cost;
    const unit = asked.unit orelse return;
    if (asked.cost == 0 or reader.profile(unit).slot != .support) return;
    asked.reduction += 1;
}

fn khalaEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const templar = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    const reduced = occasion.trigger.supply_reduced;
    if (reduced.unit == templar or reduced.owner != occasion.player) return false;
    if (!stoodWithin(reader, templar, reduced.stood)) return false;
    return readiable(reader, occasion.player, 0) != null;
}

/// Range to the Unit as it stood before the loss, which may have Destroyed it.
fn stoodWithin(reader: *const Reader, templar: ids.UnitId, stood: []const geometry.Circle) bool {
    for (reader.unit(templar).models) |model| {
        const from = reader_file.circleOf(model);
        for (stood) |circle| {
            if (geometry.circlesWithin(from, circle, bound_by_the_khala_distance)) return true;
        }
    }
    return false;
}

/// R-122: the player picks among the cards when there is more than one.
fn khalaResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    var count: u8 = 0;
    while (readiable(&ctx.reader, use.player, count) != null) count += 1;
    assert(count > 0);
    if (count == 1) return readyNth(ctx, use.player, 0);
    try ctx.choose(.{ .player = use.player, .option_count = count, .default = 0 });
}

fn khalaResume(ctx: *Ctx, waiting: Ctx.Waiting, option: u8) Exec.Error!void {
    try readyNth(ctx, waiting.player, option);
}

fn readyNth(ctx: *Ctx, player: ids.PlayerId, nth: u8) Exec.Error!void {
    const card = readiable(&ctx.reader, player, nth).?;
    const refused = try ctx.readyCard(player, card, .non_unique);
    assert(refused == null);
}

/// The `nth` of the player's Exhausted non-Unique Tactical Cards, in card order.
fn readiable(reader: *const Reader, player: ids.PlayerId, nth: u8) ?CardIndex {
    var found: u8 = 0;
    for (0..reader.view.players[player].cards.len) |index| {
        const card: CardIndex = @intCast(index);
        if (cards.readyRefusal(reader.view, player, card, .non_unique) != null) continue;
        if (found == nth) return card;
        found += 1;
    }
    return null;
}

fn darknessCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    return if (reader.hasTag(use.acting_unit.?, .biological)) null else .target_illegal;
}

fn darknessResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .darkness_descends,
        .kind = .{ .status_grant = .hidden },
    });
}

fn feedbackCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const enemy = use.targets[0].unit;
    if (reader.owner(enemy) == use.player) return .target_illegal;
    if (!reader.hasTag(enemy, .mechanical) and !reader.hasTag(enemy, .psionic)) {
        return .target_illegal;
    }
    return reader.targetRefusal(use.owner, enemy, feedback_distance, .{});
}

fn feedbackResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .feedback,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// Heard for the Effect on its carrier; a Unit that only prints Feedback has none. R-119.
fn feedbackOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const carrier = occasion.carrier orelse return;
    const resolved = occasion.trigger.ability_resolved;
    if (resolved.from_card or resolved.unit != carrier) return;
    try ctx.nonLethalDamageFrom(occasion.effect.?.from_unit, carrier, 3);
}

fn khalasGiftCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const friend = use.targets[0].unit;
    if (friend == use.acting_unit.?) return .target_illegal;
    if (reader.owner(friend) != use.player) return .target_illegal;
    if (!reader.hasTag(friend, .biological)) return .target_illegal;
    return reader.targetRefusal(use.owner, friend, khalas_gift_distance, .{});
}

fn khalasGiftResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .khalas_gift,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// R-132: the carrier's first ability spends it.
fn khalasGiftAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .ability_cost) return;
    question.ability_cost.reduction += 1;
    question.ability_cost.spend(.{ .source = .khalas_gift, .lasts = null });
}

fn oneWithTheShadowsOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const zeratul = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    if (occasion.trigger.action_resolved.unit != zeratul) return;
    try ctx.addStatus(zeratul, .hidden);
}

fn ourDutyCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len == 0 or use.targets.len > our_duty_cards_max) return .target_illegal;
    for (use.targets, 0..) |target, index| {
        if (target != .card) return .target_illegal;
        for (use.targets[0..index]) |earlier| {
            if (earlier.card == target.card) return .target_illegal;
        }
        if (cards.readyRefusal(reader.view, use.player, target.card, .any)) |why| return why;
    }
    return null;
}

fn ourDutyResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    for (use.targets) |target| {
        const refused = try ctx.readyCard(use.player, target.card, .any);
        assert(refused == null);
    }
}

/// The marker left by the first ability of the Round (R-132) ends the reduction. The Psionic
/// Storm Modifier waits on the template sizes.
fn ourMindsAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .ability_cost) return;
    // A Unit's passive: no card prints it.
    const templar = holder.owner.owner.unit;
    if (question.ability_cost.unit != templar) return;
    if (reader.currentSupply(templar) != our_minds_supply) return;
    if (reader.findEffect(templar, .our_minds_as_one) != null) return;
    question.ability_cost.reduction += 1;
    question.ability_cost.spend(.{ .source = .our_minds_as_one, .lasts = .end_of_round });
}

fn veilEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const unit = occasion.trigger.place_resolved.unit;
    return reader.owner(unit) == occasion.player and reader.unit(unit).damage > 0;
}

fn placed(trigger: Trigger) ids.UnitId {
    return trigger.place_resolved.unit;
}

fn veilResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.heal(use.trigger.?.place_resolved.unit, 2);
}
