//! Abilities of Stukov's Forces: Stukov, the Infested Units, the Faction Card, its Tactical Cards
//! and its Virus Cards. INFESTATION is a Status (`Ctx.infest`), "treated as a DEBUFF": Restoration
//! answers it (`common.zig`). `Reader.infestedByAshes` is Ashes of the UED's Infested tag.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const base_size = @import("../../base_size.zig");
const content = @import("../../content.zig");
const common = @import("../common.zig");
const creep = @import("creep.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const reader_file = @import("../reader.zig");
const reserves = @import("../reserves.zig");
const set_structure = @import("../set_structure.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = reader_file.Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;

// Distances in 1/100 inch, as the cards print them.
const spread_distance = 800;
const admiral_distance = 800;
const warden_distance = 600;
const kill_switch_damage = 2;
const brutal_distance = 1200;
const parasitic_distance = 800;
const swarm_move = 200;
const jump_distance = 800;
const carrier_distance = 1200;
const carrier_heal = 2;
const overwatch_distance = 1400;
const detection_distance = 800;
const detonation_distance = 200;
const creep_distance = 600;
const rifle_precision = 2;

pub const infestation: Ability = .{ .kind = .passive };
pub const stukovs_creep = creep.creep_removal;
pub const ashes_of_the_ued: Ability = .{ .kind = .passive };

pub const spread_infestation: Ability = .{
    .kind = .active,
    .check = spreadCheck,
    .target_kind = .unit,
    .resolve = spreadResolve,
};
pub const admiral_of_the_infested: Ability = .{
    .kind = .active,
    .check = admiralCheck,
    .target_kind = .unit,
    .resolve = admiralResolve,
};
pub const bio_kill_switch: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = killSwitchResolve,
};
pub const corrode_armor: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_resolved},
    .eligible = corrodeEligible,
    .resolve = corrodeResolve,
};
pub const plague_warden: Ability = .{ .kind = .passive, .aura = true, .answer = wardenAnswer };

pub const hostile_incubation: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    // Judged only when used: the Infested Missile Turret is a new Unit.
    .path_rule = .morph,
    .futile = incubationStanding,
    .check = incubationCheck,
    .resolve = incubationResolve,
};
pub const for_the_swarm: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .move = swarm_move },
    .futile = aim.unengaged,
    .gate = swarmGate,
    .check = swarmCheck,
    .resolve = swarmResolve,
};
pub const parasitic_bio_toxins: Ability = .{
    .kind = .reaction,
    .triggers = &.{.action_resolved},
    .eligible = parasiticEligible,
    .target_kind = .unit,
    .check = parasiticCheck,
    .resolve = parasiticResolve,
};
pub const brutal_instinct: Ability = .{
    .kind = .reaction,
    .triggers = &.{.activation_ending},
    .eligible = brutalEligible,
    .target_kind = .unit,
    .check = brutalCheck,
    .resolve = brutalResolve,
};

pub const live_for_the_swarm: Ability = .{ .kind = .passive, .answer = liveAnswer };
pub const detonation: Ability = .{
    .kind = .reaction,
    .triggers = &.{.model_destroyed},
    .eligible = detonationEligible,
    .resolve = detonationResolve,
};
pub const trooper_detonation: Ability = .{
    .kind = .reaction,
    .triggers = &.{.model_destroyed},
    .eligible = detonationEligible,
    .resolve = trooperDetonationResolve,
};
pub const plagued_munitions: Ability = .{
    .kind = .passive,
    .triggers = &.{.attack_resolved},
    .on = munitionsOn,
};

pub const ocular_overwatch: Ability = .{
    .kind = .reaction,
    .triggers = &.{.activation_ending},
    .eligible = overwatchEligible,
    .resolve = overwatchResolve,
};
pub const turret_detection: Ability = .{ .kind = .passive, .aura = true, .answer = turretAnswer };
pub const infestation_jump: Ability = .{
    .kind = .reaction,
    .triggers = &.{.supply_reduced},
    .eligible = jumpEligible,
    .target_kind = .unit,
    .check = jumpCheck,
    .resolve = jumpResolve,
};

pub const universal_carrier: Ability = .{
    .kind = .passive,
    .triggers = &.{.supply_reduced},
    .eligible = carrierEligible,
    .on = carrierOn,
};
pub const fetid_touch: Ability = .{ .kind = .passive };
pub const growing_infestation: Ability = .{ .kind = .passive };

// Stukov

fn spreadCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{ .side = .enemy, .range = spread_distance });
}

fn spreadResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.infest(use.targets[0].unit, .spread_infestation, use.acting_unit);
}

/// The Enemy Unit with INFESTATION Within 8" in Line of Sight, and, if named, a Non-Unique
/// Infested Friendly Unit Within 8" of it that the user sees (R-056).
fn admiralCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len == 0 or use.targets.len > 2) return .target_illegal;
    for (use.targets) |target| if (target != .unit) return .target_illegal;
    const enemy = use.targets[0].unit;
    if (reader.owner(enemy) == use.player or !reader.hasStatus(enemy, .infestation)) {
        return .target_illegal;
    }
    if (reader.targetRefusal(use.owner, enemy, admiral_distance, .{})) |why| return why;
    if (use.targets.len == 1) return null;
    const friend = use.targets[1].unit;
    if (reader.owner(friend) != use.player or reader.isUnique(friend)) return .target_illegal;
    if (!reader.hasTag(friend, .infested)) return .target_illegal;
    if (reader.targetRefusal(use.owner, friend, null, .{})) |why| return why;
    return if (reader.unitWithin(enemy, friend, admiral_distance)) null else .target_out_of_range;
}

/// R-055: the Enemy Unit counts as Activated this Phase and loses INFESTATION; the Friendly
/// Unit's Activation Marker goes.
fn admiralResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const enemy = use.targets[0].unit;
    try ctx.markActivated(enemy);
    try ctx.removeStatus(enemy, .infestation);
    if (use.targets.len == 2) try ctx.clearActivation(use.targets[1].unit);
}

/// Each Enemy Unit with INFESTATION on the battlefield suffers Damage (2); those that did lose it.
fn killSwitchResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    // Events replace the slice, so this one stays as it was while it is walked.
    for (ctx.reader.view.units) |unit| {
        if (unit.owner == use.player or !unit.onBattlefield()) continue;
        if (!unit.statuses.infestation) continue;
        try ctx.damage(unit.id, kill_switch_damage);
        if (ctx.reader.onBattlefield(unit.id)) try ctx.removeStatus(unit.id, .infestation);
    }
}

fn wardenAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .objective_supply) return;
    const stukov = holder.ownerUnit() orelse return;
    const asked = &question.objective_supply;
    if (!reader.isEnemy(stukov, asked.unit)) return;
    if (!reader.hasStatus(asked.unit, .infestation)) return;
    if (reader.unitWithin(stukov, asked.unit, warden_distance)) asked.addOnce(.plague_warden, -1);
}

fn corrodeEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const attack = occasion.trigger.attack_resolved;
    if (occasion.owner.unitOrNull() != attack.unit) return false;
    if (!reader.onBattlefield(attack.target) or !reader.isEnemy(attack.unit, attack.target)) {
        return false;
    }
    const carried = reader.loadout(attack.unit);
    const slot = carried.slotOf(attack.weapon) orelse return false;
    return carried.slots()[slot].weapon.phase == .assault;
}

fn corrodeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.trigger.?.attack_resolved.target, .{
        .source = use.ability,
        .from_unit = use.owner.unitOrNull(),
        .kind = .{ .debuff = .{ .characteristic = .armour, .amount = 1 } },
    });
}

// The Faction Card

fn incubationStanding(reader: *const Reader, use: abilities.Use) ?Rejection {
    return set_structure.standing(reader, use, .infested_missile_turret);
}

fn incubationCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return set_structure.check(reader, use, .infested_missile_turret);
}

fn incubationResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try set_structure.resolve(ctx, use, .infested_missile_turret, .hostile_incubation);
}

// Tactical Cards

fn swarmGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    const unit = use.acting_unit.?;
    const fitting = reader.hasTag(unit, .biological) and reader.hasTag(unit, .ground);
    return if (fitting) null else .target_illegal;
}

/// The Move itself is judged as it is made: a refused one refuses the command.
fn swarmCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (swarmGate(reader, use)) |why| return why;
    if (use.path == null) return .end_illegal;
    return aim.noTarget(reader, use);
}

fn swarmResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.extraMove(use.acting_unit.?, use.path.?, swarm_move);
}

/// A Friendly Infested Unit ended its action Within 8" of an Enemy Unit.
fn parasiticEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const acted = occasion.trigger.action_resolved.unit;
    if (reader.owner(acted) != occasion.player or !reader.hasTag(acted, .infested)) return false;
    for (reader.view.units) |enemy| {
        const near = reader.unitWithin(acted, enemy.id, parasitic_distance);
        if (enemy.owner != occasion.player and near) return true;
    }
    return false;
}

fn parasiticCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const rule: aim.UnitRule = .{ .side = .enemy, .measured = false };
    if (aim.oneUnitRefusal(reader, use, rule)) |why| return why;
    const enemy = aim.namedUnit(use);
    if (reader.targetRefusal(use.owner, enemy, null, .{})) |why| return why;
    const acted = use.trigger.?.action_resolved.unit;
    return if (reader.unitWithin(acted, enemy, parasitic_distance)) null else .target_out_of_range;
}

fn parasiticResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.infest(use.targets[0].unit, .parasitic_bio_toxins, use.trigger.?.action_resolved.unit);
}

fn brutalEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const ending = occasion.trigger.activation_ending.unit;
    if (reader.owner(ending) == occasion.player) return false;
    for (reader.view.units) |friend| {
        if (brutalReaches(reader, occasion.player, ending, friend.id)) return true;
    }
    return false;
}

fn brutalReaches(
    reader: *const Reader,
    player: ids.PlayerId,
    ending: ids.UnitId,
    friend: ids.UnitId,
) bool {
    if (reader.owner(friend) != player or !reader.hasTag(friend, .ground)) return false;
    return reader.unitWithin(ending, friend, brutal_distance);
}

/// "Gains or loses BURROWED": the Friendly Ground Unit goes the other way from where it is.
fn brutalCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const rule: aim.UnitRule = .{ .side = .friend, .measured = false };
    if (aim.oneUnitRefusal(reader, use, rule)) |why| return why;
    const friend = aim.namedUnit(use);
    const ending = use.trigger.?.activation_ending.unit;
    if (!brutalReaches(reader, use.player, ending, friend)) return .target_illegal;
    const gains = !reader.hasStatus(friend, .burrowed);
    return if (gains and reserves.cannotBurrow(reader, friend)) .target_illegal else null;
}

fn brutalResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const friend = use.targets[0].unit;
    if (ctx.reader.hasStatus(friend, .burrowed)) return ctx.removeStatus(friend, .burrowed);
    try ctx.addStatus(friend, .burrowed);
}

// Infested Marine and Trooper

fn liveAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon) return;
    const weapon = &question.weapon;
    const unit = holder.ownerUnit() orelse return;
    if (weapon.attacker != unit) return;
    if (weapon.id != .infested_c_14_rifle and weapon.phase != .combat) return;
    const target = weapon.target orelse return;
    if (reader.hasStatus(target, .infestation) or nearCreep(reader, target)) {
        weapon.addKeyword(.{ .precision = rifle_precision });
    }
}

/// Within 6" of any Source of Creep or Creep Tumor.
fn nearCreep(reader: *const Reader, unit: ids.UnitId) bool {
    for (reader.view.tokens) |token| {
        if (token.kind == .creep_tumor and reader.tokenWithin(unit, token.id, creep_distance)) {
            return true;
        }
    }
    for (reader.view.units) |source| {
        const near = reader.unitWithin(source.id, unit, creep_distance);
        if (near and reader.isSourceOfCreep(source.id)) return true;
    }
    return false;
}

fn detonationEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const dead = occasion.trigger.model_destroyed;
    if (occasion.owner.unitOrNull() != dead.unit) return false;
    for (reader.view.units) |enemy| {
        if (enemy.owner != occasion.player and detonationReaches(reader, dead, enemy.id)) {
            return true;
        }
    }
    return false;
}

fn detonationReaches(
    reader: *const Reader,
    dead: Trigger.ModelDestroyed,
    enemy: ids.UnitId,
) bool {
    if (!reader.onBattlefield(enemy)) return false;
    const card = content.unitProfile(reader.view.rules_version, reader.unit(dead.unit).profile);
    const stood = base_size.baseOf(card).at(dead.position, 0);
    return circleReaches(reader, stood, enemy, detonation_distance);
}

/// Any Model of the Unit is within `distance` of `there`.
fn circleReaches(
    reader: *const Reader,
    there: geometry.Circle,
    unit: ids.UnitId,
    distance: i32,
) bool {
    for (reader.unit(unit).models) |model| {
        if (geometry.circlesWithin(there, reader_file.circleOf(model), distance)) return true;
    }
    return false;
}

/// HITS (1) for each Model destroyed, on every Enemy Unit Within 2" of where it stood.
fn blast(ctx: *Ctx, use: abilities.Use, damage: u8) Ctx.Error!void {
    const dead = use.trigger.?.model_destroyed;
    for (ctx.reader.view.units) |enemy| {
        if (enemy.owner == use.player) continue;
        if (!detonationReaches(&ctx.reader, dead, enemy.id)) continue;
        try ctx.hits(.{ .unit = enemy.id, .count = dead.together, .damage = damage });
    }
}

fn detonationResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try blast(ctx, use, 1);
}

fn trooperDetonationResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try blast(ctx, use, 2);
}

fn munitionsOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const attack = occasion.trigger.attack_resolved;
    if (occasion.owner.unitOrNull() != attack.unit) return;
    if (attack.weapon != .infested_c_14_rifle or attack.damage_dealt == 0) return;
    if (!ctx.reader.onBattlefield(attack.target)) return;
    try ctx.nonLethalDamageFrom(attack.unit, attack.target, 1);
}

// Infested Missile Turret

fn overwatchEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const turret = occasion.owner.unitOrNull() orelse return false;
    const ending = occasion.trigger.activation_ending.unit;
    if (reader.setThisRound(turret) or !reader.onBattlefield(turret)) return false;
    if (!reader.isEnemy(turret, ending) or !reader.hasTag(ending, .flying)) return false;
    return reader.unitWithin(turret, ending, overwatch_distance) and
        reader.unitVisible(turret, ending);
}

fn overwatchResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const turret = use.owner.unitOrNull() orelse return;
    const target = use.trigger.?.activation_ending.unit;
    const slot = ctx.reader.loadout(turret).slotOf(.firefly_missiles).?;
    try ctx.rangedAttack(turret, slot, target);
}

fn turretAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    common.detectionWithin(reader, holder, question, detection_distance);
}

fn jumpEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const turret = occasion.owner.unitOrNull() orelse return false;
    const reduced = occasion.trigger.supply_reduced;
    if (!reduced.was_infested or reader.setThisRound(turret)) return false;
    if (reduced.owner == occasion.player or reader.currentSupply(reduced.unit) != 0) return false;
    for (reader.view.units) |other| {
        if (jumpReaches(reader, reduced.stood, reduced.unit, other.id, occasion.player)) {
            return true;
        }
    }
    return false;
}

fn jumpReaches(
    reader: *const Reader,
    stood: []const geometry.Circle,
    from: ids.UnitId,
    other: ids.UnitId,
    player: ids.PlayerId,
) bool {
    if (other == from or reader.owner(other) == player) return false;
    if (!reader.onBattlefield(other)) return false;
    for (stood) |there| {
        if (circleReaches(reader, there, other, jump_distance)) return true;
    }
    return false;
}

fn jumpCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const rule: aim.UnitRule = .{ .side = .enemy, .measured = false };
    if (aim.oneUnitRefusal(reader, use, rule)) |why| return why;
    const enemy = aim.namedUnit(use);
    if (reader.targetRefusal(use.owner, enemy, null, .{})) |why| return why;
    const reduced = use.trigger.?.supply_reduced;
    return if (jumpReaches(reader, reduced.stood, reduced.unit, enemy, use.player))
        null
    else
        .target_out_of_range;
}

fn jumpResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.infest(use.targets[0].unit, .infestation_jump, use.trigger.?.supply_reduced.unit);
}

// Virus Cards

fn carrierEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const reduced = occasion.trigger.supply_reduced;
    return reduced.was_infested and reduced.owner != occasion.player and
        carrierTarget(reader, occasion.player, reduced.stood) != null;
}

/// The first Friendly Biological Unit Within 12" of where the Enemy Unit stood.
fn carrierTarget(
    reader: *const Reader,
    player: ids.PlayerId,
    stood: []const geometry.Circle,
) ?ids.UnitId {
    for (reader.view.units) |friend| {
        if (friend.owner != player or !reader.onBattlefield(friend.id)) continue;
        if (!reader.hasTag(friend.id, .biological) or reader.unit(friend.id).damage == 0) continue;
        for (stood) |there| {
            if (circleReaches(reader, there, friend.id, carrier_distance)) return friend.id;
        }
    }
    return null;
}

// ponytail: the target is the first wounded one; asking the player waits for a test that needs it.
fn carrierOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const stood = occasion.trigger.supply_reduced.stood;
    const friend = carrierTarget(&ctx.reader, occasion.player, stood) orelse return;
    try ctx.heal(friend, carrier_heal);
}
