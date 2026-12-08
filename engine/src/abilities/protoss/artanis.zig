//! Abilities the Artanis Unit prints, upgrades included: add one here.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const characteristics = @import("../../rules/characteristics.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const scene = @import("../../query/scene.zig");
const sequence = @import("../../attack/sequence.zig");
const target_queries = @import("../../query/targets.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Event = @import("../../event.zig").Event;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;
const shared = @import("shared.zig");
const coversFriend = shared.coversFriend;
const ownUnit = shared.ownUnit;

// Distances in 1/100 inch, as the cards print them.
const hierarchs_stand_distance = 800;

pub const hierarchs_stand: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = hierarchsStandEligible,
    .resolve = hierarchsStandResolve,
    .redirects = true,
    .intercept = hierarchsStandIntercept,
};
pub const lightning_dash: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_succeeded},
    .eligible = ownChargeSucceeded,
    .check = lightningDashCheck,
    .resolve = lightningDashResolve,
};
pub const phase_prism: Ability = .{ .kind = .passive, .arrive = phasePrismArrive };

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
    const bonus = target_queries.chargeRollOf(reader, charged.unit).bonus;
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
/// it can be charged is the Charge's own to say (`Ctx.declareCharge`). Not `aim.oneUnitRefusal`:
/// it is an enemy of the charger, not of `use.player`'s Unit, and nothing is measured.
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
/// time."
fn lightningDashResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.declareCharge(.{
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

/// Only where Artanis is a valid target.
fn hierarchsStandEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const artanis = ownUnit(occasion) orelse return false;
    const attack = occasion.trigger.attack_declared;
    if (std.mem.findScalar(ids.UnitId, attack.redirectable, artanis) == null) return false;
    return coversFriend(reader, artanis, attack, hierarchs_stand_distance);
}

fn hierarchsStandResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const artanis = use.owner.unit;
    // Refused here, the whole command is: nothing is paid.
    try ctx.redirectAttack(artanis);
    try ctx.attackModifiers(.{ .evade_granted = true });
    try ctx.addEffect(artanis, .{
        .source = .hierarchs_stand,
        .from_unit = artanis,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_activation,
    });
}

/// R-117.
fn hierarchsStandIntercept(
    reader: *const Reader,
    artanis: ids.UnitId,
    attack: Trigger.Attack,
) ?sequence.Modifiers {
    if (attack.target == artanis) return null;
    if (!coversFriend(reader, artanis, attack, hierarchs_stand_distance)) return null;
    return .{ .evade_granted = true };
}
