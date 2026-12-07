//! Protoss abilities, batch P1, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const std = @import("std");
const activation = @import("../../flow/activation.zig");
const abilities = @import("../../abilities.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const loadout = @import("../../rules/loadout.zig");
const reader_file = @import("../reader.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = @import("../../rules/characteristics.zig").Question;
const Reader = reader_file.Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;
const WeaponPhase = @import("../../effect.zig").WeaponPhase;

// Distances in 1/100 inch, as the cards print them.
const farsight_distance = 1200;
const for_the_ancients_distance = 800;
const fury_unyielding_distance = 300;
const leg_enhancements_distance = 200;

pub const daeuhl: Ability = .{
    .kind = .reaction,
    .triggers = &.{.damage_total},
    .eligible = daeuhlEligible,
    .for_unit = damaged,
    .resolve = daeuhlResolve,
};
pub const farsight: Ability = .{
    .kind = .active,
    .check = farsightCheck,
    .resolve = farsightResolve,
    .answer = farsightAnswer,
};
pub const for_the_ancients: Ability = .{ .kind = .passive, .answer = forTheAncientsAnswer };
pub const fury_of_the_nerazim: Ability = .{ .kind = .passive, .answer = furyOfTheNerazimAnswer };
pub const fury_unyielding: Ability = .{ .kind = .passive, .answer = furyUnyieldingAnswer };
pub const leg_enhancements: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .check = legEnhancementsCheck,
    .resolve = legEnhancementsResolve,
};
pub const precognition: Ability = .{ .kind = .passive, .answer = precognitionAnswer };
pub const sentenced_to_death: Ability = .{
    .kind = .active,
    .check = sentencedToDeathCheck,
    .resolve = sentencedToDeathResolve,
    .answer = sentencedToDeathAnswer,
};
pub const shadow_strike: Ability = .{
    .kind = .active,
    .check = shadowStrikeCheck,
    .resolve = shadowStrikeResolve,
};
pub const we_stand_as_one: Ability = .{ .kind = .passive, .answer = weStandAsOneAnswer };
pub const zealous_charge: Ability = .{
    .kind = .active,
    .check = zealousChargeCheck,
    .resolve = zealousChargeResolve,
};
pub const zealous_round: Ability = .{
    .kind = .reaction,
    .triggers = &.{.damage_total},
    .eligible = zealousRoundEligible,
    .resolve = zealousRoundResolve,
};

/// A friendly Unit whose Total Damage can still come down.
fn daeuhlEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const damage = occasion.trigger.damage_total;
    if (reader.owner(damage.unit) != occasion.player) return false;
    return reader.unit(damage.unit).damage +| damage.amount > 1;
}

fn damaged(trigger: Trigger) ids.UnitId {
    return trigger.damage_total.unit;
}

/// The Total Damage includes what the Unit already has (FAQ), and stays at least 1.
fn daeuhlResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const damage = use.trigger.?.damage_total;
    const total = ctx.reader.unit(damage.unit).damage +| damage.amount;
    try ctx.reducePendingDamage(@min(2, total - 1));
}

fn farsightCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const friend = use.targets[0].unit;
    if (reader.owner(friend) != use.player) return .target_illegal;
    return reader.targetRefusal(use.owner, friend, farsight_distance, .{});
}

fn farsightResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .farsight,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

fn farsightAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .evade_granted) return;
    if (question.evade_granted.defender != holder.effect.unit) return;
    question.evade_granted.granted = true;
}

/// The Move itself is judged as it is made: a refused one refuses the command.
fn legEnhancementsCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    return if (use.path == null) .end_illegal else null;
}

fn legEnhancementsResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try activation.extraMove(ctx, use.acting_unit.?, use.path.?, leg_enhancements_distance);
}

fn precognitionAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const guard = unitOf(holder) orelse return;
    if (question.* != .evade_granted or question.evade_granted.defender != guard) return;
    question.evade_granted.granted = true;
}

fn furyOfTheNerazimAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    const attack = attackOf(holder, question) orelse return;
    if (!std.mem.eql(u8, attack.weapon.name, "Particle Disruptors")) return;
    if (!reader.isEnemy(attack.weapon.attacker, attack.target)) return;
    if (!reader.activatedThisPhase(attack.target)) return;
    attack.weapon.addKeyword(.instant);
}

fn forTheAncientsAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const attack = attackOf(holder, question) orelse return;
    const attacker = attack.weapon.attacker;
    if (!hasWeapon(reader, attacker, attack.weapon.name, .assault)) return;
    if (reader.unitWithin(attacker, attack.target, for_the_ancients_distance)) return;
    attack.weapon.addKeyword(.{ .precision = 1 });
}

fn furyUnyieldingAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const attack = attackOf(holder, question) orelse return;
    const attacker = attack.weapon.attacker;
    if (!hasWeapon(reader, attacker, attack.weapon.name, .assault)) return;
    if (!reader.isEnemy(attacker, attack.target)) return;
    for (reader.view.markers) |marker| {
        if (!marker.on_battlefield) continue;
        if (!nearPoint(reader, attacker, marker.position)) continue;
        if (!nearPoint(reader, attack.target, marker.position)) continue;
        attack.weapon.addKeyword(.{ .critical_hit = 1 });
        return;
    }
}

fn weStandAsOneAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const attack = attackOf(holder, question) orelse return;
    const attacker = attack.weapon.attacker;
    if (!hasWeapon(reader, attacker, attack.weapon.name, .combat)) return;
    const board = reader.loadBoard();
    for (reader.view.units) |friend| {
        if (friend.id == attacker or friend.owner != reader.owner(attacker)) continue;
        if (!geometry.engagement.unitsEngaged(board, friend.id, attack.target)) continue;
        attack.weapon.addKeyword(.{ .precision = 2 });
        return;
    }
}

/// The text names no range; rules 10.1 still ask for Line of Sight.
fn sentencedToDeathCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const enemy = use.targets[0].unit;
    if (reader.owner(enemy) == use.player) return .target_illegal;
    return reader.targetRefusal(use.owner, enemy, null, .{});
}

/// Carried by Zeratul, since a weapon asks only its attacker's Effects.
fn sentencedToDeathResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .sentenced_to_death,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ use.targets[0].unit, 0 } },
    });
}

fn sentencedToDeathAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner, .token => return,
    };
    if (question.* != .weapon) return;
    const weapon = &question.weapon;
    if (weapon.attacker != held.unit) return;
    const target = weapon.target orelse return;
    if (target != held.effect.kind.ability_defined[0]) return;
    if (!hasWeapon(reader, held.unit, weapon.name, .combat)) return;
    weapon.addKeyword(.{ .critical_hit = 2 });
}

fn shadowStrikeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    if (!reader.engaged(use.acting_unit.?)) return .target_illegal;
    return null;
}

fn shadowStrikeResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const board = ctx.reader.loadBoard();
    for (ctx.exec.view().units) |other| {
        if (other.owner == use.player) continue;
        if (!geometry.engagement.unitsEngaged(board, use.acting_unit.?, other.id)) continue;
        try ctx.hits(.{ .unit = other.id, .count = 4, .damage = 1 });
    }
}

fn zealousChargeCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

fn zealousChargeResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .zealous_charge,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = 2 } },
    });
}

fn zealousRoundEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const zealots = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    if (occasion.trigger.damage_total.unit != zealots) return false;
    return !reader.activatedThisPhase(zealots);
}

fn zealousRoundResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.markActivated(use.owner.unit);
    try ctx.reducePendingDamage(2);
}

/// The Unit whose own passive is being asked.
fn unitOf(holder: abilities.Holder) ?ids.UnitId {
    const held = switch (holder) {
        .owner => |held| held,
        .effect, .token => return null,
    };
    return switch (held.owner) {
        .unit => |id| id,
        .card => null,
    };
}

const Attack = struct {
    weapon: *@FieldType(Question, "weapon"),
    target: ids.UnitId,
};

/// A question about the holder's own weapon aimed at a Unit.
fn attackOf(holder: abilities.Holder, question: *Question) ?Attack {
    const unit = unitOf(holder) orelse return null;
    if (question.* != .weapon or question.weapon.attacker != unit) return null;
    const target = question.weapon.target orelse return null;
    return .{ .weapon = &question.weapon, .target = target };
}

fn hasWeapon(reader: *const Reader, id: ids.UnitId, name: []const u8, phase: WeaponPhase) bool {
    const unit = reader.unit(id);
    const model_count: u8 = @intCast(unit.models.len);
    const carried = loadout.loadout(reader.profile(id), unit.upgrades, model_count);
    for (carried.slots()) |slot| {
        if (slot.weapon.phase == phase and std.mem.eql(u8, slot.weapon.name, name)) return true;
    }
    return false;
}

/// Any Model within Fury Unyielding's distance of the Mission Marker at `position`.
fn nearPoint(reader: *const Reader, id: ids.UnitId, position: geometry.Point) bool {
    const marker: geometry.Circle = .{
        .centre = position,
        .radius = geometry.limits.marker_radius,
    };
    for (reader.unit(id).models) |model| {
        const circle = reader_file.circleOf(model);
        if (geometry.circlesWithin(circle, marker, fury_unyielding_distance)) return true;
    }
    return false;
}
