//! Abilities of the Zerg Faction cards: add one here.
//! `todo` marks an ability not written yet.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;
const set_structure = @import("../set_structure.zig");
const shared = @import("shared.zig");
const burrowRefusal = shared.burrowRefusal;
const closeCombatCheck = aim.closeCombatCheck;
const grant = @import("../self_effects.zig").grant;

// Wild Mutation's `ability_defined`: whether its PRECISION is still to be spent. A Batch that
// spends it records 0 there (`attack/first_weapon.zig`).
const unspent_slot = 1;

const scourge_queen_precision = 4;

pub const brood_instinct: Ability = .{
    .kind = .reaction,
    .triggers = &.{.evade_roll},
    .eligible = broodEligible,
    .for_unit = evading,
    .resolve = broodResolve,
};
pub const instinctive_reaction: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = instinctiveEligible,
    .for_unit = attacked,
    .resolve = instinctiveResolve,
};
pub const omega_network: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .set_unit = .{ .profile = .omega_worm, .rule = set_structure.rule } },
    .futile = omegaStanding,
    .check = omegaCheck,
    .resolve = omegaResolve,
};
pub const rapid_burrowing: Ability = .{
    .kind = .active,
    .check = rapidBurrowingCheck,
    .target_kind = .unit,
    .resolve = rapidBurrowingResolve,
};
pub const scourge_queen: Ability = .{
    .kind = .active,
    .check = scourgeQueenCheck,
    .resolve = scourgeQueenResolve,
    .answer = scourgeQueenAnswer,
};
pub const wild_mutation: Ability = .{
    .kind = .active,
    .check = wildMutationCheck,
    .resolve = wildMutationResolve,
    .answer = wildMutationAnswer,
};
pub const zerg_creep: Ability = .{ .kind = .passive };

fn broodEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    return reader.owner(occasion.trigger.evade_roll.unit) == occasion.player;
}

fn evading(trigger: Trigger) ids.UnitId {
    return trigger.evade_roll.unit;
}

fn broodResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .evade_modifier = 1 } });
}

fn instinctiveEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (reader.view.phase != .combat) return false;
    return reader.owner(occasion.trigger.attack_declared.target) == occasion.player;
}

fn attacked(trigger: Trigger) ids.UnitId {
    return trigger.attack_declared.target;
}

fn instinctiveResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .evade_granted = true } });
}

/// More Models than all the Enemy Units Engaged with it have together.
fn scourgeQueenCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (closeCombatCheck(reader, use)) |refused| return refused;
    const unit = use.acting_unit.?;
    const board = reader.loadBoard();
    var enemy_models: usize = 0;
    for (reader.view.units) |other| {
        if (other.owner == use.player) continue;
        if (!geometry.engagement.unitsEngaged(board, unit, other.id)) continue;
        enemy_models += other.models.len;
    }
    return if (reader.unit(unit).models.len > enemy_models) null else .target_illegal;
}

/// One Effect for both keywords, since a second of the same source would replace it (R-047).
fn scourgeQueenResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .ability_defined = .{ 0, 0 } });
}

fn scourgeQueenAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner, .token => return,
    };
    if (question.* != .weapon or question.weapon.phase != .combat) return;
    // A weapon asks its target's Effects too.
    if (question.weapon.attacker != held.unit) return;
    question.weapon.addKeyword(.instant);
    question.weapon.addKeyword(.{ .precision = scourge_queen_precision });
}

fn wildMutationCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    return if (reader.onCreep(use.acting_unit.?)) null else .target_illegal;
}

/// One Effect for both, since a second of the same source would replace it (R-047).
fn wildMutationResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .wild_mutation,
        .kind = .{ .ability_defined = .{ 0, unspent_slot } },
    });
}

fn wildMutationAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or holder.effect.effect.kind != .ability_defined) return;
    const held = holder.effect;
    switch (question.*) {
        .speed => |*tally| if (tally.unit == held.unit) tally.addBuff(1),
        .weapon => |*weapon| {
            // A weapon asks its target's Effects too.
            if (weapon.attacker != held.unit) return;
            if (held.effect.kind.ability_defined[unspent_slot] == 0) return;
            weapon.addKeywordOnce(.{ .precision = 1 }, .{
                .source = .wild_mutation,
                .lasts = .end_of_round,
            });
        },
        else => {},
    }
}

fn omegaCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return set_structure.check(reader, use, .omega_worm);
}

fn omegaStanding(reader: *const Reader, use: abilities.Use) ?Rejection {
    return set_structure.standing(reader, use, .omega_worm);
}

fn omegaResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try set_structure.resolve(ctx, use, .omega_worm, .omega_network);
}

fn rapidBurrowingCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const rule: aim.UnitRule = .{ .side = .friend, .measured = false };
    if (aim.oneUnitRefusal(reader, use, rule)) |why| return why;
    const friend = aim.namedUnit(use);
    if (!reader.onBattlefield(friend)) return .target_illegal;
    if (reader.profile(friend).faction != .zerg) return .target_illegal;
    return burrowRefusal(reader, friend);
}

fn rapidBurrowingResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addStatus(use.targets[0].unit, .burrowed);
}
