//! Abilities the High Templar Unit prints, upgrades included: add one here.
//! Its variants are here too: Twilight Templar.
//! `todo` marks an ability not written yet.
//!
//! Psionic Storm and Gale set a token that outlasts the Unit, and at the End of the Movement and
//! Assault Phases a Blast Template on it rolls for every Unit under it (R-178).

const abilities = @import("../../abilities.zig");
const dice = @import("../../dice.zig");
const shared = @import("shared.zig");
const template = @import("../../attack/template.zig");
const tokens = @import("../tokens.zig");
const aim = @import("../aim.zig");
const arrival_file = @import("../arrival.zig");
const assert = std.debug.assert;
const data = @import("data");
const std = @import("std");
const cards = @import("../cards.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const reader_file = @import("../reader.zig");
const Ability = @import("../../abilities.zig").Ability;
const CardIndex = @import("../../player.zig").CardIndex;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

// Distances in 1/100 inch, as the cards print them.
const warp_in_place_distance = 600;
const warp_in_enemy_distance = 1000;
const bound_by_the_khala_distance = 800;
const feedback_distance = 800;
/// NON-LETHAL DAMAGE the carrier of Feedback takes as it uses an ability.
const feedback_damage = 3;
const farsight_distance = 1200;

const storm_range = 1000;
const storm_dice_base = 3;
/// The Target Number each Storm die passes at; the Gale's is easier.
const storm_target = 5;
const gale_target = 4;
const our_minds_modifier = 1;

/// Our Minds as One: "While this Unit's Current Supply Value is 2".
const our_minds_supply = 2;

pub const bound_by_the_khala_reaction: Ability = .{
    .kind = .reaction,
    .triggers = &.{.supply_reduced},
    .eligible = khalaEligible,
    .resolve = khalaResolve,
};
pub const farsight: Ability = .{
    .kind = .active,
    .check = farsightCheck,
    .resolve = farsightResolve,
    .answer = farsightAnswer,
};
pub const feedback: Ability = .{
    .kind = .active,
    .check = feedbackCheck,
    .resolve = feedbackResolve,
    .triggers = &.{.ability_resolved},
    .on = feedbackOn,
};
pub const our_minds_as_one: Ability = .{ .kind = .passive, .answer = ourMindsAnswer };
pub const psionic_gale = Ability.sizedBy(&.{.psionic_storm}, stormWritten(.psionic_gale));
pub const psionic_storm = Ability.sizedBy(&.{.psionic_storm}, stormWritten(.psionic_storm));
/// R-125: the Twilight Templar's Warp-In is a PLACE (6) the Unit uses; the Warp Gate's Warp In
/// is a table edge Deploy, used inside the Deploy command (`arrive`).
pub const warp_in: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .place = .{ .distance = warp_in_place_distance } },
    .gate = unitOwnedGate,
    .check = warpInCheck,
    .resolve = warpInResolve,
    .arrive = warpInArrive,
};

/// R-125: only the Unit's own printing is used as an ability; the card's is a Deploy.
fn unitOwnedGate(_: *const Reader, use: abilities.Use) ?Rejection {
    return switch (use.owner) {
        .unit => null,
        .card => .not_eligible_now,
    };
}

/// Where the Leading Model goes is judged by the PLACE itself.
fn warpInCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (unitOwnedGate(reader, use)) |why| return why;
    if (aim.noTarget(reader, use)) |why| return why;
    return if (use.path == null) .end_illegal else null;
}

fn warpInResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.place(use.acting_unit.?, use.path.?, warp_in_place_distance, .{});
}

/// The Warp Gate's: "The active GROUND Unit Deploys from any table edge that is not a player's
/// Entry Edge ... more than 10" away from any Enemy model", unless another Friendly Ground Unit
/// has Deployed this Round. R-125: the Twilight Templar's printing allows no arrival.
fn warpInArrive(reader: *const Reader, arriving: abilities.Arrival) abilities.Permit {
    const edge = switch (arriving.via) {
        .table_edge => |edge| edge,
        else => return .{ .refused = .not_eligible_now },
    };
    if (edge.enabler != .card) return .{ .refused = .not_eligible_now };
    if (!reader.hasTag(arriving.unit, .ground)) return .{ .refused = .target_illegal };
    if (arrival_file.anotherDeployedThisRound(reader, arriving.unit, .ground)) {
        return .{ .refused = .ability_used_up };
    }
    return .{ .allowed = .{ .enemy_distance_more_than = warp_in_enemy_distance } };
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
fn khalaResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    var count: u8 = 0;
    while (readiable(&ctx.reader, use.player, count) != null) count += 1;
    assert(count > 0);
    if (count == 1) return readyNth(ctx, use.player, 0);
    try ctx.choose(.{ .player = use.player, .option_count = count, .default = 0 }, khalaResume);
}

fn khalaResume(ctx: *Ctx, waiting: Ctx.Waiting, option: u8) Ctx.Error!void {
    try readyNth(ctx, waiting.player, option);
}

fn readyNth(ctx: *Ctx, player: ids.PlayerId, nth: u8) Ctx.Error!void {
    const card = readiable(&ctx.reader, player, nth).?;
    try ctx.readyCard(player, card, .non_unique);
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

fn feedbackCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const rule: aim.UnitRule = .{ .side = .enemy, .measured = false };
    if (aim.oneUnitRefusal(reader, use, rule)) |why| return why;
    const enemy = aim.namedUnit(use);
    if (!reader.hasTag(enemy, .mechanical) and !reader.hasTag(enemy, .psionic)) {
        return .target_illegal;
    }
    return reader.targetRefusal(use.owner, enemy, feedback_distance, .{});
}

fn feedbackResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .feedback,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// Heard for the Effect on its carrier; a Unit that only prints Feedback has none. R-119.
fn feedbackOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const carrier = occasion.carrier orelse return;
    const resolved = occasion.trigger.ability_resolved;
    if (resolved.from_card or resolved.unit != carrier) return;
    try ctx.nonLethalDamageFrom(occasion.effect.?.from_unit, carrier, feedback_damage);
}

/// The marker left by the first ability of the Round (R-132) ends the PE reduction. The +1 on
/// the Psionic Storm's dice is `ourMindsBoosts`.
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

fn farsightCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{ .side = .friend, .range = farsight_distance });
}

fn farsightResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .farsight,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

fn farsightAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .evade_granted) return;
    if (question.evade_granted.defender != holder.effect.unit) return;
    question.evade_granted.granted = true;
}

/// Psionic Storm, and the Twilight Templar's Gale: the same token and the same Template.
fn stormWritten(comptime which: data.AbilityId) Ability {
    return .{
        .kind = .active,
        .open_aim = true,
        .gate = aim.oneToken,
        .check = stormCheck,
        .resolve = stormResolve,
        .triggers = &.{.phase_ending},
        .listens_from_token = true,
        .eligible = stormDue,
        .on = if (which == .psionic_storm) stormStrikes else galeStrikes,
    };
}

fn stormCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return shared.spotsRefusal(reader, use, .psionic_storm, 1, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = storm_range },
        .seen_by = use.acting_unit.?,
    });
}

fn stormResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    _ = try ctx.addToken(.{
        .kind = .psionic_storm,
        .owner = use.player,
        .from_unit = use.acting_unit,
        .circle = .{ .centre = use.targets[0].point, .radius = tokens.radius(.psionic_storm).? },
        .survives_destruction = true,
    });
}

/// The combat and scoring Phases end with nothing under the template.
fn stormDue(_: *const Reader, occasion: abilities.Occasion) bool {
    if (occasion.token == null) return false;
    return switch (occasion.trigger.phase_ending.phase) {
        .movement, .assault => true,
        .combat, .scoring => false,
    };
}

fn stormStrikes(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    try strike(ctx, occasion, storm_target);
}

fn galeStrikes(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    try strike(ctx, occasion, gale_target);
}

/// Each token of the maker's: 3 dice and 1 more for each Model of a Unit it touches.
fn strike(ctx: *Ctx, occasion: abilities.Occasion, target: u8) Ctx.Error!void {
    const maker = occasion.owner.unit;
    const phase = occasion.trigger.phase_ending.phase;
    const boosted = ourMindsBoosts(&ctx.reader, maker, occasion.ability);
    const eased: i16 = if (boosted) our_minds_modifier else 0;
    const number = dice.clampTargetNumber(@as(i16, target) - eased);
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.reader.view.tokens) |token| {
        if (token.ability != occasion.ability or token.from_unit != maker) continue;
        const under = try template.cover(&ctx.reader, token.circle.centre, .ability);
        for (under) |covered| {
            const count = @min(storm_dice_base + covered.count, std.math.maxInt(u8));
            var effects: u16 = 0;
            for (try ctx.rollD6(@intCast(count))) |face| {
                if (dice.passes(face, number)) effects += 1;
            }
            if (phase == .movement) {
                try ctx.nonLethalDamageFrom(maker, covered.unit, effects);
            } else {
                try ctx.damage(covered.unit, effects);
            }
        }
    }
}

/// Our Minds as One: +1 on the Storm's dice while its Templar's Current Supply Value is 2.
fn ourMindsBoosts(reader: *const Reader, templar: ids.UnitId, ability: data.AbilityId) bool {
    if (ability != .psionic_storm) return false;
    const held = reader.view.findUnit(templar) orelse return false;
    return held.onBattlefield() and reader.currentSupply(templar) == our_minds_supply;
}
