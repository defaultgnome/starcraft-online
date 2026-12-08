//! Protoss abilities, batch P5, one declaration per `AbilityId`.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const eligibility = @import("../../query/eligibility.zig");
const arrival_file = @import("../arrival.zig");
const command = @import("../../command.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const characteristics = @import("../../rules/characteristics.zig");
const questions = @import("../../rules/question.zig");
const reader_file = @import("../reader.zig");
const reserves = @import("../reserves.zig");
const scene = @import("../../query/scene.zig");
const target_queries = @import("../../query/targets.zig");
const tokens = @import("../tokens.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Event = @import("../../event.zig").Event;
const Exec = @import("../../exec.zig").Exec;
const Question = questions.Question;
const Reader = reader_file.Reader;
const Rejection = @import("../../rejection.zig").Rejection;

/// "Roll 2D6 instead of D6 and use the higher result."
const charge_dice = 2;
// Distances in 1/100 inch, as the cards print them.
const warp_in_place_distance = 600;
const warp_in_enemy_distance = 1000;
const warp_conduit_enemy_distance = 1000;

/// Photon Overcharge: HITS 3 (1).
const photon_hits = 3;
const photon_damage = 1;

pub const charge: Ability = .{
    .kind = .active,
    .gate = beforeActionGate,
    .check = chargeCheck,
    .resolve = chargeResolve,
    .answer = chargeAnswer,
};
pub const lightning_dash: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_succeeded},
    .eligible = ownChargeSucceeded,
    .check = lightningDashCheck,
    .resolve = lightningDashResolve,
};
pub const my_life_for_aiur: Ability = .{ .kind = .passive, .answer = myLifeForAiurAnswer };
pub const personal_transport: Ability = .{
    .kind = .active,
    .gate = personalTransportGate,
    .check = personalTransportCheck,
    .resolve = personalTransportResolve,
};
pub const phase_prism: Ability = .{ .kind = .passive, .arrive = phasePrismArrive };
pub const photon_overcharge: Ability = .{
    .kind = .reaction,
    .triggers = &.{.entered_battlefield},
    .eligible = enemyArrivedElsewhere,
    .resolve = photonOverchargeResolve,
};
pub const warp_conduit_written: Ability = .{
    .kind = .active,
    // A point cannot be tried out by the listing; with no indicator size, it is not listed.
    .open_aim = true,
    .gate = oneTokenGate,
    .check = warpConduitCheck,
    .resolve = warpConduitResolve,
    .triggers = &.{.round_ending},
    .eligible = hasConduit,
    .on = warpConduitAsk,
    .resume_input = warpConduitDeploy,
};
pub const warp_conduit = Ability.sizedBy(&.{.faction_indicator}, warp_conduit_written);
/// R-125: the Twilight Templar's Warp-In is a PLACE (6) the Unit uses; the Warp Gate's Warp In
/// is a table edge Deploy, used inside the Deploy command (`arrive`).
pub const warp_in: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .gate = unitOwnedGate,
    .check = warpInCheck,
    .resolve = warpInResolve,
    .arrive = warpInArrive,
};

/// Only a Charge to come can roll the dice: once the Action is taken, nothing is left to use it
/// on, and listing it would keep the Unit Turn open.
fn beforeActionGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    return if (eligibility.actionTaken(reader.view, use.acting_unit.?)) .not_eligible_now else null;
}

fn chargeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (beforeActionGate(reader, use)) |why| return why;
    return if (use.targets.len == 0) null else .target_illegal;
}

/// An Effect on the active Unit that `chargeAnswer` reads, for this Activation's Charges.
fn chargeResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .charge,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_activation,
    });
}

fn chargeAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .charge_roll) return;
    if (question.charge_roll.unit != holder.effect.unit) return;
    question.charge_roll.dice = @max(question.charge_roll.dice, charge_dice);
}

/// "After this Unit resolves a successful Charge action", with some other Enemy Unit a second
/// Charge could reach. Only distance is judged here: a path search for each offer is left to
/// the Charge itself (`Ctx.declareCharge`), which may still refuse the one named.
fn ownChargeSucceeded(reader: *const Reader, occasion: abilities.Occasion) bool {
    const unit = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    const charged = occasion.trigger.charge_succeeded;
    if (charged.unit != unit) return false;
    return secondTargetNear(reader, charged);
}

/// Whether a ground Enemy Unit the Charge did not declare is within the furthest a Charge of
/// the charger goes, and Engagement Range.
fn secondTargetNear(reader: *const Reader, charged: Event.ChargeDeclared) bool {
    const speed = characteristics.speed(reader, charged.unit) orelse return false;
    const bonus = target_queries.chargeRollWith(abilities.ability, reader, charged.unit).bonus;
    const roll = target_queries.charge_roll_max_inches +| bonus;
    const furthest: i32 = @intCast(target_queries.chargeDistance(speed, roll));
    const reach = @min(
        furthest + geometry.limits.engagement_range,
        geometry.limits.distance_query_max,
    );
    for (reader.view.units) |other| {
        if (!other.onBattlefield() or !reader.isEnemy(charged.unit, other.id)) continue;
        if (std.mem.findScalar(ids.UnitId, charged.targets, other.id) != null) continue;
        if (scene.isFlying(reader.profile(other.id))) continue;
        if (reader.unitWithin(charged.unit, other.id, reach)) return true;
    }
    return false;
}

/// R-134: one Enemy Unit on the battlefield that the Charge just made did not declare. Whether
/// it can be charged is the Charge's own to say (`Ctx.declareCharge`).
fn lightningDashCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const target = use.targets[0].unit;
    const charged = use.trigger.?.charge_succeeded;
    if (!reader.onBattlefield(target)) return .target_illegal;
    if (!reader.isEnemy(charged.unit, target)) return .target_illegal;
    // R-134
    if (std.mem.findScalar(ids.UnitId, charged.targets, target) != null) return .target_illegal;
    return null;
}

/// "Ignoring the Engaged restriction. The Devastating Charge ability does not trigger a second
/// time." A refusal is left in `ctx.rejected` for the command.
fn lightningDashResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    _ = try ctx.declareCharge(.{
        .unit = use.trigger.?.charge_succeeded.unit,
        .targets = &.{use.targets[0].unit},
        .ignore_engaged = true,
        .impact = false,
    });
}

/// "When Artanis is nominated to deploy": his own arrival, PLACE (0) from another Friendly Unit
/// (FAQ: Base-to-Base contact), which goes back to Reserves; then his Activation ends.
fn phasePrismArrive(_: *const Reader, arrival: abilities.Arrival) abilities.Permit {
    const from = switch (arrival.via) {
        .place_from => |from| from,
        else => return .{ .refused = .not_eligible_now },
    };
    const own = switch (from.enabler) {
        .unit => |id| id == arrival.unit,
        .card => false,
    };
    if (!own) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .place = 0, .returns_from_unit = true, .ends_activation = true } };
}

/// FAQ: a Unit serving as an Entry Edge counts as its player's own (`otherThanOwnEdge`).
fn enemyArrivedElsewhere(reader: *const Reader, occasion: abilities.Occasion) bool {
    const entered = occasion.trigger.entered_battlefield;
    if (reader.owner(entered.unit) == occasion.player) return false;
    return arrival_file.otherThanOwnEdge(entered.via);
}

fn photonOverchargeResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const unit = use.trigger.?.entered_battlefield.unit;
    try ctx.hits(.{ .unit = unit, .count = photon_hits, .damage = photon_damage });
}

/// "Instead of performing an action, the active, Unengaged Ground Unit." R-111: a Biological
/// Structure cannot be returned, the ability's only effect.
fn personalTransportGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    const unit = use.acting_unit.?;
    if (!reader.hasTag(unit, .ground)) return .target_illegal;
    if (reserves.isBiologicalStructure(reader, unit)) return .target_illegal;
    if (reader.engaged(unit)) return .unit_engaged;
    return if (eligibility.actionTaken(reader.view, unit)) .not_eligible_now else null;
}

fn personalTransportCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (personalTransportGate(reader, use)) |why| return why;
    return if (use.targets.len == 0) null else .target_illegal;
}

/// R-156: the Deploy that follows is the Unit's Action. Its Unit Turn waits before the Action,
/// and a Unit in Reserves there must Deploy before the Activation ends (`activation`).
fn personalTransportResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.returnToReserves(use.acting_unit.?);
}

fn oneTokenGate(reader: *const Reader, _: abilities.Use) ?Rejection {
    return tokens.refusal(reader.view, 1);
}

/// "Anywhere on the battlefield more than 10" away from any Enemy model."
fn warpConduitCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .point) return .target_illegal;
    const size = tokens.radius(.faction_indicator) orelse return .ability_not_implemented;
    if (oneTokenGate(reader, use)) |why| return why;
    const circle: geometry.Circle = .{ .centre = use.targets[0].point, .radius = size };
    if (tokens.placeable(reader, circle, .{})) |why| return why;
    if (enemyWithin(reader, use.player, circle, warp_conduit_enemy_distance)) return .end_illegal;
    return null;
}

/// A card's indicator belongs to no Unit.
fn warpConduitResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const size = tokens.radius(.faction_indicator).?;
    try ctx.addToken(.{
        .id = tokens.nextId(ctx.exec.view()),
        .kind = .faction_indicator,
        .owner = use.player,
        .from_unit = null,
        .circle = .{ .centre = use.targets[0].point, .radius = size },
    });
}

/// Whether a Model of an enemy of `player` is within `distance` of `circle`.
fn enemyWithin(
    reader: *const Reader,
    player: ids.PlayerId,
    circle: geometry.Circle,
    distance: i32,
) bool {
    for (reader.view.units) |unit| {
        if (unit.owner == player or !unit.onBattlefield()) continue;
        for (unit.models) |model| {
            if (geometry.circlesWithin(circle, reader_file.circleOf(model), distance)) return true;
        }
    }
    return false;
}

/// The player's Warp Conduit indicator, which Cleanup takes away at the End of the Round.
fn conduitOf(reader: *const Reader, player: ids.PlayerId) ?u16 {
    for (reader.view.tokens) |token| {
        if (token.kind != .faction_indicator or token.owner != player) continue;
        if (token.ability == .warp_conduit) return token.id;
    }
    return null;
}

fn hasConduit(reader: *const Reader, occasion: abilities.Occasion) bool {
    return conduitOf(reader, occasion.player) != null;
}

/// "May": the answer names the Unit and where its Leading Model goes, or declines.
fn warpConduitAsk(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    if (!hasConduit(&ctx.reader, occasion)) return;
    try ctx.askInput(.{ .player = occasion.player, .kind = .targets });
}

/// One Ground Unit of the player's own in Reserves. A refused Deploy refuses the answer, and the
/// player may still decline (FAQ: the deploy is then wasted).
fn warpConduitDeploy(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Exec.Error!void {
    if (answer.decline) return;
    if (answer.targets.len != 1 or answer.targets[0] != .unit) {
        ctx.rejected = .target_illegal;
        return;
    }
    const path = answer.path orelse {
        ctx.rejected = .end_illegal;
        return;
    };
    const unit = answer.targets[0].unit;
    if (!inReservesToDeploy(&ctx.reader, waiting.player, unit)) {
        ctx.rejected = .target_illegal;
        return;
    }
    const token = conduitOf(&ctx.reader, waiting.player) orelse return;
    // A refusal is left in `ctx.rejected` for the command.
    _ = try arrival_file.deployAtIndicator(ctx, unit, token, path);
}

/// Whether `unit` is a Ground Unit of `player` waiting in Reserves. `ability_input` names only
/// Units there are, and none of the opponent's hidden ones.
fn inReservesToDeploy(reader: *const Reader, player: ids.PlayerId, unit: ids.UnitId) bool {
    const found = reader.unit(unit);
    if (found.owner != player) return false;
    if (found.onBattlefield() or found.destroyed) return false;
    return reader.hasTag(unit, .ground);
}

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
    if (use.targets.len != 0) return .target_illegal;
    return if (use.path == null) .end_illegal else null;
}

fn warpInResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    // A refusal refuses the command (`Ctx.rejected`).
    _ = try ctx.place(use.acting_unit.?, use.path.?, warp_in_place_distance, .{});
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

/// The Unit that took the upgrade asks for its own IMPACT; immunity is the target's to say.
fn myLifeForAiurAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or holder.owner.owner != .unit or question.* != .impact) return;
    if (question.impact.attacker != holder.owner.owner.unit) return;
    question.impact.dice_per_model +|= 1;
}
