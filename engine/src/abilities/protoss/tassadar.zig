//! Abilities the Tassadar Unit prints, upgrades included: add one here.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const tokens = @import("../tokens.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const leave = @import("../self_effects.zig").leave;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Token = @import("../../token.zig").Token;
const assert = std.debug.assert;
const shared = @import("shared.zig");
const setTokens = shared.setTokens;
const spotsRefusal = shared.spotsRefusal;

// Distances in 1/100 inch, as the cards print them.
const force_wall_distance = 800;
const telekinetic_push_distance = 600;
const psi_lightning_distance = 200;
const khalas_gift_distance = 1200;

/// Force Wall sets two tokens, and one Unit has it.
const force_walls_max = 2;

pub const force_wall_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = forceWallGate,
    .check = forceWallCheck,
    .target_kind = .point,
    .resolve = forceWallResolve,
};
pub const force_wall = Ability.sizedBy(&.{.force_wall}, force_wall_written);
pub const khalas_gift: Ability = .{
    .kind = .active,
    .check = khalasGiftCheck,
    .target_kind = .unit,
    .resolve = khalasGiftResolve,
    .answer = khalasGiftAnswer,
};
pub const psi_lightning: Ability = .{
    .kind = .active,
    .check = psiLightningCheck,
    .resolve = psiLightningResolve,
};
pub const telekinetic_push_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = telekineticPushGate,
    .check = telekineticPushCheck,
    .target_kind = .point,
    .resolve = telekineticPushResolve,
};
pub const telekinetic_push = Ability.sizedBy(&.{.force_wall}, telekinetic_push_written);

/// One pair at a time: Cleanup removes a Round's walls before Force Wall can be used again.
fn forceWallGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    var held: [force_walls_max]Token = undefined;
    if (wallsOf(reader, use.player, &held).len != 0) return .not_eligible_now;
    return tokens.refusal(reader.view, force_walls_max);
}

/// With no Force Wall on the battlefield there is nothing to push.
fn telekineticPushGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    var held: [force_walls_max]Token = undefined;
    const walls = wallsOf(reader, use.player, &held);
    return if (walls.len == 0) .target_illegal else null;
}

fn forceWallCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .force_wall, force_walls_max, .{
        .unoccupied = true,
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .wholly_within = force_wall_distance },
    });
}

fn forceWallResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    _ = try setTokens(ctx, use, .force_wall, use.acting_unit);
}

/// The player's Force Walls by id, in `found`.
fn wallsOf(reader: *const Reader, player: ids.PlayerId, found: []Token) []const Token {
    var count: usize = 0;
    for (reader.view.tokens) |token| {
        if (token.kind != .force_wall or token.owner != player) continue;
        // `forceWallGate` refuses a second pair.
        assert(count < found.len);
        found[count] = token;
        count += 1;
    }
    return found[0..count];
}

/// One point for each Friendly Force Wall, by id. R-149: none is pushed onto a Model, another
/// token (a wall still to move included) or IMPASSABLE terrain.
fn telekineticPushCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    var held: [force_walls_max]Token = undefined;
    const walls = wallsOf(reader, use.player, &held);
    if (walls.len == 0 or use.countRefused(walls.len)) return .target_illegal;
    for (use.targets, walls[0..use.targets.len], 0..) |target, wall, index| {
        if (target != .point) return .target_illegal;
        const circle = pushed(use, index, target.point, wall);
        const rule: tokens.Rule = .{
            .unoccupied = true,
            .anchors = &.{.{ .token = wall.id }},
            .proximity = .{ .wholly_within = telekinetic_push_distance },
            .moving = wall.id,
        };
        if (tokens.placeable(reader, circle, rule)) |why| return why;
        for (use.targets[0..index], walls[0..index], 0..) |earlier, other, before| {
            const there = pushed(use, before, earlier.point, other);
            if (geometry.circlesOverlap(circle, there)) return .end_illegal;
        }
    }
    return null;
}

fn telekineticPushResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    var held: [force_walls_max]Token = undefined;
    const walls = wallsOf(&ctx.reader, use.player, &held);
    assert(walls.len == use.targets.len);
    for (use.targets, walls, 0..) |target, wall, index| {
        try ctx.moveToken(wall.id, pushed(use, index, target.point, wall));
    }
}

/// `wall` moved to `point`, turned as the use says, else as it faced (R-195).
fn pushed(use: abilities.Use, index: usize, point: geometry.Point, wall: Token) geometry.Circle {
    var circle = wall.circle;
    circle.centre = point;
    circle.facing = use.facingAt(index, wall.circle.facing);
    return circle;
}

fn psiLightningCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    for (reader.view.units) |unit| {
        if (nearForceWall(reader, use.player, unit.id)) return null;
    }
    return .target_illegal;
}

fn psiLightningResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    for (ctx.reader.view.units) |unit| {
        if (nearForceWall(&ctx.reader, use.player, unit.id)) try ctx.damage(unit.id, 1);
    }
}

fn nearForceWall(reader: *const Reader, player: ids.PlayerId, unit: ids.UnitId) bool {
    for (reader.view.tokens) |token| {
        if (token.kind != .force_wall or token.owner != player) continue;
        if (reader.tokenWithin(unit, token.id, psi_lightning_distance)) return true;
    }
    return false;
}

fn khalasGiftCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{
        .side = .other_friend,
        .tag = .biological,
        .range = khalas_gift_distance,
    });
}

fn khalasGiftResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try leave(ctx, use, use.targets[0].unit);
}

/// R-132: the carrier's first ability spends it.
fn khalasGiftAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .ability_cost) return;
    question.ability_cost.reduction += 1;
    question.ability_cost.spend(.{ .source = .khalas_gift, .lasts = null });
}
