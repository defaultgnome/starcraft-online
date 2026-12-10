//! Abilities the Nova (both loadouts) Unit prints, upgrades included: add one here.
//! `todo` marks an ability not written yet.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const cards = @import("../cards.zig");
const command = @import("../../command.zig");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const CardIndex = @import("../../player.zig").CardIndex;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const ownAttack = shared.ownAttack;

// Distances in 1/100 inch, as the cards print them.
const ghost_visor_distance = 600;
const phase_reactor_distance = 600;

/// BUFF Speed (2) and PRECISION (2).
const super_stimpack_value = 2;

pub const battle_preparation: Ability = .{ .kind = .passive };
pub const ghost_visor: Ability = .{ .kind = .passive, .aura = true, .answer = ghostVisorAnswer };
pub const head_shot: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = headShotEligible,
    .resolve = headShotResolve,
};
pub const holo_decoy: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    // Judged only when used: SUMMON sets a new Unit.
    .path_rule = .morph,
    .check = decoyCheck,
    .resolve = decoyResolve,
};
pub const operational_efficiency: Ability = .{
    .kind = .passive,
    .triggers = &.{.attack_resolved},
    .on = efficiencyOn,
};
pub const phase_reactor_suit: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .place = .{ .distance = phase_reactor_distance } },
    .gate = aim.unengaged,
    .check = phaseReactorCheck,
    .resolve = phaseReactorResolve,
};
pub const super_stimpack: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = superStimpackResolve,
    .answer = superStimpackAnswer,
};
pub const tactical_stealth_suit: Ability = .{
    .kind = .passive,
    .triggers = &.{.action_resolved},
    .on = stealthOn,
};

fn ghostVisorAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .detection) return;
    const nova = holder.owner.owner.unit;
    const asked = &question.detection;
    if (!reader.isEnemy(nova, asked.unit)) return;
    if (reader.unitWithin(nova, asked.unit, ghost_visor_distance)) asked.detected = true;
}

fn efficiencyOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const nova = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    const attack = occasion.trigger.attack_resolved;
    if (attack.unit != nova) return;
    if (attack.weapon != .c_20a_canister_rifle) return;
    if (!attack.destroyed and attack.supply_reduced == 0) return;
    var count: u8 = 0;
    while (readiable(&ctx.reader, occasion.player, count) != null) count += 1;
    if (count == 0) return;
    // R-140: the "may" is always taken.
    if (count == 1) return readyNth(ctx, occasion.player, 0);
    // R-122
    const asked: Ctx.Choice = .{ .player = occasion.player, .option_count = count, .default = 0 };
    try ctx.choose(asked, efficiencyResume);
}

fn efficiencyResume(ctx: *Ctx, waiting: Ctx.Waiting, option: u8) Ctx.Error!void {
    try readyNth(ctx, waiting.player, option);
}

fn readyNth(ctx: *Ctx, player: ids.PlayerId, nth: u8) Ctx.Error!void {
    const card = readiable(&ctx.reader, player, nth).?;
    try ctx.readyCard(player, card, .non_unique);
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

fn decoyCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    return if (use.path == null) .target_illegal else null;
}

/// The Decoy is set beside Nova; the player is then asked for its optional Move.
fn decoyResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.summon(.holo_decoy, use.acting_unit.?, use.path.?);
    try ctx.askInput(.{ .player = use.player, .kind = .path }, decoyMove);
}

fn decoyMove(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Ctx.Error!void {
    if (answer.targets.len != 0) return ctx.refuse(.target_illegal);
    if (answer.decline) return;
    const path = answer.path orelse return ctx.refuse(.end_illegal);
    const decoy = newestSummoned(&ctx.reader, waiting.acting_unit.?) orelse return;
    const speed = ctx.reader.profile(decoy).speed_inches.?;
    try ctx.performMove(decoy, path, @as(i32, speed) * 100);
}

/// The Decoy Nova summoned last, if it is still on the battlefield.
fn newestSummoned(reader: *const Reader, parent: ids.UnitId) ?ids.UnitId {
    var found: ?ids.UnitId = null;
    for (reader.view.units) |unit| {
        if (unit.profile != .holo_decoy or unit.summoned_by != parent) continue;
        if (unit.onBattlefield()) found = unit.id;
    }
    return found;
}

fn phaseReactorCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (use.path == null) return .target_illegal;
    return aim.unengaged(reader, use);
}

fn phaseReactorResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    // A refusal is kept by `ctx` and refuses the command.
    try ctx.place(use.acting_unit.?, use.path.?, phase_reactor_distance, .{});
}

fn stealthOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const nova = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    if (occasion.trigger.action_resolved.unit != nova) return;
    try ctx.addStatus(nova, .hidden);
}

fn headShotEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const attack = ownAttack(occasion) orelse return false;
    if (attack.weapon != .c_20a_canister_rifle) return false;
    return reader.hasStatus(attack.unit, .stationary) and !reader.engaged(attack.unit);
}

fn headShotResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{
        .damage_fixed = 3,
        .keywords = &.{.{ .concentrated_fire = 1 }},
    });
}

/// One Effect for both halves: a second of the same source would replace the first (R-047).
fn superStimpackResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .super_stimpack,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

fn superStimpackAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect) return;
    switch (question.*) {
        .speed => |*tally| tally.addBuff(super_stimpack_value),
        .weapon => |*weapon| weapon.addKeyword(.{ .precision = super_stimpack_value }),
        else => {},
    }
}
