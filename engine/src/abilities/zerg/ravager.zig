//! Abilities the Ravager Unit prints, upgrades included: add one here.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const command = @import("../../command.zig");
const data = @import("data");
const ids = @import("../../ids.zig");
const tokens = @import("../tokens.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const namedSpot = shared.namedSpot;
const oneTokenRefusal = shared.oneTokenRefusal;
const setToken = shared.setToken;
const tokenAt = shared.tokenAt;

// Distances in 1/100 inch.
const bile_range = 1400;
const bile_area = 100;
const bile_area_bloated = 200;
const deep_tunnel_range = 1200;

const bile_hits = 5;
const bile_hit_damage = 1;
const potent_bile_armour_debuff = 1;

pub const bloated_bile_ducts: Ability = .{ .kind = .passive };
pub const corrosive_bile_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = corrosiveBileGate,
    .check = corrosiveBileCheck,
    .target_kind = .point,
    .resolve = corrosiveBileResolve,
    // The tokens outlast their Ravager, so they are what listens.
    .triggers = &.{.phase_ending},
    .listens_from_token = true,
    .eligible = corrosiveBileDue,
    .on = corrosiveBileBursts,
};
pub const corrosive_bile = Ability.sizedBy(&.{.corrosive_bile}, corrosive_bile_written);
pub const deep_tunnel: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = deepTunnelCheck,
    .answer_path = .{ .near_token = .ravager_burrow },
    .target_kind = .point,
    .resolve = deepTunnelResolve,
    .triggers = &.{.round_ending},
    .eligible = deepTunnelDue,
    .on = deepTunnelAsk,
};
pub const potent_bile: Ability = .{ .kind = .passive };

/// One token for each Model.
fn corrosiveBileGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    const models = reader.unit(use.acting_unit.?).models.len;
    return tokens.refusal(reader.view, @intCast(models));
}

/// One point for each Model, within range of that Model, in Model order.
fn corrosiveBileCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const radius = tokens.radius(.corrosive_bile) orelse return .ability_not_implemented;
    const unit = use.acting_unit.?;
    const models = reader.unit(unit).models.len;
    if (use.countRefused(models)) return .target_illegal;
    if (tokens.refusal(reader.view, @intCast(models))) |why| return why;
    for (0..use.targets.len) |index| {
        const circle = namedSpot(use, index, radius) orelse return .target_illegal;
        const model: tokens.Anchor = .{ .model = .{ .unit = unit, .model = @intCast(index) } };
        const rule: tokens.Rule = .{
            .anchors = &.{model},
            .proximity = .{ .within = bile_range },
        };
        if (tokens.placeable(reader, circle, rule)) |why| return why;
    }
    return null;
}

fn corrosiveBileResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    for (0..use.targets.len) |index| {
        var token = tokenAt(use, index, .corrosive_bile);
        token.survives_destruction = true;
        try setToken(ctx, token);
    }
}

fn corrosiveBileDue(_: *const Reader, occasion: abilities.Occasion) bool {
    return occasion.token != null and occasion.trigger.phase_ending.phase == .assault;
}

/// HITS for each of this Unit's tokens each Unit is within reach of, friend or foe; then the
/// tokens go.
fn corrosiveBileBursts(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const from = occasion.owner.unit;
    const maker = ctx.reader.unit(from);
    const bloated = std.mem.findScalar(data.UpgradeId, maker.upgrades, .bloated_bile_ducts);
    const potent = std.mem.findScalar(data.UpgradeId, maker.upgrades, .potent_bile) != null;
    const area: i32 = if (bloated != null) bile_area_bloated else bile_area;
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.reader.view.tokens) |token| {
        if (token.kind != .corrosive_bile or token.from_unit != from) continue;
        for (ctx.reader.view.units) |unit| {
            if (!ctx.reader.tokenWithin(unit.id, token.id, area)) continue;
            const debuffed = potent and unit.owner != occasion.player;
            try ctx.hits(.{
                .unit = unit.id,
                .count = bile_hits,
                .damage = bile_hit_damage,
                .armour_debuff = if (debuffed) potent_bile_armour_debuff else 0,
            });
        }
        try ctx.removeToken(token.id);
    }
}

fn deepTunnelCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return oneTokenRefusal(reader, use, .ravager_burrow, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .wholly_within = deep_tunnel_range },
    });
}

fn deepTunnelResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    var token = tokenAt(use, 0, .ravager_burrow);
    token.displacement = true;
    try setToken(ctx, token);
}

fn burrowOf(reader: *const Reader, unit: ids.UnitId) ?u16 {
    return tokens.madeBy(reader.view, .ravager_burrow, unit);
}

fn deepTunnelDue(reader: *const Reader, occasion: abilities.Occasion) bool {
    const unit = occasion.owner.unitOrNull() orelse return false;
    return burrowOf(reader, unit) != null;
}

fn deepTunnelAsk(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    try ctx.askInput(.{ .player = occasion.player, .kind = .generic }, deepTunnelEmerge);
}

fn deepTunnelEmerge(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Ctx.Error!void {
    // Nothing reads targets, or a path beside declining.
    if (answer.targets.len != 0) return ctx.refuse(.target_illegal);
    if (answer.decline) {
        if (answer.path != null) return ctx.refuse(.end_illegal);
        // The token lasts only until the End of the Round of use (R-145).
        // ponytail: each removal replaces the view slice, so look again for the next.
        while (burrowOf(&ctx.reader, waiting.owner.unit)) |id| try ctx.removeToken(id);
        return;
    }
    const unit = waiting.owner.unit;
    const token = burrowOf(&ctx.reader, unit) orelse return;
    // R-145.
    try ctx.setNearToken(unit, token, answer.path);
}
