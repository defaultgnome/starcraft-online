//! Terran abilities, batch T2B, one declaration per `AbilityId`.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const std = @import("std");
const data = @import("data");
const abilities = @import("../../abilities.zig");
const characteristics = @import("../../rules/characteristics.zig");
const questions = @import("../../rules/question.zig");
const effect = @import("../../effect.zig");
const first_weapon = @import("../../attack/first_weapon.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = questions.Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

/// NON-LETHAL DAMAGE (X) of Stimpack.
const stimpack_damage = 2;
/// BUFF Speed (X) of both Stimpacks.
const stimpack_speed = 3;
/// How near a Grenades - Frag target must be, in 1/100 inch.
const frag_distance = 800;
/// How near the enemy selected by Optical Flare and Target Lock must be, in 1/100 inch.
const selection_distance = 1200;
/// Optical Flare's with the A-13 Flash Grenade Launcher, in 1/100 inch.
const a_13_distance = 1600;
/// DEBUFF Range (X) of Optical Flare, in inches.
const optical_flare_range = 4;
/// PIERCE Armoured (X) of Magrail Munitions.
const magrail_damage = 3;

pub const aftershock_rounds: Ability = .{ .kind = .passive, .answer = aftershockAnswer };
pub const commando_stimpack: Ability = .{
    .kind = .active,
    .check = untargeted,
    .resolve = remember,
    .answer = stimpackAnswer,
};
pub const grenades_frag: Ability = .{ .kind = .passive, .answer = fragAnswer };
pub const infantry_weapons: Ability = .{
    .kind = .active,
    .check = biological,
    .resolve = infantryWeaponsResolve,
};
pub const lets_have_a_blast: Ability = .{
    .kind = .active,
    .check = biological,
    .resolve = blastResolve,
};
pub const magrail_munitions: Ability = .{ .kind = .passive, .answer = magrailAnswer };
pub const mark_for_death: Ability = .{
    .kind = .active,
    .check = markCheck,
    .resolve = markResolve,
    .answer = markAnswer,
};
pub const optical_flare: Ability = .{
    .kind = .active,
    .check = opticalFlareCheck,
    .resolve = opticalFlareResolve,
    .answer = opticalFlareAnswer,
};
pub const point_blank: Ability = .{ .kind = .passive, .answer = pointBlankAnswer };
pub const pound_em_flat: Ability = .{
    .kind = .active,
    .check = stationaryMechanical,
    .resolve = poundResolve,
};
pub const stimpack: Ability = .{
    .kind = .active,
    .check = untargeted,
    .resolve = stimpackResolve,
    .answer = stimpackAnswer,
};
pub const target_lock: Ability = .{
    .kind = .active,
    .check = selectionCheck,
    .resolve = targetLockResolve,
    .answer = targetLockAnswer,
};
pub const vehicle_weapons: Ability = .{
    .kind = .active,
    .check = mechanical,
    .resolve = vehicleWeaponsResolve,
};

fn untargeted(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

fn biological(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (!reader.hasTag(use.acting_unit.?, .biological)) return .target_illegal;
    return untargeted(reader, use);
}

fn mechanical(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (!reader.hasTag(use.acting_unit.?, .mechanical)) return .target_illegal;
    return untargeted(reader, use);
}

fn stationaryMechanical(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (mechanical(reader, use)) |why| return why;
    return if (reader.hasStatus(use.acting_unit.?, .stationary)) null else .not_eligible_now;
}

/// One Enemy Unit Within 12".
fn selectionCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return enemyWithin(reader, use, selection_distance);
}

fn opticalFlareCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const upgrades = reader.unit(use.acting_unit.?).upgrades;
    const launcher = std.mem.findScalar(data.UpgradeId, upgrades, .a_13_flash_grenade_launcher);
    return enemyWithin(reader, use, if (launcher == null) selection_distance else a_13_distance);
}

fn enemyWithin(reader: *const Reader, use: abilities.Use, distance: i32) ?Rejection {
    if (enemyNamed(reader, use)) |why| return why;
    return reader.targetRefusal(use.owner, use.targets[0].unit, distance, .{});
}

fn markCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (enemyNamed(reader, use)) |why| return why;
    return reader.targetRefusal(use.owner, use.targets[0].unit, null, .{});
}

fn enemyNamed(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    return if (reader.owner(use.targets[0].unit) == use.player) .target_illegal else null;
}

/// Leaves an Effect on the acting Unit whose meaning is the ability's `answer`.
fn remember(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try leave(ctx, use, use.acting_unit.?);
}

fn leave(ctx: *Ctx, use: abilities.Use, carrier: ids.UnitId) Exec.Error!void {
    try ctx.addEffect(carrier, .{
        .source = use.ability,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// Whether the Effect is the one this batch leaves, and not another of the same source.
fn isOwnEffect(holder: abilities.Holder) bool {
    return holder.effect.effect.kind == .ability_defined;
}

fn stimpackResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.nonLethalDamage(use.acting_unit.?, stimpack_damage);
    try remember(ctx, use);
}

const Stimmed = struct { weapon: []const u8, precision: u8 };

/// The Ranged Weapon and PRECISION (X) each card with a Stimpack prints.
fn stimmed(profile: data.UnitProfileId) Stimmed {
    return switch (profile) {
        .marine, .raynors_raider => .{ .weapon = "C-14 Rifle", .precision = 3 },
        .marauder, .spec_ops_marauder => .{ .weapon = "Quad K12", .precision = 2 },
        // No other card prints one.
        else => unreachable,
    };
}

fn stimpackAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (!isOwnEffect(holder)) return;
    const carrier = holder.effect.unit;
    switch (question.*) {
        .speed => |*tally| tally.addBuff(stimpack_speed),
        .weapon => |*asked| {
            if (asked.attacker != carrier) return;
            const gained = stimmed(reader.unit(carrier).profile);
            const named = std.mem.eql(u8, asked.name, gained.weapon);
            if (!named and asked.phase != .combat) return;
            asked.addKeyword(.{ .precision = gained.precision });
        },
        else => {},
    }
}

fn aftershockAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon) return;
    const asked = &question.weapon;
    if (asked.attacker != holder.owner.owner.unit) return;
    if (!reader.hasStatus(asked.attacker, .siege_mode)) return;
    const target = asked.target orelse return;
    asked.damage_fixed = @max(1, characteristics.size(reader, target));
}

fn fragAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon) return;
    const asked = &question.weapon;
    if (asked.attacker != holder.owner.owner.unit) return;
    if (asked.phase != .assault or !std.mem.eql(u8, asked.name, "C-14 Rifle")) return;
    const target = asked.target orelse return;
    if (reader.unitWithin(asked.attacker, target, frag_distance)) asked.surge_dice = .d6;
}

/// The attacker's `end_of_game` Effect says the first Attack has been made.
fn magrailAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const bearer = switch (holder) {
        .owner => |held| held.owner.unit,
        .effect, .token => return,
    };
    if (question.* != .weapon or question.weapon.attacker != bearer) return;
    if (!std.mem.eql(u8, question.weapon.name, "Quad K12")) return;
    if (reader.findEffect(bearer, .magrail_munitions) != null) return;
    question.weapon.addKeywordOnce(
        .{ .pierce = .{ .tag = .armoured, .damage = magrail_damage } },
        .{ .source = .magrail_munitions, .lasts = .end_of_game },
    );
}

/// "Cannot target": asked of attacker and target alike.
fn pointBlankAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .may_target) return;
    const rule = &question.may_target;
    if (rule.attacker != holder.owner.owner.unit) return;
    if (!reader.hasStatus(rule.attacker, .siege_mode)) return;
    const board = reader.loadBoard();
    if (geometry.engagement.unitsEngaged(board, rule.attacker, rule.target)) {
        rule.forbidden = true;
    }
}

fn opticalFlareResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = use.ability,
        .from_unit = use.acting_unit,
        .kind = .{ .weapon_debuff = .{
            .weapon = null,
            .phase = .assault,
            .change = .{ .characteristic = .range, .amount = optical_flare_range },
        } },
    });
}

/// The DEBUFF is the Effect itself; this is the rest of the card, which stays when Restoration
/// takes the DEBUFF.
fn opticalFlareAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon or holder != .effect) return;
    if (question.weapon.attacker == holder.effect.unit) question.weapon.long_range_denied = true;
}

fn targetLockResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try leave(ctx, use, use.targets[0].unit);
}

/// The Effect sits on the selected enemy.
fn targetLockAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon or !isOwnEffect(holder)) return;
    const asked = &question.weapon;
    if (asked.target != holder.effect.unit) return;
    const selector = holder.effect.effect.from_unit.?;
    if (reader.isEnemy(selector, asked.attacker)) return;
    if (reader.unit(asked.attacker).profile != .goliath) return;
    if (!std.mem.eql(u8, asked.name, "Autocannon")) return;
    asked.surge_tags_added.insert(.light);
    asked.surge_tags_added.insert(.armoured);
    asked.surge_dice = .d3_plus_1;
}

fn markResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try leave(ctx, use, use.targets[0].unit);
}

/// R-099. A Mark names who made it (`from_unit`); an attacker's record of its spent first
/// weapon may be a bare Effect or share a Mark (`first_weapon.isSpent`).
fn markAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon or holder.effect.effect.from_unit == null) return;
    const asked = &question.weapon;
    if (asked.target != holder.effect.unit or asked.attacker == holder.effect.unit) return;
    if (reader.findEffect(asked.attacker, .mark_for_death)) |held| {
        if (first_weapon.isSpent(held)) return;
    }
    const spent: questions.Spend = .{
        .source = .mark_for_death,
        .lasts = .end_of_activation,
    };
    asked.addKeywordOnce(.{ .critical_hit = 1 }, spent);
    asked.addKeywordOnce(.{ .precision = 1 }, spent);
}

/// "The first Ranged Weapon used gains" (R-099).
fn grantFirstRanged(
    ctx: *Ctx,
    use: abilities.Use,
    keyword: effect.WeaponKeyword,
) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = use.ability,
        .kind = .{ .weapon_keyword = .{
            .weapon = null,
            .phase = .assault,
            .keyword = keyword,
            .first_only = true,
        } },
    });
}

fn infantryWeaponsResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grantFirstRanged(ctx, use, .{ .critical_hit = 1 });
}

fn vehicleWeaponsResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grantFirstRanged(ctx, use, .{ .critical_hit = 1 });
}

fn blastResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grantFirstRanged(ctx, use, .{ .anti_evade = 1 });
}

fn poundResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grantFirstRanged(ctx, use, .{ .precision = 2 });
}
