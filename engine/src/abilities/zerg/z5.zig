//! Zerg abilities, batch Z5, one declaration per `AbilityId`.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const characteristics = @import("../../rules/characteristics.zig");
const questions = @import("../../rules/question.zig");
const ids = @import("../../ids.zig");
const impact = @import("../impact.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Exec = @import("../../exec.zig").Exec;
const Question = questions.Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;

const leap_bonus_inches = 2;
const metabolic_boost_dice = 2;
const raptor_strain_size_max = 4;

// Broodmother's options, in the order its card lists them.
const brood_impact = 0;
const brood_critical = 1;
const brood_tough = 2;
// Broodmother's `ability_defined`: the option chosen and the Round it was chosen in.
const chosen_option = 0;
const chosen_round = 1;

pub const adrenal_overload: Ability = .{
    .kind = .active,
    .check = impactCheck,
    .resolve = markResolve,
    .answer = impactModifierAnswer,
};
pub const biological_structure: Ability = .{ .kind = .passive, .answer = structureAnswer };
pub const broodmother: Ability = .{
    .kind = .active,
    .option_count = 3,
    .check = broodmotherCheck,
    .resolve = broodmotherResolve,
    .answer = broodmotherAnswer,
};
pub const extended_claws: Ability = .{
    .kind = .active,
    .check = impactCheck,
    .resolve = markResolve,
    .answer = impactModifierAnswer,
};
pub const leap: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = markResolve,
    .answer = leapAnswer,
};
pub const malevolent_matriarch: Ability = .{
    .kind = .passive,
    .triggers = &.{.charge_declared},
    .eligible = matriarchEligible,
    .on = matriarchOn,
    .answer = impactModifierAnswer,
};
pub const metabolic_boost: Ability = .{
    .kind = .active,
    .check = noTargetCheck,
    .resolve = markResolve,
    .answer = metabolicBoostAnswer,
};
pub const pneumatized_carapace: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_rolled},
    .eligible = pneumatizedEligible,
    .for_unit = charger,
    .resolve = pneumatizedResolve,
};
pub const raptor_strain: Ability = .{ .kind = .passive, .answer = raptorStrainAnswer };
pub const tunneling_claws: Ability = .{ .kind = .passive, .answer = tunnelingClawsAnswer };

fn noTargetCheck(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

/// Only a Unit with IMPACT has Hit Rolls for the modifier to change.
fn impactCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    if (impact.printed(reader.profile(use.acting_unit.?)) == null) return .target_illegal;
    return null;
}

/// An Effect on the active Unit that the ability's `answer` reads.
fn markResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = use.ability,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// The Unit carrying the Effect asked, or null where a card or Unit printing it is.
fn carrierOf(holder: abilities.Holder) ?ids.UnitId {
    return switch (holder) {
        .effect => |held| held.unit,
        .owner, .token => null,
    };
}

/// FAQ: each named source is its own modifier, so they stack.
fn impactModifierAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const carrier = carrierOf(holder) orelse return;
    if (question.* != .impact or question.impact.attacker != carrier) return;
    question.impact.hit.addModifier(1);
}

fn leapAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (carrierOf(holder) == null or question.* != .charge_roll) return;
    question.charge_roll.bonus +|= leap_bonus_inches;
}

fn metabolicBoostAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (carrierOf(holder) == null or question.* != .charge_roll) return;
    question.charge_roll.dice = @max(question.charge_roll.dice, metabolic_boost_dice);
}

fn structureAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const own = switch (holder) {
        .owner => |owner| owner.owner.unit,
        .effect, .token => return,
    };
    if (question.* != .impact or question.impact.target != own) return;
    question.impact.immune = true;
}

fn raptorStrainAnswer(_: *const Reader, _: abilities.Holder, question: *Question) void {
    if (question.* != .movement_rules) return;
    question.movement_rules.passes_size_max = raptor_strain_size_max;
    question.movement_rules.ignores_access_points = true;
}

fn tunnelingClawsAnswer(reader: *const Reader, _: abilities.Holder, question: *Question) void {
    if (question.* != .movement_rules) return;
    if (!reader.hasStatus(question.movement_rules.unit, .burrowed)) return;
    question.movement_rules.keeps_burrowed = true;
    question.movement_rules.through_units = true;
}

/// "Declares a Charge while ON CREEP": read at the declaration, not where the Charge ends.
fn matriarchEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    // The Effect this leaves is its own ability's: only the card listens.
    if (occasion.effect != null) return false;
    const unit = occasion.trigger.charge_declared.unit;
    return reader.owner(unit) == occasion.player and reader.onCreep(unit);
}

fn matriarchOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try ctx.addEffect(occasion.trigger.charge_declared.unit, .{
        .source = .malevolent_matriarch,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_activation,
    });
}

fn pneumatizedEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    return reader.owner(occasion.trigger.charge_rolled.unit) == occasion.player;
}

fn charger(trigger: Trigger) ids.UnitId {
    return trigger.charge_rolled.unit;
}

fn pneumatizedResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    // A refusal is left in `ctx.rejected` for the command.
    _ = try ctx.addChargeDice(1);
}

/// R-121: not the effect this Zagara chose in the previous Round.
fn broodmotherCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    const held = reader.findEffect(use.acting_unit.?, .broodmother) orelse return null;
    const chosen = held.kind.ability_defined;
    if (chosen[chosen_round] + 1 != reader.view.round) return null;
    return if (chosen[chosen_option] == use.option) .target_illegal else null;
}

/// R-136: to every friendly Unit on the battlefield now. Zagara's own Effect lasts the game, as
/// what R-121 remembers.
fn broodmotherResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    const zagara = use.acting_unit.?;
    const chosen: [2]u32 = .{ use.option, ctx.reader.view.round };
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.reader.view.units) |unit| {
        if (unit.owner != use.player or !unit.onBattlefield()) continue;
        try ctx.addEffect(unit.id, .{
            .source = .broodmother,
            .from_unit = zagara,
            .kind = .{ .ability_defined = chosen },
            .expires = if (unit.id == zagara) .end_of_game else .end_of_round,
        });
    }
}

/// R-136: the Size is the Unit's at each roll.
fn broodmotherAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner, .token => return,
    };
    const chosen = held.effect.kind.ability_defined;
    if (chosen[chosen_round] != reader.view.round) return;
    const size = characteristics.size(reader, held.unit);
    switch (question.*) {
        .impact => |*asked| {
            if (chosen[chosen_option] != brood_impact or size != 1) return;
            if (asked.attacker == held.unit) asked.hit.addModifier(1);
        },
        .weapon => |*asked| {
            if (chosen[chosen_option] != brood_critical or size != 2) return;
            // A weapon asks its target's Effects too.
            if (asked.attacker == held.unit) asked.addKeyword(.{ .critical_hit = 1 });
        },
        .target_keywords => |*asked| {
            if (chosen[chosen_option] != brood_tough or size < 3) return;
            if (asked.defender == held.unit) asked.addTough(1);
        },
        else => {},
    }
}
