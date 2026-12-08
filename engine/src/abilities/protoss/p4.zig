//! Protoss abilities, batch P4, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const std = @import("std");
const assert = std.debug.assert;
const abilities = @import("../../abilities.zig");
const command = @import("../../command.zig");
const activation = @import("../../flow/activation.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const reserves = @import("../reserves.zig");
const tokens = @import("../tokens.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = @import("../../rules/characteristics.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Token = @import("../../token.zig").Token;

// Distances in 1/100 inch, as the cards print them.
const blink_distance = 600;
const force_field_distance = 800;
const force_wall_distance = 800;
const guardian_shield_distance = 400;
const mass_recall_distance = 600;
const nerazim_farsight_distance = 600;
const phase_distance = 300;
const psionic_presence_distance = 400;
const psionic_transfer_distance = 1200;
const surveillance_distance = 600;
const telekinetic_push_distance = 600;
const void_prison_range = 800;
const void_prison_reach = 200;

/// Force Wall sets two tokens, and one Unit has it.
const force_walls_max = 2;

pub const blink: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .check = pathCheck,
    .resolve = blinkResolve,
};
pub const force_field_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = oneTokenGate,
    .check = forceFieldCheck,
    .resolve = forceFieldResolve,
};
pub const force_field = Ability.sizedBy(&.{.force_field}, force_field_written);
pub const force_wall_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = forceWallGate,
    .check = forceWallCheck,
    .resolve = forceWallResolve,
};
pub const force_wall = Ability.sizedBy(&.{.force_wall}, force_wall_written);
pub const guardian_shield: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = guardianShieldResolve,
    .aura = true,
    .answer = guardianShieldAnswer,
};
pub const mass_recall_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = oneTokenGate,
    .check = indicatorCheck,
    .resolve = massRecallResolve,
};
pub const mass_recall = Ability.sizedBy(&.{.faction_indicator}, mass_recall_written);
pub const nerazim_farsight: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = nerazimFarsightAnswer,
};
pub const phase: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .check = pathCheck,
    .resolve = phaseResolve,
};
// Blocked: no Template sizes in the data (D2).
pub const psionic_gale = Ability.todo(.active);
pub const psionic_presence: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = psionicPresenceAnswer,
};
// Blocked: no Template sizes in the data (D2).
pub const psionic_storm = Ability.todo(.active);
pub const psionic_transfer_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = oneTokenGate,
    .check = psionicTransferCheck,
    .resolve = psionicTransferResolve,
    .triggers = &.{.round_ending},
    .eligible = hasShade,
    .on = psionicTransferOn,
    .resume_input = psionicTransferInput,
};
pub const psionic_transfer = Ability.sizedBy(&.{.shade}, psionic_transfer_written);
pub const solid_field_projectors_written = force_field_written;
pub const solid_field_projectors = Ability.sizedBy(&.{.force_field}, force_field_written);
pub const strategic_recall: Ability = .{
    .kind = .active,
    .check = strategicRecallCheck,
    .resolve = strategicRecallResolve,
};
pub const surveillance_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = oneTokenGate,
    .check = indicatorCheck,
    .resolve = indicatorResolve,
    .aura = true,
    .answer = surveillanceAnswer,
};
pub const surveillance = Ability.sizedBy(&.{.faction_indicator}, surveillance_written);
pub const telekinetic_push_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = telekineticPushGate,
    .check = telekineticPushCheck,
    .resolve = telekineticPushResolve,
};
pub const telekinetic_push = Ability.sizedBy(&.{.force_wall}, telekinetic_push_written);
pub const void_blink: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .gate = unengagedGate,
    .check = voidBlinkCheck,
    .resolve = voidBlinkResolve,
};
pub const void_prison_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = oneTokenGate,
    .check = voidPrisonCheck,
    .resolve = indicatorResolve,
    .aura = true,
    .answer = voidPrisonAnswer,
};
pub const void_prison = Ability.sizedBy(&.{.faction_indicator}, void_prison_written);

fn noTargetCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

/// Where the Leading Model goes is judged by the PLACE itself.
fn pathCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (noTargetCheck(reader, use)) |why| return why;
    return if (use.path == null) .end_illegal else null;
}

fn unengagedGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    return if (reader.engaged(use.acting_unit.?)) .unit_engaged else null;
}

fn voidBlinkCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (unengagedGate(reader, use)) |why| return why;
    return pathCheck(reader, use);
}

fn oneTokenGate(reader: *const Reader, _: abilities.Use) ?Rejection {
    return tokens.refusal(reader.view, 1);
}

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

fn blinkResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const rule: Ctx.PlaceRule = .{ .keeps_out_of_engagement = true };
    // A refusal refuses the command (`Ctx.rejected`).
    _ = try ctx.place(use.acting_unit.?, use.path.?, blink_distance, rule);
}

fn phaseResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    _ = try ctx.place(use.acting_unit.?, use.path.?, phase_distance, .{});
}

fn voidBlinkResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    _ = try ctx.place(use.acting_unit.?, use.path.?, blink_distance, .{});
}

/// Why the use's `count` points cannot each take a token of `kind` as `rule` asks, none on
/// another.
fn spotsRefusal(
    reader: *const Reader,
    use: abilities.Use,
    kind: Token.Kind,
    count: u8,
    rule: tokens.Rule,
) ?Rejection {
    if (use.targets.len != count) return .target_illegal;
    for (use.targets) |target| {
        if (target != .point) return .target_illegal;
    }
    const size = tokens.radius(kind) orelse return .ability_not_implemented;
    if (tokens.refusal(reader.view, count)) |why| return why;
    for (use.targets, 0..) |target, index| {
        const circle: geometry.Circle = .{ .centre = target.point, .radius = size };
        if (tokens.placeable(reader, circle, rule)) |why| return why;
        for (use.targets[0..index]) |earlier| {
            const other: geometry.Circle = .{ .centre = earlier.point, .radius = size };
            if (geometry.circlesOverlap(circle, other)) return .end_illegal;
        }
    }
    return null;
}

/// Sets a token of `kind` on each point of the use.
fn setTokens(
    ctx: *Ctx,
    use: abilities.Use,
    kind: Token.Kind,
    from_unit: ?ids.UnitId,
) Exec.Error!void {
    const size = tokens.radius(kind).?;
    for (use.targets) |target| {
        try ctx.addToken(.{
            .id = tokens.nextId(ctx.exec.view()),
            .kind = kind,
            .owner = use.player,
            .from_unit = from_unit,
            .circle = .{ .centre = target.point, .radius = size },
            .displacement = kind == .shade,
        });
    }
}

fn forceFieldCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .force_field, 1, .{
        .unoccupied = true,
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = force_field_distance },
    });
}

fn forceFieldResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try setTokens(ctx, use, .force_field, use.acting_unit);
}

fn forceWallCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .force_wall, force_walls_max, .{
        .unoccupied = true,
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .wholly_within = force_wall_distance },
    });
}

fn forceWallResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try setTokens(ctx, use, .force_wall, use.acting_unit);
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
    if (walls.len == 0 or use.targets.len != walls.len) return .target_illegal;
    for (use.targets, walls, 0..) |target, wall, index| {
        if (target != .point) return .target_illegal;
        const circle: geometry.Circle = .{ .centre = target.point, .radius = wall.circle.radius };
        const rule: tokens.Rule = .{
            .unoccupied = true,
            .anchors = &.{.{ .token = wall.id }},
            .proximity = .{ .wholly_within = telekinetic_push_distance },
            .moving = wall.id,
        };
        if (tokens.placeable(reader, circle, rule)) |why| return why;
        for (use.targets[0..index], walls[0..index]) |earlier, other| {
            const there: geometry.Circle = .{
                .centre = earlier.point,
                .radius = other.circle.radius,
            };
            if (geometry.circlesOverlap(circle, there)) return .end_illegal;
        }
    }
    return null;
}

fn telekineticPushResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    var held: [force_walls_max]Token = undefined;
    const walls = wallsOf(&ctx.reader, use.player, &held);
    assert(walls.len == use.targets.len);
    for (use.targets, walls) |target, wall| {
        try ctx.moveToken(wall.id, .{ .centre = target.point, .radius = wall.circle.radius });
    }
}

fn guardianShieldResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .guardian_shield,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

fn guardianShieldAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .target_keywords) return;
    const asked = &question.target_keywords;
    if (asked.attack_kind != .ranged) return;
    const sentry = holder.effect.unit;
    if (reader.isEnemy(sentry, asked.defender)) return;
    if (!reader.unitWithin(sentry, asked.defender, guardian_shield_distance)) return;
    asked.addAttackDiceOnce(.guardian_shield, -1);
}

/// "Anywhere on the battlefield".
fn indicatorCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .faction_indicator, 1, .{});
}

/// A card's indicator belongs to no Unit.
fn indicatorResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const from_unit = switch (use.owner) {
        .unit => |id| id,
        .card => null,
    };
    try setTokens(ctx, use, .faction_indicator, from_unit);
}

fn surveillanceAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .token or question.* != .detection) return;
    const indicator = holder.token;
    const unit = question.detection.unit;
    if (reader.owner(unit) == indicator.owner) return;
    if (reader.tokenWithin(unit, indicator.id, surveillance_distance)) {
        question.detection.detected = true;
    }
}

fn voidPrisonCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .faction_indicator, 1, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = void_prison_range },
    });
}

fn voidPrisonAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .token or question.* != .token_speed) return;
    const indicator = holder.token;
    const asked = &question.token_speed;
    if (reader.owner(asked.unit) == indicator.owner) return;
    if (!reader.tokenWithin(asked.unit, indicator.id, void_prison_reach)) return;
    asked.tally.addDebuff(2);
}

/// R-124: a Unit with any Model within reach; its Activation Marker stays, and a Biological
/// Structure does too (`Ctx.returnToReserves`).
fn massRecallResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try setTokens(ctx, use, .faction_indicator, null);
    const indicator = ctx.exec.view().tokens[ctx.exec.view().tokens.len - 1];
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.exec.view().units) |unit| {
        if (unit.owner != use.player or !unit.onBattlefield()) continue;
        if (ctx.reader.profile(unit.id).faction != .protoss) continue;
        if (!ctx.reader.tokenWithin(unit.id, indicator.id, mass_recall_distance)) continue;
        try ctx.returnToReserves(unit.id);
    }
}

fn strategicRecallCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (noTargetCheck(reader, use)) |why| return why;
    const unit = use.acting_unit.?;
    if (!reader.hasTag(unit, .ground)) return .target_illegal;
    // R-111: returning it is the ability's only effect.
    if (reserves.isBiologicalStructure(reader, unit)) return .target_illegal;
    if (reader.engaged(unit)) return .unit_engaged;
    return if (activation.actionTaken(reader.view, unit)) .not_eligible_now else null;
}

fn strategicRecallResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.consumeAction();
    try ctx.returnToReserves(use.acting_unit.?);
}

/// The Shade need not be in an unoccupied space: it has DISPLACEMENT.
fn psionicTransferCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .shade, 1, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .wholly_within = psionic_transfer_distance },
    });
}

fn psionicTransferResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try setTokens(ctx, use, .shade, use.acting_unit);
}

fn shadeOf(reader: *const Reader, unit: ids.UnitId) ?u16 {
    for (reader.view.tokens) |token| {
        if (token.kind == .shade and token.from_unit == unit) return token.id;
    }
    return null;
}

fn hasShade(reader: *const Reader, occasion: abilities.Occasion) bool {
    return switch (occasion.owner) {
        .unit => |unit| shadeOf(reader, unit) != null,
        .card => false,
    };
}

/// "May": the answer takes the Transfer or declines it.
fn psionicTransferOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    if (!hasShade(&ctx.reader, occasion)) return;
    try ctx.askInput(.{ .player = occasion.player, .kind = .generic });
}

fn psionicTransferInput(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Exec.Error!void {
    // Nothing reads targets, or a path beside declining.
    if (answer.targets.len != 0) {
        ctx.rejected = .target_illegal;
        return;
    }
    if (answer.decline) {
        if (answer.path != null) ctx.rejected = .end_illegal;
        return;
    }
    const unit = waiting.owner.unit;
    const shade = shadeOf(&ctx.reader, unit) orelse return;
    // A refusal refuses the answer, and the player may still decline.
    _ = try ctx.setAtTokenAs(unit, shade, answer.path);
}

/// Whether `holder` is a Unit's passive, and that Unit's Shade is within `distance` of `unit`.
fn nearOwnShade(
    reader: *const Reader,
    holder: abilities.Holder,
    unit: ids.UnitId,
    distance: i32,
) bool {
    if (holder != .owner or holder.owner.owner != .unit) return false;
    if (reader.owner(unit) == holder.owner.player) return false;
    const shade = shadeOf(reader, holder.owner.owner.unit) orelse return false;
    return reader.tokenWithin(unit, shade, distance);
}

fn psionicPresenceAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or question.* != .weapon) return;
    const asked = &question.weapon;
    const target = asked.target orelse return;
    // "Weapons of Friendly Units".
    if (reader.owner(asked.attacker) != holder.owner.player) return;
    if (!nearOwnShade(reader, holder, target, psionic_presence_distance)) return;
    asked.addKeyword(.{ .precision = 1 });
}

fn nerazimFarsightAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (question.* != .detection) return;
    const unit = question.detection.unit;
    if (!nearOwnShade(reader, holder, unit, nerazim_farsight_distance)) return;
    question.detection.detected = true;
}
