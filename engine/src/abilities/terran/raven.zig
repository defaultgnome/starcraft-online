//! Abilities the Raven Unit prints, upgrades included: add one here.
//! `todo` marks an ability not written yet.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const base_size = @import("../../base_size.zig");
const content = @import("../../content.zig");
const data = @import("data");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const reader_file = @import("../reader.zig");
const Reader = reader_file.Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Arrival = abilities.Arrival;
const Permit = abilities.Permit;

// Distances in 1/100 inch, as the cards print them.
const missile_distance = 1200;
const turret_distance = 600;
const engagement_distance = 100;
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
pub const deploy_auto_turret: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    // Judged only when used: the Auto-Turret is a new Unit.
    .path_rule = .morph,
    .check = turretCheck,
    .resolve = turretResolve,
};
/// Held as an Effect by the Auto-Turret the Raven sets, so it outlives the Raven (FAQ).
pub const explosive_shrapnel_shells: Ability = .{
    .kind = .passive,
    .answer = shrapnelAnswer,
};
pub const internal_tech_module: Ability = .{ .kind = .passive, .arrive = internalTechArrive };
pub const seeker_missile: Ability = .{
    .kind = .active,
    .check = seekerCheck,
    .resolve = seekerResolve,
    .triggers = &.{.phase_ending},
    .on = seekerOn,
    .answer = seekerAnswer,
};

/// R-177: any part of the Auto-Turret's Base is Within 6" of a Model of the Raven.
fn turretCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    const path = use.path orelse return .target_illegal;
    const card = content.unitProfile(reader.view.rules_version, .auto_turret);
    const base: geometry.Circle = .{ .centre = path.to, .radius = base_size.radiusOf(card) };
    for (reader.unit(use.acting_unit.?).models) |model| {
        if (geometry.circlesWithin(base, reader_file.circleOf(model), turret_distance)) return null;
    }
    return .target_out_of_range;
}

fn turretResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const raven = use.acting_unit.?;
    try ctx.setUnit(.auto_turret, use.path.?, .{ .enemy_distance_more_than = engagement_distance });
    const has_shells = std.mem.findScalar(
        data.UpgradeId,
        ctx.reader.unit(raven).upgrades,
        .explosive_shrapnel_shells,
    ) != null;
    if (!has_shells) return;
    const turret = ctx.reader.view.units[ctx.reader.view.units.len - 1].id;
    try ctx.addEffect(turret, .{
        .source = .explosive_shrapnel_shells,
        .from_unit = raven,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_game,
    });
}

/// "The Gauss Cannon of the Auto-Turret set by this Unit gains Surge Type: Light and S-Dice: D3+1".
fn shrapnelAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .weapon) return;
    const asked = &question.weapon;
    if (asked.attacker != holder.effect.unit or asked.id != .gauss_cannon) return;
    asked.surge_tags_added.insert(.light);
    asked.surge_dice = .d3_plus_1;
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
