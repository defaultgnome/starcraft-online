//! Zerg abilities, batch Z6, one declaration per `AbilityId`: the ways a Zerg Unit arrives from
//! Reserves (`abilities/arrival.zig`).
//!
//! Ventral Sacs is refused while the data gives a Faction Indicator no size (D13), and is not
//! listed as usable until then.

const std = @import("std");
const data = @import("data");
const abilities = @import("../../abilities.zig");
const arrival_file = @import("../arrival.zig");
const command = @import("../../command.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const reader_file = @import("../reader.zig");
const tokens = @import("../tokens.zig");
const Ability = abilities.Ability;
const Arrival = abilities.Arrival;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Permit = abilities.Permit;
const Reader = reader_file.Reader;
const Rejection = @import("../../rejection.zig").Rejection;

// Distances in 1/100 inch.
const ambush_place = 1800;
const ambush_enemy_distance = 1000;
const push_enemy_distance = 1000;
const sacs_enemy_distance = 1000;

const drop_supply_per_round = 1;

pub const burrow_ambush: Ability = .{ .kind = .passive, .arrive = ambushArrive };
pub const infested_drop: Ability = .{ .kind = .passive, .arrive = dropArrive };
pub const timing_push: Ability = .{
    .kind = .active,
    // The Deploy command names it; there is nothing to use by itself.
    .check = onlyByDeploying,
    .resolve = resolveNothing,
    .arrive = pushArrive,
};
pub const ventral_sacs_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = sacsGate,
    .check = sacsCheck,
    .resolve = sacsResolve,
    .triggers = &.{.round_ending},
    .eligible = sacsDue,
    .on = sacsAsk,
    .resume_input = sacsDeploy,
};
pub const ventral_sacs = Ability.sizedBy(&.{.faction_indicator}, ventral_sacs_written);

/// FAQ: also from a Unit whose Base serves as an Entry Edge. The engine asks that Unit's own
/// abilities whether it serves too, so another burrower must not pass for one. (The Omega
/// Worm's Omega Network is not written: D12.)
fn ambushArrive(reader: *const Reader, arrival: Arrival) Permit {
    switch (arrival.via) {
        .place_from_entry_edge => {},
        .entry_unit => |from| {
            if (!printsAbility(reader, from.unit, .infested_drop)) {
                return .{ .refused = .target_illegal };
            }
        },
        else => return .{ .refused = .not_eligible_now },
    }
    return .{ .allowed = .{
        .place = ambush_place,
        .enemy_distance_more_than = ambush_enemy_distance,
        .ends_activation = true,
    } };
}

fn printsAbility(reader: *const Reader, unit: ids.UnitId, ability: data.AbilityId) bool {
    for (reader.profile(unit).abilities) |text| {
        if (text.id == ability) return true;
    }
    return false;
}

/// The limit holds whoever's ability allows the arrival: `arrival` counts a Burrow Ambush
/// through the Base against it (FAQ).
fn dropArrive(_: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .entry_unit) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .supply_per_round_max = drop_supply_per_round } };
}

fn pushArrive(reader: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .table_edge) return .{ .refused = .not_eligible_now };
    const profile = reader.profile(arrival.unit);
    // R-153
    if ((profile.variant_of orelse profile.id) != .zergling) {
        return .{ .refused = .target_illegal };
    }
    return .{ .allowed = .{ .enemy_distance_more_than = push_enemy_distance } };
}

fn onlyByDeploying(_: *const Reader, _: abilities.Use) ?Rejection {
    return .not_eligible_now;
}

fn resolveNothing(_: *Ctx, _: abilities.Use) Exec.Error!void {}

fn sacsGate(reader: *const Reader, _: abilities.Use) ?Rejection {
    return tokens.refusal(reader.view, 1);
}

fn sacsCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const radius = tokens.radius(.faction_indicator) orelse return .ability_not_implemented;
    if (use.targets.len != 1 or use.targets[0] != .point) return .target_illegal;
    if (sacsGate(reader, use)) |why| return why;
    const circle: geometry.Circle = .{ .centre = use.targets[0].point, .radius = radius };
    if (tokens.placeable(reader, circle, .{})) |why| return why;
    return if (enemyWithin(reader, use.player, circle, sacs_enemy_distance)) .end_illegal else null;
}

fn enemyWithin(
    reader: *const Reader,
    player: ids.PlayerId,
    circle: geometry.Circle,
    distance: i32,
) bool {
    for (reader.view.units) |unit| {
        if (unit.owner == player or !unit.onBattlefield()) continue;
        for (unit.models) |model| {
            const enemy = reader_file.circleOf(model);
            if (geometry.circlesWithin(circle, enemy, distance)) return true;
        }
    }
    return false;
}

fn sacsResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const radius = tokens.radius(.faction_indicator).?;
    // The card's token: no Unit takes it with it.
    try ctx.addToken(.{
        .id = tokens.nextId(ctx.exec.view()),
        .kind = .faction_indicator,
        .owner = use.player,
        .from_unit = null,
        .circle = .{ .centre = use.targets[0].point, .radius = radius },
    });
}

/// The player's Ventral Sacs indicator. The Round's cleanup removes it, used or not (FAQ).
fn indicatorOf(reader: *const Reader, player: ids.PlayerId) ?u16 {
    for (reader.view.tokens) |token| {
        if (token.owner == player and token.ability == .ventral_sacs) return token.id;
    }
    return null;
}

fn sacsDue(reader: *const Reader, occasion: abilities.Occasion) bool {
    return indicatorOf(reader, occasion.player) != null;
}

fn sacsAsk(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try ctx.askInput(.{ .player = occasion.player, .kind = .generic });
}

/// The Unit named is in Reserves, so nothing may record it before its Deploy reveals it.
fn sacsDeploy(
    ctx: *Ctx,
    _: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Exec.Error!void {
    if (answer.decline) {
        if (answer.targets.len != 0) ctx.rejected = .target_illegal;
        if (answer.path != null) ctx.rejected = .end_illegal;
        return;
    }
    if (answer.targets.len != 1 or answer.targets[0] != .unit) {
        ctx.rejected = .target_illegal;
        return;
    }
    const unit = answer.targets[0].unit;
    if (!ctx.reader.hasTag(unit, .ground)) {
        ctx.rejected = .target_illegal;
        return;
    }
    const path = answer.path orelse {
        ctx.rejected = .end_illegal;
        return;
    };
    const token = indicatorOf(&ctx.reader, ctx.player) orelse return;
    // A refusal is left in `ctx.rejected` for the command.
    _ = try arrival_file.deployAtIndicator(ctx, unit, token, path);
}
