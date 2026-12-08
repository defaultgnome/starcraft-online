//! Terran abilities that bring Units in or carry them: every Orbital Command and Dropship
//! ability, plus Raynor's Raiders, Barracks Proxy and the Raven modules. Add a new Orbital Command
//! or Dropship ability here.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const arrival_file = @import("../arrival.zig");
const command = @import("../../command.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const reader_file = @import("../reader.zig");
const tokens = @import("../tokens.zig");
const Ability = abilities.Ability;
const Arrival = abilities.Arrival;
const Ctx = @import("../ctx.zig").Ctx;
const Permit = abilities.Permit;
const Question = @import("../../rules/question.zig").Question;
const Reader = reader_file.Reader;
const Rejection = @import("../../rejection.zig").Rejection;

// Distances in 1/100 inch, as the cards print them.
const armed_and_ready_distance = 1000;
const dust_off_distance = 1000;
const internal_tech_distance = 800;
const large_gap = 300;
const large_removes_size_max = 1;
const rapid_reinforcements_place = 1000;
const rapid_reinforcements_distance = 800;
const ready_for_pickup_distance = 1200;
const scanner_sweep_distance = 600;

/// Raiders Roll!: "the CP cost reduced by 1".
const raiders_roll_reduction = 1;

pub const armed_and_ready: Ability = .{
    .kind = .active,
    .check = byDeployingCheck,
    .resolve = Ability.nothing,
    .arrive = armedArrive,
};
pub const comsat_station: Ability = .{
    .kind = .active,
    // A stretch of edge cannot be tried out by the listing.
    .open_aim = true,
    .check = comsatCheck,
    .resolve = comsatResolve,
};
pub const internal_tech_module: Ability = .{ .kind = .passive, .arrive = internalTechArrive };
pub const large: Ability = .{ .kind = .passive, .answer = largeAnswer };
pub const raiders_roll: Ability = .{ .kind = .passive, .answer = raidersAnswer };
pub const rapid_reinforcements: Ability = .{ .kind = .passive, .arrive = reinforcementsArrive };
pub const ready_for_dust_off_written: Ability = .{
    .kind = .active,
    // As Scanner Sweep: a point cannot be tried out, and a token with no size cannot be set.
    .open_aim = true,
    .gate = aim.oneToken,
    .check = dustOffCheck,
    .resolve = dustOffResolve,
    .triggers = &.{.round_ending},
    .eligible = mayDustOff,
    .on = dustOffOn,
};
pub const ready_for_dust_off = Ability.sizedBy(&.{.faction_indicator}, ready_for_dust_off_written);
pub const ready_for_pickup: Ability = .{
    .kind = .active,
    .gate = aim.beforeAction,
    .check = pickupCheck,
    .resolve = pickupResolve,
    .takes_path = true,
    .open_aim = true,
};
pub const scanner_sweep_written: Ability = .{
    .kind = .active,
    // A point cannot be tried out; while the token has no size every point is refused.
    .open_aim = true,
    .check = scannerCheck,
    .resolve = scannerResolve,
    .aura = true,
    .answer = scannerAnswer,
};
pub const scanner_sweep = Ability.sizedBy(&.{.faction_indicator}, scanner_sweep_written);
pub const strap_in: Ability = .{ .kind = .active, .check = strapCheck, .resolve = strapResolve };

/// The Deploy command that names the ability is its use (`Ability.arrive`).
fn byDeployingCheck(_: *const Reader, _: abilities.Use) ?Rejection {
    return .not_eligible_now;
}

fn armedArrive(reader: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .table_edge) return .{ .refused = .not_eligible_now };
    if (!reader.hasTag(arrival.unit, .biological)) return .{ .refused = .target_illegal };
    if (arrival_file.anotherDeployedThisRound(reader, arrival.unit, .biological)) {
        return .{ .refused = .ability_used_up };
    }
    return .{ .allowed = .{ .enemy_distance_more_than = armed_and_ready_distance } };
}

fn comsatCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .edge) return .target_illegal;
    return null;
}

fn comsatResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try arrival_file.denyEdge(ctx, 1 - use.player, use.targets[0].edge);
}

fn internalTechArrive(_: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .table_edge) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .enemy_distance_more_than = internal_tech_distance } };
}

fn largeAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .movement_rules) return;
    question.movement_rules.gap_clearance = large_gap;
    question.movement_rules.removes_size_max = large_removes_size_max;
}

fn raidersAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner) return;
    const raiders = holder.owner.owner.unit;
    // "Nominated to deploy from Reserves".
    if (reader.onBattlefield(raiders)) return;
    switch (question.*) {
        .usable_in_reserves => |*asked| {
            if (asked.unit == raiders and asked.ability == .stimpack) asked.allowed = true;
        },
        .ability_cost => |*asked| {
            if (asked.unit != raiders or asked.ability != .stimpack) return;
            asked.reduction += raiders_roll_reduction;
        },
        else => {},
    }
}

/// "This Unit" PLACEs itself: the ability allows no other Unit to PLACE from it.
fn reinforcementsArrive(_: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .place_from) return .{ .refused = .not_eligible_now };
    const enabler = arrival.via.place_from.enabler;
    if (!std.meta.eql(enabler, command.AbilityOwner{ .unit = arrival.unit })) {
        return .{ .refused = .not_eligible_now };
    }
    return .{ .allowed = .{
        .place = rapid_reinforcements_place,
        .enemy_distance_more_than = rapid_reinforcements_distance,
        .ends_activation = true,
    } };
}

/// "Anywhere on the battlefield more than 10\" away from any Enemy model".
fn dustOffCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .point) return .target_illegal;
    const size = tokens.radius(.faction_indicator) orelse return .ability_not_implemented;
    if (aim.oneToken(reader, use)) |why| return why;
    const circle: geometry.Circle = .{ .centre = use.targets[0].point, .radius = size };
    if (tokens.placeable(reader, circle, .{})) |why| return why;
    const near = reader.enemyModelWithin(use.player, circle, dust_off_distance);
    return if (near) .end_illegal else null;
}

fn dustOffResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    _ = try ctx.addToken(.{
        .kind = .faction_indicator,
        .owner = use.player,
        .from_unit = null,
        .circle = .{
            .centre = use.targets[0].point,
            .radius = tokens.radius(.faction_indicator).?,
        },
    });
}

/// The indicator this ability set for the player.
fn indicatorOf(reader: *const Reader, player: ids.PlayerId) ?u16 {
    for (reader.view.tokens) |token| {
        if (token.owner == player and token.ability == .ready_for_dust_off) return token.id;
    }
    return null;
}

/// Under Closed Lists the question is asked whatever is in Reserves: asking only when a Ground
/// Unit is there would tell the opponent so (ADR-0012).
fn mayDustOff(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (indicatorOf(reader, occasion.player) == null) return false;
    if (reader.view.roster == .closed) return true;
    for (reader.view.units) |unit| {
        if (unit.owner != occasion.player or unit.deployed or unit.destroyed) continue;
        if (reader.hasTag(unit.id, .ground)) return true;
    }
    return false;
}

fn dustOffOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    if (!mayDustOff(&ctx.reader, occasion)) return;
    try ctx.askInput(.{ .player = occasion.player, .kind = .generic }, dustOffInput);
}

/// The answer names the Unit and where its Leading Model goes, or declines. A refusal refuses
/// the answer, and the player may still decline.
fn dustOffInput(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Ctx.Error!void {
    if (answer.decline) return;
    if (answer.targets.len != 1 or answer.targets[0] != .unit) return ctx.refuse(.target_illegal);
    const unit = answer.targets[0].unit;
    // Another player's is `deployAtIndicator`'s to refuse.
    const own_and_flying = ctx.reader.owner(unit) == waiting.player and
        !ctx.reader.hasTag(unit, .ground);
    if (own_and_flying) return ctx.refuse(.target_illegal);
    const path = answer.path orelse return ctx.refuse(.end_illegal);
    // Only an indicator's owner is asked, and only Cleanup, after the answer, removes it.
    const token = indicatorOf(&ctx.reader, waiting.player).?;
    try arrival_file.deployAtIndicator(ctx, unit, token, path);
}

fn pickupCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.beforeAction(reader, use)) |why| return why;
    if (aim.noTarget(reader, use)) |why| return why;
    if (use.path == null) return .target_illegal;
    return null;
}

/// R-101
fn pickupResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const unit = use.acting_unit.?;
    const path = use.path.?;
    try ctx.place(unit, path, ready_for_pickup_distance, .{
        .keeps_out_of_engagement = true,
    });
    try ctx.consumeAction();
}

fn scannerCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .point) return .target_illegal;
    const radius = tokens.radius(.faction_indicator) orelse return .ability_not_implemented;
    if (aim.oneToken(reader, use)) |why| return why;
    return tokens.placeable(reader, .{ .centre = use.targets[0].point, .radius = radius }, .{});
}

fn scannerResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    _ = try ctx.addToken(.{
        .kind = .faction_indicator,
        .owner = use.player,
        .from_unit = use.acting_unit.?,
        .circle = .{
            .centre = use.targets[0].point,
            .radius = tokens.radius(.faction_indicator).?,
        },
    });
}

fn scannerAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .token or question.* != .detection) return;
    const token = holder.token;
    const asked = &question.detection;
    if (reader.owner(asked.unit) == token.owner) return;
    if (reader.tokenWithin(asked.unit, token.id, scanner_sweep_distance)) asked.detected = true;
}

fn strapCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const unit = use.acting_unit.?;
    if (aim.beforeAction(reader, use)) |why| return why;
    if (aim.noTarget(reader, use)) |why| return why;
    if (reader.hasTag(unit, .flying)) return .target_illegal;
    return aim.unengaged(reader, use);
}

/// R-101
fn strapResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.consumeAction();
    try ctx.returnToReserves(use.acting_unit.?);
}
