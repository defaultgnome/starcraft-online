//! Abilities the Firebat Unit prints, upgrades included: add one here.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const ids = @import("../../ids.zig");
const zerg_shared = @import("../zerg/shared.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Rejection = @import("../../rejection.zig").Rejection;
const Reader = @import("../reader.zig").Reader;
const Token = @import("../../token.zig").Token;
const Trigger = @import("../../trigger.zig").Trigger;
const isOwnEffect = @import("shared.zig").isOwnEffect;
const leave = @import("../self_effects.zig").leave;

/// NON-LETHAL DAMAGE (X), BUFF Speed (X) and PRECISION (X) of Stimpack.
const stimpack_damage = 2;
const stimpack_speed = 3;
const stimpack_precision = 3;

/// In 1/100 inch.
const fire_wall_range = 400;
const fire_wall_reach = 100;

pub const fire_it_up: Ability = .{ .kind = .passive, .answer = fireItUpAnswer };
pub const firebat_stimpack: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = stimpackResolve,
    .answer = stimpackAnswer,
};
pub const incinerator_gauntlets_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = fireWallCheck,
    .target_kind = .point,
    .resolve = fireWallResolve,
    // The token is what listens, as for Corrosive Bile.
    .triggers = &.{ .move_ended, .place_resolved, .entered_battlefield },
    .listens_from_token = true,
    .eligible = fireWallHears,
    .on = fireWallBurns,
};
pub const incinerator_gauntlets =
    Ability.sizedBy(&.{.fire_wall}, incinerator_gauntlets_written);
pub const need_a_light: Ability = .{ .kind = .passive, .answer = needALightAnswer };

fn stimpackResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.nonLethalDamage(use.acting_unit.?, stimpack_damage);
    try leave(ctx, use, use.acting_unit.?);
}

/// The Perdition Flamethrower and every Close Combat Weapon gain PRECISION (3).
fn stimpackAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (!isOwnEffect(holder)) return;
    const carrier = holder.carrier() orelse return;
    switch (question.*) {
        .speed => |*tally| tally.addBuff(stimpack_speed),
        .weapon => |*asked| {
            if (asked.attacker != carrier) return;
            if (asked.id != .perdition_flamethrower and asked.phase != .combat) return;
            asked.addKeyword(.{ .precision = stimpack_precision });
        },
        else => {},
    }
}

/// 1 Model flames, or 2 while the Unit's Current Supply Value is 2 (Flamer Template, R-209).
fn fireItUpAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon) return;
    const asked = &question.weapon;
    if (asked.id != .perdition_flamethrower) return;
    if (asked.attacker != (holder.ownerUnit() orelse return)) return;
    const models: u8 = if (reader.currentSupply(asked.attacker) == 2) 2 else 1;
    asked.flamer_models = @max(asked.flamer_models, models);
}

fn needALightAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon) return;
    const asked = &question.weapon;
    if (asked.id != .flame_strike) return;
    if (asked.attacker != (holder.ownerUnit() orelse return)) return;
    asked.flamer_models = @max(asked.flamer_models, 1);
}

fn fireWallCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return zerg_shared.oneTokenRefusal(reader, use, .fire_wall, .{
        .unoccupied = true,
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = fire_wall_range },
    });
}

fn fireWallResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try zerg_shared.setToken(ctx, zerg_shared.tokenAt(use, 0, .fire_wall));
}

/// The end of a Move, Deploy, Run, Charge, Disengage or Close Ranks, or a Unit Set down (a
/// PLACE or an arrival). The token is what listens.
fn fireWallHears(_: *const Reader, occasion: abilities.Occasion) bool {
    if (occasion.token == null) return false;
    return switch (occasion.trigger) {
        .move_ended => |moved| switch (moved.action) {
            .move, .deploy, .run, .charge, .disengage, .close_ranks => true,
            else => false,
        },
        .place_resolved, .entered_battlefield => true,
        else => false,
    };
}

fn movedUnit(trigger: Trigger) ids.UnitId {
    return switch (trigger) {
        .move_ended => |moved| moved.unit,
        .place_resolved => |placed| placed.unit,
        .entered_battlefield => |entered| entered.unit,
        else => unreachable,
    };
}

/// Any Unit with a Model within 1" of one of this Firebat's tokens, friend or foe.
fn fireWallBurns(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const moved = movedUnit(occasion.trigger);
    const maker = occasion.owner.unitOrNull() orelse return;
    // Each removal replaces the view's slice; the one walked stays as it was.
    for (ctx.reader.view.tokens) |token| {
        if (token.kind != .fire_wall or token.from_unit != maker) continue;
        if (!ctx.reader.tokenWithin(moved, token.id, fire_wall_reach)) continue;
        try ctx.burnFireWall(moved, token);
    }
}
