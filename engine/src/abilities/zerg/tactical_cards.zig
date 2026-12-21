//! Abilities of the Zerg Tactical cards that no Zerg Unit prints: add one here.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const characteristics = @import("../../rules/characteristics.zig");
const content = @import("../../content.zig");
const data = @import("data");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const lists = @import("../../lists.zig");
const reserves = @import("../reserves.zig");
const supply = @import("../../rules/supply.zig");
const tokens = @import("../tokens.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const leave = @import("../self_effects.zig").leave;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;
const shared = @import("shared.zig");
const burrowRefusal = shared.burrowRefusal;
const closeCombatCheck = aim.closeCombatCheck;
const grant = @import("../self_effects.zig").grant;
const impactCheck = shared.impactCheck;
const impactModifierAnswer = shared.impactModifierAnswer;
const rememberOnSelf = @import("../self_effects.zig").rememberOnSelf;
const missingModels = shared.missingModels;
const oneTokenRefusal = shared.oneTokenRefusal;
const setToken = shared.setToken;
const setTumor = shared.setTumor;
const spreadRefusal = shared.spreadRefusal;
const tokenAt = shared.tokenAt;
const weaponCheck = aim.weaponCheck;

// Distances in 1/100 inch.
const oversight_reach = 600;

/// MORPH (Ravager) 1: the Ravager is one Model.
const ravager_models = 1;

const poison_damage = 2;
const larva_models = 2;

pub const carapace: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = carapaceEligible,
    .for_unit = aim.armourRollUnit,
    .resolve = carapaceResolve,
};
pub const creep_spread_written: Ability = .{
    .kind = .active,
    .check = spreadCheck,
    .target_kind = .point,
    .resolve = spreadResolve,
    .open_aim = true,
};
pub const creep_spread = Ability.sizedBy(&.{.creep_tumor}, creep_spread_written);
pub const excrete_creep_written: Ability = .{
    .kind = .active,
    .check = spreadCheck,
    .target_kind = .point,
    .resolve = spreadResolve,
    .open_aim = true,
};
pub const excrete_creep = Ability.sizedBy(&.{.creep_tumor}, excrete_creep_written);
pub const extended_claws: Ability = .{
    .kind = .active,
    .check = impactCheck,
    .resolve = rememberOnSelf,
    .answer = impactModifierAnswer,
};
pub const feral_rage: Ability = .{
    .kind = .active,
    .check = closeCombatCheck,
    .resolve = feralRageResolve,
};
pub const lie_in_wait: Ability = .{
    .kind = .active,
    .check = lieInWaitCheck,
    .resolve = lieInWaitResolve,
};
pub const missile_attacks: Ability = .{
    .kind = .active,
    .check = rangedCheck,
    .resolve = missileAttacksResolve,
};
pub const nasty_surprise: Ability = .{
    .kind = .active,
    .check = nastySurpriseCheck,
    .resolve = nastySurpriseResolve,
};
pub const oversight_mode_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = oversightCheck,
    .target_kind = .point,
    .resolve = oversightResolve,
    .aura = true,
    .answer = oversightAnswer,
};
pub const oversight_mode = Ability.sizedBy(&.{.faction_indicator}, oversight_mode_written);
pub const pneumatized_carapace: Ability = .{
    .kind = .reaction,
    .triggers = &.{.charge_rolled},
    .eligible = pneumatizedEligible,
    .for_unit = charger,
    .resolve = pneumatizedResolve,
};
pub const poisonous_essence: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = poisonResolve,
    .triggers = &.{.phase_ending},
    .eligible = poisonDue,
    .on = poisonSpreads,
};
pub const predation: Ability = .{
    .kind = .active,
    .check = closeCombatCheck,
    .resolve = predationResolve,
};
/// The command names the Model that leaves as its target, and where the Ravager is set as its
/// path.
pub const ravager_morph: Ability = .{
    .kind = .active,
    .takes_path = true,
    .path_rule = .{ .morph = .ravager },
    .open_aim = true,
    .gate = morphGate,
    .check = morphCheck,
    .target_kind = .model,
    .resolve = morphResolve,
};
pub const spawn_larva: Ability = .{
    .kind = .active,
    .check = spawnLarvaCheck,
    .resolve = spawnLarvaResolve,
};
pub const tunnel_network: Ability = .{
    .kind = .active,
    .check = tunnelNetworkCheck,
    .resolve = tunnelNetworkResolve,
};

fn carapaceEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    return reader.owner(occasion.trigger.armour_roll.unit) == occasion.player;
}

fn carapaceResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .tough = 1 } });
}

fn rangedCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return weaponCheck(reader, use, .assault);
}

fn feralRageResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .combat,
        .keyword = .{ .precision = 2 },
        .first_only = true,
    } });
}

fn missileAttacksResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .assault,
        .keyword = .{ .precision = 1 },
        .first_only = true,
    } });
}

fn predationResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .combat,
        .keyword = .instant,
    } });
}

/// Creep Spread and Excrete Creep print the same text.
fn spreadCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const radius = tokens.radius(.creep_tumor) orelse return .ability_not_implemented;
    return spreadRefusal(reader, use, radius);
}

fn spreadResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    // A card's token goes with no Unit.
    try setTumor(ctx, use, tokens.radius(.creep_tumor).?, null);
}

fn morphGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    const profile = reader.profile(use.acting_unit.?);
    // R-165
    if ((profile.variant_of orelse profile.id) != .roach) return .target_illegal;
    const available = supply.availableSupply(reader, use.player) orelse return null;
    const ravager = content.unitProfile(reader.view.rules_version, .ravager);
    if (lists.bracketSupply(ravager, ravager_models) > available) return .not_enough_supply;
    return null;
}

/// Whether the Ravager may stand where the path says is `Ctx.morph`'s to judge.
fn morphCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (morphGate(reader, use)) |why| return why;
    if (use.path == null) return .target_illegal;
    return if (removedModel(use) == null) .target_illegal else null;
}

fn morphResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.morph(.{
        .unit = use.acting_unit.?,
        .profile = data.UnitProfileId.ravager,
        .removed = &.{removedModel(use).?},
        .at = use.path.?,
    });
}

/// The one target, a Model of the active Unit.
fn removedModel(use: abilities.Use) ?ids.ModelIndex {
    if (use.targets.len != 1 or use.targets[0] != .model) return null;
    const model = use.targets[0].model;
    return if (model.unit == use.acting_unit.?) model.model else null;
}

fn pneumatizedEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    return reader.owner(occasion.trigger.charge_rolled.unit) == occasion.player;
}

fn charger(trigger: Trigger) ids.UnitId {
    return trigger.charge_rolled.unit;
}

fn pneumatizedResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.addChargeDice(1);
}

fn oversightCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return oneTokenRefusal(reader, use, .faction_indicator, .{});
}

fn oversightResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    var token = tokenAt(use, 0, .faction_indicator);
    // The card's token: no Unit takes it with it.
    token.from_unit = null;
    try setToken(ctx, token);
}

fn oversightAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .token or question.* != .detection) return;
    const unit = question.detection.unit;
    if (reader.owner(unit) == holder.token.owner) return;
    if (reader.tokenWithin(unit, holder.token.id, oversight_reach)) {
        question.detection.detected = true;
    }
}

fn tunnelNetworkCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    const unit = use.acting_unit.?;
    if (!reader.hasTag(unit, .ground)) return .target_illegal;
    // R-111
    if (reserves.cannotBurrow(reader, unit)) return .target_illegal;
    if (aim.beforeAction(reader, use)) |why| return why;
    return aim.unengaged(reader, use);
}

fn tunnelNetworkResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.consumeAction();
    try ctx.returnToReserves(use.acting_unit.?);
}

fn poisonResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try leave(ctx, use, use.acting_unit.?);
}

/// Only the marked Unit's Effect acts, not the card that prints the ability.
fn poisonDue(_: *const Reader, occasion: abilities.Occasion) bool {
    return occasion.effect != null and occasion.trigger.phase_ending.phase == .assault;
}

fn poisonSpreads(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const marked = occasion.carrier.?;
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.reader.view.units) |unit| {
        if (unit.owner == occasion.player or !unit.onBattlefield()) continue;
        if (!ctx.reader.hasTag(unit.id, .biological)) continue;
        const board = ctx.reader.loadBoard();
        if (!geometry.engagement.unitsEngaged(board, marked, unit.id)) continue;
        try ctx.nonLethalDamageFrom(marked, unit.id, poison_damage);
    }
}

fn spawnLarvaCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    const unit = use.acting_unit.?;
    if (reader.isUnique(unit) or !reader.hasTag(unit, .biological)) return .target_illegal;
    if (characteristics.size(reader, unit) != 1) return .target_illegal;
    return if (missingModels(reader, unit)) null else .not_eligible_now;
}

fn spawnLarvaResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.respawn(use.acting_unit.?, larva_models);
}

fn lieInWaitCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (aim.unengaged(reader, use)) |why| return why;
    return burrowRefusal(reader, use.acting_unit.?);
}

fn lieInWaitResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addStatus(use.acting_unit.?, .burrowed);
}

fn nastySurpriseCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (!reader.hasTag(use.acting_unit.?, .ground)) return .target_illegal;
    return null;
}

fn nastySurpriseResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.removeStatus(use.acting_unit.?, .burrowed);
}
