//! Abilities the Raven Unit prints, upgrades included: add one here.
//! `todo` marks an ability not written yet.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Arrival = abilities.Arrival;
const Permit = abilities.Permit;

// Distances in 1/100 inch, as the cards print them.
const missile_distance = 1200;
const seeker_strike_distance = 800;
const internal_tech_distance = 800;

/// Seeker Missile: HITS 4 (2).
const seeker_hits = 4;

const seeker_damage = 2;

/// In 1/100 inch.
const anti_armour_missile_range = 1200;

const anti_armour_missile_debuff = 1;

pub const anti_armour_missile: Ability = .{
    .kind = .active,
    .check = antiArmourMissileCheck,
    .resolve = antiArmourMissileResolve,
};
pub const corvid_reactor: Ability = .{ .kind = .passive, .answer = corvidAnswer };
// Blocked (#22, D12): no Unit profile for the Auto-Turret it sets.
pub const deploy_auto_turret = Ability.todo(.active);
// Blocked (#22, D12): no Unit profile for the Auto-Turret, whose Gauss Cannon it changes.
pub const explosive_shrapnel_shells = Ability.todo(.passive);
pub const internal_tech_module: Ability = .{ .kind = .passive, .arrive = internalTechArrive };
pub const seeker_missile: Ability = .{
    .kind = .active,
    .check = seekerCheck,
    .resolve = seekerResolve,
    .triggers = &.{.phase_ending},
    .on = seekerOn,
    .answer = seekerAnswer,
};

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

fn seekerCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{ .side = .enemy, .range = missile_distance });
}

fn seekerResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .seeker_missile,
        .from_unit = use.acting_unit.?,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// FAQ: it still functions after the Raven is destroyed.
fn seekerOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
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

fn internalTechArrive(_: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .table_edge) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .enemy_distance_more_than = internal_tech_distance } };
}

fn antiArmourMissileCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{
        .side = .enemy,
        .range = anti_armour_missile_range,
    });
}

fn antiArmourMissileResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .anti_armour_missile,
        .from_unit = use.acting_unit,
        .kind = .{ .debuff = .{ .characteristic = .armour, .amount = anti_armour_missile_debuff } },
    });
}
