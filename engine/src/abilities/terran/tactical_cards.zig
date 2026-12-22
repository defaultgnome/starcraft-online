//! Abilities of the Terran Tactical cards that no Terran Unit prints: add one here.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const arrival_file = @import("../arrival.zig");
const command = @import("../../command.zig");
const data = @import("data");
const effect = @import("../../effect.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const impact = @import("../impact.zig");
const tokens = @import("../tokens.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Trigger = @import("../../trigger.zig").Trigger;
const Rejection = @import("../../rejection.zig").Rejection;
const Arrival = abilities.Arrival;
const Permit = abilities.Permit;
const rememberOnSelf = @import("../self_effects.zig").rememberOnSelf;

// Distances in 1/100 inch, as the cards print them.
const armed_and_ready_distance = 1000;
const dust_off_distance = 1000;
const scanner_sweep_distance = 600;

const field_repair_heal = 2;

/// In 1/100 inch.
const go_go_go_distance = 200;

/// The Nova weapon Operational Efficiency names.
pub const additional_supply_depots: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = rememberOnSelf,
    .answer = depotsAnswer,
};
// Named with the use it discounts (R-104), so no window ever offers it.
pub const advanced_training: Ability = .{
    .kind = .reaction,
    .triggers = &.{.ability_cost},
    .eligible = Ability.never,
    .resolve = Ability.nothing,
    .answer = advancedTrainingAnswer,
};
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
    .target_kind = .edge,
    .resolve = comsatResolve,
};
pub const crystalline_alloy: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = mechanicalEligible,
    .for_unit = aim.armourRollUnit,
    .resolve = crystallineAlloyResolve,
};
pub const field_repair: Ability = .{
    .kind = .active,
    .check = fieldRepairCheck,
    .resolve = fieldRepairResolve,
};
pub const go_go_go: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .move = go_go_go_distance },
    // A Move refuses an Engaged Unit wherever it goes.
    .futile = aim.unengaged,
    .gate = goGoGoGate,
    .check = goGoGoCheck,
    .resolve = goGoGoResolve,
};
pub const infantry_armor: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = biologicalEligible,
    .for_unit = aim.armourRollUnit,
    .resolve = toughResolve,
};
pub const infantry_weapons: Ability = .{
    .kind = .active,
    .check = biological,
    .resolve = infantryWeaponsResolve,
};
pub const lets_have_a_blast: Ability = .{
    .kind = .active,
    .check = biological,
    .resolve = blastResolve,
};
pub const pound_em_flat: Ability = .{
    .kind = .active,
    .check = stationaryMechanical,
    .resolve = poundResolve,
};
pub const ready_for_dust_off_written: Ability = .{
    .kind = .active,
    // As Scanner Sweep: a point cannot be tried out, and a token with no size cannot be set.
    .open_aim = true,
    .gate = aim.oneToken,
    .check = dustOffCheck,
    .target_kind = .point,
    .resolve = dustOffResolve,
    .triggers = &.{.round_ending},
    .eligible = mayDustOff,
    .on = dustOffOn,
};
pub const ready_for_dust_off = Ability.sizedBy(&.{.faction_indicator}, ready_for_dust_off_written);
pub const scanner_sweep_written: Ability = .{
    .kind = .active,
    // A point cannot be tried out; while the token has no size every point is refused.
    .open_aim = true,
    .check = scannerCheck,
    .target_kind = .point,
    .resolve = scannerResolve,
    .aura = true,
    .answer = scannerAnswer,
};
pub const scanner_sweep = Ability.sizedBy(&.{.faction_indicator}, scanner_sweep_written);
pub const strap_in: Ability = .{ .kind = .active, .check = strapCheck, .resolve = strapResolve };
pub const vehicle_plating: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = mechanicalEligible,
    .for_unit = aim.armourRollUnit,
    .resolve = toughResolve,
};
pub const vehicle_weapons: Ability = .{
    .kind = .active,
    .check = mechanical,
    .resolve = vehicleWeaponsResolve,
};

/// IMPACT (1) 4+, which the card gives a Unit whatever its own Devastating Charge says.
const terran_charge_impact: impact.Printed = .{ .dice_per_model = 1, .target_number = 4 };

pub const terran_charge: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_succeeded},
    .eligible = friendlyBiologicalCharger,
    .for_unit = chargeSucceededUnit,
    .resolve = terranChargeResolve,
};

fn chargeSucceededUnit(trigger: Trigger) ids.UnitId {
    return trigger.charge_succeeded.unit;
}

fn friendlyBiologicalCharger(reader: *const Reader, occasion: abilities.Occasion) bool {
    const charger = occasion.trigger.charge_succeeded.unit;
    if (reader.owner(charger) != occasion.player) return false;
    return reader.hasTag(charger, .biological);
}

/// It follows the Unit's own IMPACT, which `charge_succeeded` waits behind.
fn terranChargeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.impactAfterCharge(use.trigger.?.charge_succeeded, terran_charge_impact);
}

fn biological(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (!reader.hasTag(use.acting_unit.?, .biological)) return .target_illegal;
    return aim.noTarget(reader, use);
}

fn mechanical(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (!reader.hasTag(use.acting_unit.?, .mechanical)) return .target_illegal;
    return aim.noTarget(reader, use);
}

fn stationaryMechanical(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (mechanical(reader, use)) |why| return why;
    return if (reader.hasStatus(use.acting_unit.?, .stationary)) null else .not_eligible_now;
}

/// "The first Ranged Weapon used gains" (R-099).
fn grantFirstRanged(
    ctx: *Ctx,
    use: abilities.Use,
    keyword: effect.WeaponKeyword,
) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = use.ability,
        .kind = .{ .weapon_keyword = .{
            .weapon = null,
            .phase = .assault,
            .keyword = keyword,
            .first_only = true,
        } },
    });
}

fn infantryWeaponsResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grantFirstRanged(ctx, use, .{ .critical_hit = 1 });
}

fn vehicleWeaponsResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grantFirstRanged(ctx, use, .{ .critical_hit = 1 });
}

fn blastResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grantFirstRanged(ctx, use, .{ .anti_evade = 1 });
}

fn poundResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grantFirstRanged(ctx, use, .{ .precision = 2 });
}

fn depotsAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .objective_supply) return;
    const asked = &question.objective_supply;
    if (asked.unit != holder.effect.unit) return;
    asked.addOnce(.additional_supply_depots, 1);
}

/// "When a Friendly Support Unit activates a Special Ability that costs CP". Only the card's
/// own player is asked.
fn advancedTrainingAnswer(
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

fn toughResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .tough = 1 } });
}

fn crystallineAlloyResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .dodge = 2 } });
}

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

/// "Anywhere on the battlefield more than 10\" away from any Enemy model".
fn dustOffCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.onePoint(reader, use)) |why| return why;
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
    return tokens.setBy(reader.view, player, .ready_for_dust_off);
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
    try ctx.askInput(.{
        .player = occasion.player,
        .kind = .generic,
        .indicator = indicatorOf(&ctx.reader, occasion.player),
    }, dustOffInput);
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

fn scannerCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.onePoint(reader, use)) |why| return why;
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

/// The Move itself is judged as it is made: a refused one refuses the command.
fn goGoGoCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (goGoGoGate(reader, use)) |why| return why;
    if (use.path == null) return .end_illegal;
    return aim.noTarget(reader, use);
}

fn goGoGoGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    return if (reader.hasTag(use.acting_unit.?, .biological)) null else .target_illegal;
}

fn goGoGoResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.extraMove(use.acting_unit.?, use.path.?, go_go_go_distance);
}

fn fieldRepairCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (!reader.hasTag(use.acting_unit.?, .mechanical)) return .target_illegal;
    return aim.noTarget(reader, use);
}

fn fieldRepairResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.heal(use.acting_unit.?, field_repair_heal);
}
