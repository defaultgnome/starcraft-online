//! Terran abilities, batch T3, one declaration per `AbilityId`.

const std = @import("std");
const data = @import("data");
const abilities = @import("../../abilities.zig");
const activation = @import("../../flow/activation.zig");
const cards = @import("../cards.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const tokens = @import("../tokens.zig");
const Ability = abilities.Ability;
const CardIndex = @import("../../player.zig").CardIndex;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = @import("../../rules/characteristics.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

const assert = std.debug.assert;

// Distances in 1/100 inch, as the cards print them.
const freedom_fighters_distance = 800;
const ghost_visor_distance = 600;
const orders_distance = 800;
const phase_reactor_distance = 600;
const ready_for_pickup_distance = 1200;
const scanner_sweep_distance = 600;
const missile_distance = 1200;
const seeker_strike_distance = 800;

/// Seeker Missile: HITS 4 (2).
const seeker_hits = 4;
const seeker_damage = 2;
/// Orders, in the order the card lists its effects.
const OrdersOption = enum(u8) { critical_hit, no_penalty, clear_marker };
/// The Nova weapon Operational Efficiency names.
const canister_rifle = "C-20A Canister Rifle";

pub const additional_supply_depots: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = rememberOnSelf,
    .answer = depotsAnswer,
};
// Named with the use it discounts (R-104), so no window ever offers it.
pub const advanced_training: Ability = .{
    .kind = .reaction,
    .triggers = &.{.ability_cost},
    .eligible = never,
    .resolve = nothing,
    .answer = advancedTrainingAnswer,
};
pub const corvid_reactor: Ability = .{ .kind = .passive, .answer = corvidAnswer };
pub const freedom_fighters: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = freedomFightersAnswer,
};
pub const ghost_visor: Ability = .{ .kind = .passive, .aura = true, .answer = ghostVisorAnswer };
pub const operational_efficiency: Ability = .{
    .kind = .passive,
    .triggers = &.{.attack_resolved},
    .on = efficiencyOn,
    .resume_ = efficiencyResume,
};
pub const orders: Ability = .{
    .kind = .active,
    .option_count = @typeInfo(OrdersOption).@"enum".field_names.len,
    .cost = ordersCost,
    .check = ordersCheck,
    .resolve = ordersResolve,
};
pub const phase_reactor_suit: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .gate = unengagedGate,
    .check = phaseReactorCheck,
    .resolve = phaseReactorResolve,
};
pub const ready_for_pickup: Ability = .{
    .kind = .active,
    .gate = actionGate,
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
pub const seeker_missile: Ability = .{
    .kind = .active,
    .check = seekerCheck,
    .resolve = seekerResolve,
    .triggers = &.{.phase_ending},
    .on = seekerOn,
    .answer = seekerAnswer,
};
pub const spec_ops_armour: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = spectreResolve,
};
pub const strap_in: Ability = .{ .kind = .active, .check = strapCheck, .resolve = strapResolve };
pub const tactical_retreat: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = rememberOnSelf,
    .answer = retreatAnswer,
};
pub const tactical_stealth_suit: Ability = .{
    .kind = .passive,
    .triggers = &.{.action_resolved},
    .on = stealthOn,
};

fn noTargetCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

fn never(_: *const Reader, _: abilities.Occasion) bool {
    return false;
}

fn nothing(_: *Ctx, _: abilities.Use) Exec.Error!void {}

/// An Effect on the active Unit that the source's `answer` reads until the End of the Round.
fn rememberOnSelf(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try remember(ctx, use.ability, use.acting_unit.?);
}

fn remember(ctx: *Ctx, source: data.AbilityId, unit: ids.UnitId) Exec.Error!void {
    try ctx.addEffect(unit, .{ .source = source, .kind = .{ .ability_defined = .{ 0, 0 } } });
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

/// R-139: the first Special Ability of the Round spends it, whatever it is aimed at.
fn corvidAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .ability_cost) return;
    // A Unit's upgrade: no card prints it.
    const raven = holder.owner.owner.unit;
    const asked = &question.ability_cost;
    if (asked.unit != raven) return;
    if (reader.findEffect(raven, .corvid_reactor) != null) return;
    asked.spend(.{ .source = .corvid_reactor, .lasts = .end_of_round });
    // R-120: closest by edge distance from any Raven Model, and every Unit that ties.
    var found: [geometry.limits.board_model_count_max]ids.UnitId = undefined;
    const closest = reader.closestEnemies(raven, &found);
    const targets = asked.targets orelse {
        // Not aimed yet: listed at the lower price only if a missile could select one of them.
        const missile = asked.ability == .anti_armour_missile or asked.ability == .seeker_missile;
        if (missile and anySelectable(reader, raven, closest)) asked.reduction += 1;
        return;
    };
    for (targets) |target| {
        if (target != .unit) continue;
        if (std.mem.findScalar(ids.UnitId, closest, target.unit) == null) continue;
        asked.reduction += 1;
        return;
    }
}

/// Whether the Raven's missiles, which share a range, could select one of `enemies`.
fn anySelectable(reader: *const Reader, raven: ids.UnitId, enemies: []const ids.UnitId) bool {
    for (enemies) |enemy| {
        const owner: @import("../../command.zig").AbilityOwner = .{ .unit = raven };
        if (reader.targetRefusal(owner, enemy, missile_distance, .{}) == null) return true;
    }
    return false;
}

fn freedomFightersAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or question.* != .objective_supply) return;
    const raynor = holder.owner.owner.unit;
    const asked = &question.objective_supply;
    if (reader.isEnemy(raynor, asked.unit)) return;
    const near = raynor == asked.unit or
        reader.unitWithin(raynor, asked.unit, freedom_fighters_distance);
    if (near) asked.floor = @max(asked.floor, 1);
}

fn ghostVisorAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .detection) return;
    const nova = holder.owner.owner.unit;
    const asked = &question.detection;
    if (!reader.isEnemy(nova, asked.unit)) return;
    if (reader.unitWithin(nova, asked.unit, ghost_visor_distance)) asked.detected = true;
}

fn efficiencyOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const nova = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    const attack = occasion.trigger.attack_resolved;
    if (attack.unit != nova) return;
    if (!std.mem.eql(u8, attack.weapon, canister_rifle)) return;
    if (!attack.destroyed and attack.supply_reduced == 0) return;
    var count: u8 = 0;
    while (readiable(&ctx.reader, occasion.player, count) != null) count += 1;
    if (count == 0) return;
    // R-140: the "may" is always taken.
    if (count == 1) return readyNth(ctx, occasion.player, 0);
    // R-122
    try ctx.choose(.{ .player = occasion.player, .option_count = count, .default = 0 });
}

fn efficiencyResume(ctx: *Ctx, waiting: Ctx.Waiting, option: u8) Exec.Error!void {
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

fn ordersCost(_: *const Reader, use: abilities.Use) u8 {
    const option: OrdersOption = @fromBackingInt(use.option);
    return switch (option) {
        .critical_hit, .no_penalty => 1,
        .clear_marker => 2,
    };
}

fn ordersCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const friend = use.targets[0].unit;
    if (friend == use.acting_unit.?) return .target_illegal;
    if (reader.owner(friend) != use.player) return .target_illegal;
    if (!reader.hasTag(friend, .biological)) return .target_illegal;
    const option: OrdersOption = @fromBackingInt(use.option);
    const marked = reader.unit(friend).activated_in != null;
    if (option == .clear_marker and !marked) return .target_illegal;
    return reader.targetRefusal(use.owner, friend, orders_distance, .{});
}

fn ordersResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const friend = use.targets[0].unit;
    const option: OrdersOption = @fromBackingInt(use.option);
    switch (option) {
        // R-099
        .critical_hit => try ctx.addEffect(friend, .{
            .source = .orders,
            .kind = .{ .weapon_keyword = .{
                .weapon = null,
                .keyword = .{ .critical_hit = 2 },
                .first_only = true,
            } },
        }),
        // Tactical Retreat's words exactly. Under its name, as a second Orders Effect would
        // replace the CRITICAL HIT one on the same Unit (R-047).
        .no_penalty => try remember(ctx, .tactical_retreat, friend),
        .clear_marker => try ctx.clearActivation(friend),
    }
}

fn phaseReactorCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0 or use.path == null) return .target_illegal;
    return unengagedGate(reader, use);
}

fn unengagedGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    return if (reader.engaged(use.acting_unit.?)) .unit_engaged else null;
}

fn phaseReactorResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    // A refusal is kept by `ctx` and refuses the command.
    _ = try ctx.place(use.acting_unit.?, use.path.?, phase_reactor_distance, .{});
}

fn pickupCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (actionGate(reader, use)) |why| return why;
    if (use.targets.len != 0 or use.path == null) return .target_illegal;
    return null;
}

/// "Instead of performing an action" (R-101).
fn actionGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    const taken = activation.actionTaken(reader.view, use.acting_unit.?);
    return if (taken) .not_eligible_now else null;
}

/// R-101
fn pickupResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const unit = use.acting_unit.?;
    const path = use.path.?;
    const refused = try ctx.place(unit, path, ready_for_pickup_distance, .{
        .keeps_out_of_engagement = true,
    });
    if (refused != null) return;
    try ctx.consumeAction();
}

fn scannerCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .point) return .target_illegal;
    const radius = tokens.radius(.faction_indicator) orelse return .ability_not_implemented;
    if (tokens.refusal(reader.view, 1)) |why| return why;
    return tokens.placeable(reader, .{ .centre = use.targets[0].point, .radius = radius }, .{});
}

fn scannerResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addToken(.{
        .id = tokens.nextId(ctx.reader.view),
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

fn seekerCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const enemy = use.targets[0].unit;
    if (reader.owner(enemy) == use.player) return .target_illegal;
    return reader.targetRefusal(use.owner, enemy, missile_distance, .{});
}

fn seekerResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .seeker_missile,
        .from_unit = use.acting_unit.?,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// FAQ: it still functions after the Raven is destroyed.
fn seekerOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    // The Raven's own upgrade hears the Trigger too; only the marked Unit's Effect acts.
    const marked = occasion.effect orelse return;
    if (occasion.trigger.phase_ending.phase != .assault) return;
    const enemy = occasion.carrier.?;
    if (!ctx.reader.onBattlefield(enemy)) return;
    const raven = marked.from_unit.?;
    const near = ctx.reader.unitWithin(raven, enemy, seeker_strike_distance);
    if (!near and !ctx.reader.hasStatus(enemy, .stationary)) return;
    try ctx.hits(.{ .unit = enemy, .count = seeker_hits, .damage = seeker_damage });
}

fn seekerAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .evade_granted) return;
    const asked = &question.evade_granted;
    if (asked.defender != holder.effect.unit or asked.attack_kind != .hits) return;
    if (asked.attacker != holder.effect.effect.from_unit) return;
    if (reader.engaged(asked.defender)) asked.granted = true;
}

/// HIDDEN until the Unit performs another action (R-100).
fn spectreResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = use.ability,
        .kind = .{ .status_grant = .hidden },
        .expires = .until_action,
    });
}

fn strapCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const unit = use.acting_unit.?;
    if (activation.actionTaken(reader.view, unit)) return .not_eligible_now;
    if (use.targets.len != 0 or reader.hasTag(unit, .flying)) return .target_illegal;
    return if (reader.engaged(unit)) .unit_engaged else null;
}

/// R-101
fn strapResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.consumeAction();
    try ctx.returnToReserves(use.acting_unit.?);
}

fn retreatAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .disengage_penalty) return;
    const asked = &question.disengage_penalty;
    if (asked.unit == holder.effect.unit) asked.ignored = true;
}

fn stealthOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const nova = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    if (occasion.trigger.action_resolved.unit != nova) return;
    try ctx.addStatus(nova, .hidden);
}
