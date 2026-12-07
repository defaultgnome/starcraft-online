//! Zerg abilities, batch Z2, one declaration per `AbilityId`.

const abilities = @import("../../abilities.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const targeting = @import("../../attack/targeting.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Effect = @import("../../effect.zig").Effect;
const Exec = @import("../../exec.zig").Exec;
const Question = @import("../../rules/characteristics.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;
const WeaponPhase = @import("../../effect.zig").WeaponPhase;

// Distances in 1/100 inch, as the cards print them.
const saliva_distance = 800;
const mutating_carapace_distance = 1800;

const mutating_carapace_modifier = 2;
const scourge_queen_precision = 4;
const regeneration_heal = 2;

// Ancillary Carapace's `ability_defined`: whether it has been used in the running Activation,
// and whether outside any in this Phase.
const used_in_activation = 0;
const used_outside = 1;

pub const ancillary_carapace: Ability = .{
    .kind = .passive,
    .triggers = &.{ .armour_roll, .activation_started },
    .eligible = ancillaryEligible,
    .on = ancillaryOn,
};
pub const brood_instinct: Ability = .{
    .kind = .reaction,
    .triggers = &.{.evade_roll},
    .eligible = broodEligible,
    .for_unit = evading,
    .resolve = broodResolve,
};
pub const carapace: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = carapaceEligible,
    .for_unit = rolling,
    .resolve = carapaceResolve,
};
pub const debilitating_claws: Ability = .{
    .kind = .passive,
    .triggers = &.{.attack_resolved},
    .eligible = clawsEligible,
    .on = clawsOn,
};
pub const debilitating_saliva: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = salivaEligible,
    .resolve = salivaResolve,
};
pub const feral_rage: Ability = .{
    .kind = .active,
    .check = closeCombatCheck,
    .resolve = feralRageResolve,
};
pub const instinctive_reaction: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = instinctiveEligible,
    .for_unit = attacked,
    .resolve = instinctiveResolve,
};
pub const missile_attacks: Ability = .{
    .kind = .active,
    .check = rangedCheck,
    .resolve = missileAttacksResolve,
};
pub const mutating_carapace: Ability = .{
    .kind = .active,
    .check = mutatingCarapaceCheck,
    .resolve = mutatingCarapaceResolve,
    .answer = mutatingCarapaceAnswer,
};
pub const predation: Ability = .{
    .kind = .active,
    .check = closeCombatCheck,
    .resolve = predationResolve,
};
pub const regeneration: Ability = .{
    .kind = .passive,
    .triggers = &.{.activation_started},
    .eligible = regenerationEligible,
    .on = regenerationOn,
};
pub const scourge_queen: Ability = .{
    .kind = .active,
    .check = scourgeQueenCheck,
    .resolve = scourgeQueenResolve,
    .answer = scourgeQueenAnswer,
};

/// The Armour Roll of the Unit itself that has not had it yet (R-118), or an Activation
/// starting while the last one's use is still recorded.
fn ancillaryEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    // The marker is an Effect of this ability: only the Unit's own passive listens.
    if (occasion.effect != null) return false;
    const unit = occasion.owner.unit;
    const used = usedBy(reader, unit);
    switch (occasion.trigger) {
        .activation_started => return used[used_in_activation] != 0,
        .armour_roll => |roll| {
            if (roll.unit != unit or roll.amount == 0) return false;
            return used[slotNow(reader)] == 0;
        },
        else => unreachable,
    }
}

fn ancillaryOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const unit = occasion.owner.unit;
    var used = usedBy(&ctx.reader, unit);
    if (occasion.trigger == .activation_started) {
        used[used_in_activation] = 0;
    } else {
        used[slotNow(&ctx.reader)] = 1;
        try ctx.attackModifiers(.{ .tough = 1 });
    }
    try ctx.addEffect(unit, .{
        .source = .ancillary_carapace,
        .kind = .{ .ability_defined = used },
        .expires = .end_of_phase,
    });
}

fn usedBy(reader: *const Reader, unit: ids.UnitId) [2]u32 {
    const held = reader.findEffect(unit, .ancillary_carapace) orelse return .{ 0, 0 };
    return held.kind.ability_defined;
}

/// R-118: no player is active outside an Activation.
fn slotNow(reader: *const Reader) usize {
    return if (reader.view.active_player != null) used_in_activation else used_outside;
}

fn broodEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    return reader.owner(occasion.trigger.evade_roll.unit) == occasion.player;
}

fn evading(trigger: Trigger) ids.UnitId {
    return trigger.evade_roll.unit;
}

fn broodResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .evade_modifier = 1 });
}

fn carapaceEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    return reader.owner(occasion.trigger.armour_roll.unit) == occasion.player;
}

fn rolling(trigger: Trigger) ids.UnitId {
    return trigger.armour_roll.unit;
}

fn carapaceResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .tough = 1 });
}

/// The card prints it in the Combat Phase. `attack_resolved` reports the primary target alone.
fn clawsEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const attack = occasion.trigger.attack_resolved;
    if (occasion.owner != .unit or occasion.owner.unit != attack.unit) return false;
    if (reader.view.phase != .combat) return false;
    if (attack.damage_dealt == 0 or attack.destroyed) return false;
    return reader.isEnemy(attack.unit, attack.target);
}

fn clawsOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    const attack = occasion.trigger.attack_resolved;
    try ctx.addEffect(attack.target, .{
        .source = .debilitating_claws,
        .from_unit = attack.unit,
        .kind = .{ .weapon_debuff = .{
            .weapon = null,
            .change = .{ .characteristic = .hit, .amount = 1 },
        } },
    });
}

/// Ranged Attacks are the Assault Phase's. The shooter is the subject of range and sight.
fn salivaEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const shooter = occasion.trigger.attack_declared.unit;
    if (occasion.owner != .unit or reader.view.phase != .assault) return false;
    if (reader.owner(shooter) == occasion.player) return false;
    return reader.targetRefusal(occasion.owner, shooter, saliva_distance, .{}) == null;
}

fn salivaResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.addEffect(use.trigger.?.attack_declared.unit, .{
        .source = .debilitating_saliva,
        .from_unit = use.owner.unit,
        .kind = .{ .weapon_debuff = .{
            .weapon = null,
            .phase = .assault,
            .change = .{ .characteristic = .hit, .amount = 1 },
        } },
    });
}

fn instinctiveEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (reader.view.phase != .combat) return false;
    return reader.owner(occasion.trigger.attack_declared.target) == occasion.player;
}

fn attacked(trigger: Trigger) ids.UnitId {
    return trigger.attack_declared.target;
}

fn instinctiveResolve(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .evade_granted = true });
}

fn closeCombatCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return weaponCheck(reader, use, .combat);
}

fn rangedCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return weaponCheck(reader, use, .assault);
}

/// No targets, and a weapon of `phase` for the grant to change.
fn weaponCheck(reader: *const Reader, use: abilities.Use, phase: WeaponPhase) ?Rejection {
    if (use.targets.len != 0) return .target_illegal;
    const carried = targeting.loadoutOf(reader, use.acting_unit.?);
    for (carried.slots()) |slot| {
        if (slot.weapon.phase == phase) return null;
    }
    return .target_illegal;
}

fn feralRageResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .combat,
        .keyword = .{ .precision = 2 },
        .first_only = true,
    } });
}

fn missileAttacksResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .assault,
        .keyword = .{ .precision = 1 },
        .first_only = true,
    } });
}

fn predationResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .combat,
        .keyword = .instant,
    } });
}

/// Until the End of the Round, on the active Unit, sourced by the ability used.
fn grant(ctx: *Ctx, use: abilities.Use, kind: Effect.Kind) Exec.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{ .source = use.ability, .kind = kind });
}

fn mutatingCarapaceCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const enemy = use.targets[0].unit;
    if (reader.owner(enemy) == use.player) return .target_illegal;
    return reader.targetRefusal(use.owner, enemy, mutating_carapace_distance, .{});
}

fn mutatingCarapaceResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .ability_defined = .{ use.targets[0].unit, 0 } });
}

/// Against the selected Unit's attacks; Damage from an ability is not one (R-107).
fn mutatingCarapaceAnswer(
    _: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner => return,
    };
    const selected: ids.UnitId = @intCast(held.effect.kind.ability_defined[0]);
    switch (question.*) {
        .evade_granted => |*asked| {
            if (asked.defender != held.unit or asked.attacker != selected) return;
            if (asked.attack_kind == .ability) return;
            asked.granted = true;
        },
        .evade_roll => |*roll| {
            if (roll.defender != held.unit or roll.attacker != selected) return;
            roll.tally.addModifier(mutating_carapace_modifier);
        },
        else => {},
    }
}

fn regenerationEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const unit = occasion.trigger.activation_started.unit;
    if (occasion.owner != .unit or occasion.owner.unit != unit) return false;
    // The card prints it in the Assault Phase.
    if (reader.view.phase != .assault) return false;
    return reader.hasStatus(unit, .burrowed);
}

fn regenerationOn(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try ctx.heal(occasion.owner.unit, regeneration_heal);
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
fn scourgeQueenResolve(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try grant(ctx, use, .{ .ability_defined = .{ 0, 0 } });
}

fn scourgeQueenAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner => return,
    };
    if (question.* != .weapon or question.weapon.phase != .combat) return;
    // A weapon asks its target's Effects too.
    if (question.weapon.attacker != held.unit) return;
    question.weapon.addKeyword(.instant);
    question.weapon.addKeyword(.{ .precision = scourge_queen_precision });
}
