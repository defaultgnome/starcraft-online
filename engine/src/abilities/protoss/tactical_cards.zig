//! Abilities of the Protoss Tactical cards that no Protoss Unit prints: add one here.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const arrival_file = @import("../arrival.zig");
const command = @import("../../command.zig");
const geometry = @import("../../geometry.zig");
const ids = @import("../../ids.zig");
const reserves = @import("../reserves.zig");
const tokens = @import("../tokens.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const Trigger = @import("../../trigger.zig").Trigger;
const closeCombatCheck = aim.closeCombatCheck;
const weaponCheck = aim.weaponCheck;
const shared = @import("shared.zig");
const grant = @import("../self_effects.zig").grant;
const indicatorCheck = shared.indicatorCheck;
const indicatorResolve = shared.indicatorResolve;
const pathCheck = shared.pathCheck;
const shadowsResolve = shared.shadowsResolve;

// Distances in 1/100 inch, as the cards print them.
const warp_conduit_enemy_distance = 1000;
const phase_distance = 300;
const surveillance_distance = 600;

/// Photon Overcharge: HITS 3 (1).
const photon_hits = 3;

const photon_damage = 1;

/// Master of Robotics: HEAL (2).
const robotics_heal = 2;

pub const anakh_sun: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = shadowsResolve,
};
// Named with the use it discounts (R-104), so no window ever offers it.
pub const ancestral_wisdom: Ability = .{
    .kind = .reaction,
    .triggers = &.{.ability_cost},
    .eligible = Ability.never,
    .resolve = Ability.nothing,
    .answer = ancestralWisdomAnswer,
};
pub const ancient_pride: Ability = .{
    .kind = .active,
    .check = anyWeaponCheck,
    .resolve = ancientPrideResolve,
};
pub const ground_armor: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = groundEligible,
    .for_unit = aim.armourRollUnit,
    .resolve = groundArmorResolve,
};
pub const ground_weapons: Ability = .{
    .kind = .active,
    .check = groundRangedCheck,
    .resolve = groundWeaponsResolve,
};
pub const guardian_shell: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = groundEligible,
    .for_unit = aim.armourRollUnit,
    .resolve = guardianShellResolve,
};
pub const personal_transport: Ability = .{
    .kind = .active,
    .gate = personalTransportGate,
    .check = personalTransportCheck,
    .resolve = personalTransportResolve,
};
pub const phase: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .place = .{ .distance = phase_distance } },
    .check = pathCheck,
    .resolve = phaseResolve,
};
pub const photon_overcharge: Ability = .{
    .kind = .reaction,
    .triggers = &.{.entered_battlefield},
    .eligible = enemyArrivedElsewhere,
    .resolve = photonOverchargeResolve,
};
pub const plasma_shields: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = plasmaShieldsEligible,
    .for_unit = aim.armourRollUnit,
    .resolve = plasmaShieldsResolve,
};
pub const quick_strikes: Ability = .{
    .kind = .active,
    .check = closeCombatCheck,
    .resolve = quickStrikesResolve,
};
pub const strategic_recall: Ability = .{
    .kind = .active,
    .check = strategicRecallCheck,
    .resolve = strategicRecallResolve,
};
pub const surveillance_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = indicatorCheck,
    .target_kind = .point,
    .resolve = indicatorResolve,
    .aura = true,
    .answer = surveillanceAnswer,
};
pub const surveillance = Ability.sizedBy(&.{.faction_indicator}, surveillance_written);
pub const veil_of_shadows: Ability = .{
    .kind = .reaction,
    .triggers = &.{.place_resolved},
    .eligible = veilEligible,
    .for_unit = placed,
    .resolve = veilResolve,
};
pub const warp_conduit_written: Ability = .{
    .kind = .active,
    // A point cannot be tried out by the listing; with no indicator size, it is not listed.
    .open_aim = true,
    .gate = aim.oneToken,
    .check = warpConduitCheck,
    .target_kind = .point,
    .resolve = warpConduitResolve,
    .triggers = &.{.round_ending},
    .eligible = hasConduit,
    .on = warpConduitAsk,
};
pub const warp_conduit = Ability.sizedBy(&.{.faction_indicator}, warp_conduit_written);
pub const weapons_of_the_firstborn: Ability = .{
    .kind = .active,
    .check = groundRangedCheck,
    .resolve = firstbornResolve,
};
pub const zealous_charge: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = zealousChargeResolve,
};

pub const master_of_robotics: Ability = .{
    .kind = .active,
    .check = masterOfRoboticsCheck,
    .resolve = masterOfRoboticsResolve,
};

// A grant is refused where the Unit carries no weapon it could change.
fn anyWeaponCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return weaponCheck(reader, use, null);
}

/// "The active Ground Unit's first Ranged Weapon".
fn groundRangedCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (!reader.hasTag(use.acting_unit.?, .ground)) return .target_illegal;
    return weaponCheck(reader, use, .assault);
}

fn ancientPrideResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .keyword = .instant,
        .first_only = true,
    } });
}

fn groundWeaponsResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .assault,
        .keyword = .{ .critical_hit = 1 },
        .first_only = true,
    } });
}

fn quickStrikesResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .weapon_keyword = .{
        .weapon = null,
        .phase = .combat,
        .keyword = .{ .precision = 2 },
        .first_only = true,
    } });
}

fn firstbornResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .weapon_buff = .{
        .weapon = null,
        .phase = .assault,
        .change = .{ .characteristic = .range, .amount = 4 },
        .first_only = true,
    } });
}

/// FAQ: a Unit serving as an Entry Edge counts as its player's own (`otherThanOwnEdge`).
fn enemyArrivedElsewhere(reader: *const Reader, occasion: abilities.Occasion) bool {
    const entered = occasion.trigger.entered_battlefield;
    if (reader.owner(entered.unit) == occasion.player) return false;
    return arrival_file.otherThanOwnEdge(entered.via);
}

fn photonOverchargeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const unit = use.trigger.?.entered_battlefield.unit;
    try ctx.hits(.{ .unit = unit, .count = photon_hits, .damage = photon_damage });
}

/// "Instead of performing an action, the active, Unengaged Ground Unit." R-111: a Biological
/// Structure cannot be returned, the ability's only effect.
fn personalTransportGate(reader: *const Reader, use: abilities.Use) ?Rejection {
    const unit = use.acting_unit.?;
    if (!reader.hasTag(unit, .ground)) return .target_illegal;
    if (reserves.isBiologicalStructure(reader, unit)) return .target_illegal;
    if (aim.unengaged(reader, use)) |why| return why;
    return aim.beforeAction(reader, use);
}

fn personalTransportCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (personalTransportGate(reader, use)) |why| return why;
    return aim.noTarget(reader, use);
}

/// R-156: the Deploy that follows is the Unit's Action. Its Unit Turn waits before the Action,
/// and a Unit in Reserves there must Deploy before the Activation ends (`activation`).
fn personalTransportResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.returnToReserves(use.acting_unit.?);
}

/// "Anywhere on the battlefield more than 10" away from any Enemy model."
fn warpConduitCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.onePoint(reader, use)) |why| return why;
    const size = tokens.radius(.faction_indicator) orelse return .ability_not_implemented;
    if (aim.oneToken(reader, use)) |why| return why;
    const circle: geometry.Circle = .{ .centre = use.targets[0].point, .radius = size };
    if (tokens.placeable(reader, circle, .{})) |why| return why;
    const near = reader.enemyModelWithin(use.player, circle, warp_conduit_enemy_distance);
    if (near) return .end_illegal;
    return null;
}

/// A card's indicator belongs to no Unit.
fn warpConduitResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const size = tokens.radius(.faction_indicator).?;
    _ = try ctx.addToken(.{
        .kind = .faction_indicator,
        .owner = use.player,
        .from_unit = null,
        .circle = .{ .centre = use.targets[0].point, .radius = size },
    });
}

/// The player's Warp Conduit indicator, which Cleanup takes away at the End of the Round.
fn conduitOf(reader: *const Reader, player: ids.PlayerId) ?u16 {
    // Warp Conduit sets nothing but a faction indicator.
    return tokens.setBy(reader.view, player, .warp_conduit);
}

fn hasConduit(reader: *const Reader, occasion: abilities.Occasion) bool {
    return conduitOf(reader, occasion.player) != null;
}

/// "May": the answer names the Unit and where its Leading Model goes, or declines.
fn warpConduitAsk(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    if (!hasConduit(&ctx.reader, occasion)) return;
    try ctx.askInput(.{
        .player = occasion.player,
        .kind = .targets,
        .indicator = conduitOf(&ctx.reader, occasion.player),
    }, warpConduitDeploy);
}

/// One Ground Unit of the player's own in Reserves. A refused Deploy refuses the answer, and the
/// player may still decline (FAQ: the deploy is then wasted).
fn warpConduitDeploy(
    ctx: *Ctx,
    waiting: Ctx.Waiting,
    answer: command.Command.AbilityInput,
) Ctx.Error!void {
    if (answer.decline) return;
    if (answer.targets.len != 1 or answer.targets[0] != .unit) return ctx.refuse(.target_illegal);
    const path = answer.path orelse return ctx.refuse(.end_illegal);
    const unit = answer.targets[0].unit;
    if (!inReservesToDeploy(&ctx.reader, waiting.player, unit)) return ctx.refuse(.target_illegal);
    const token = conduitOf(&ctx.reader, waiting.player) orelse return;
    try arrival_file.deployAtIndicator(ctx, unit, token, path);
}

/// Whether `unit` is a Ground Unit of `player` waiting in Reserves. `ability_input` names only
/// Units there are, and none of the opponent's hidden ones.
fn inReservesToDeploy(reader: *const Reader, player: ids.PlayerId, unit: ids.UnitId) bool {
    const found = reader.unit(unit);
    if (found.owner != player) return false;
    if (found.onBattlefield() or found.destroyed) return false;
    return reader.hasTag(unit, .ground);
}

fn phaseResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.place(use.acting_unit.?, use.path.?, phase_distance, .{});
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

fn strategicRecallCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    const unit = use.acting_unit.?;
    if (!reader.hasTag(unit, .ground)) return .target_illegal;
    // R-111: returning it is the ability's only effect.
    if (reserves.isBiologicalStructure(reader, unit)) return .target_illegal;
    if (aim.unengaged(reader, use)) |why| return why;
    return aim.beforeAction(reader, use);
}

fn strategicRecallResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.consumeAction();
    try ctx.returnToReserves(use.acting_unit.?);
}

/// A card's: "before a Friendly Ground Unit makes an Armour Roll".
fn groundEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const defender = aim.armourRollUnit(occasion.trigger);
    if (reader.owner(defender) != occasion.player) return false;
    return reader.hasTag(defender, .ground);
}

fn plasmaShieldsEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (!groundEligible(reader, occasion)) return false;
    const defender = aim.armourRollUnit(occasion.trigger);
    return reader.hasTag(defender, .mechanical) and reader.hasStatus(defender, .shielded);
}

fn groundArmorResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .tough = 1 } });
}

fn guardianShellResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .dodge = 2 } });
}

fn plasmaShieldsResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .tough = 1, .dodge = 1 } });
}

/// "When a Friendly Support Unit activates a Special Ability that costs PE". Only the card's
/// own player is asked.
fn ancestralWisdomAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    if (holder != .owner or question.* != .ability_cost) return;
    const asked = &question.ability_cost;
    const unit = asked.unit orelse return;
    if (asked.cost == 0 or reader.profile(unit).slot != .support) return;
    asked.reduction += 1;
}

fn veilEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const unit = occasion.trigger.place_resolved.unit;
    return reader.owner(unit) == occasion.player and reader.unit(unit).damage > 0;
}

fn placed(trigger: Trigger) ids.UnitId {
    return trigger.place_resolved.unit;
}

fn veilResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.heal(use.trigger.?.place_resolved.unit, 2);
}

fn zealousChargeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .zealous_charge,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = 2 } },
    });
}

/// "The active Mechanical Unit".
fn masterOfRoboticsCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (!reader.hasTag(use.acting_unit.?, .mechanical)) return .target_illegal;
    return aim.noTarget(reader, use);
}

fn masterOfRoboticsResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.heal(use.acting_unit.?, robotics_heal);
}
