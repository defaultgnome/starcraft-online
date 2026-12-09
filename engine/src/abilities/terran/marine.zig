//! Abilities the Marine Unit prints, upgrades included: add one here.
//! Its variants are here too: Raynor's Raiders.
//! Stimpack, which the Marine also prints, is in `marauder.zig`.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const command = @import("../../command.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Arrival = abilities.Arrival;
const Permit = abilities.Permit;

// Distances in 1/100 inch, as the cards print them.
const rapid_reinforcements_place = 1000;
const rapid_reinforcements_distance = 800;

/// How near a Grenades - Frag target must be, in 1/100 inch.
const frag_distance = 800;

/// Raiders Roll!: "the CP cost reduced by 1".
const raiders_roll_reduction = 1;

/// In 1/100 inch.
const slugthrower_distance = 800;

pub const combat_shield: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = combatShieldResolve,
    .answer = combatShieldAnswer,
};
pub const grenades_frag: Ability = .{ .kind = .passive, .answer = fragAnswer };
pub const raiders_roll: Ability = .{ .kind = .passive, .answer = raidersAnswer };
pub const rapid_reinforcements: Ability = .{ .kind = .passive, .arrive = reinforcementsArrive };
pub const slugthrower: Ability = .{ .kind = .passive, .answer = slugthrowerAnswer };

fn fragAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon) return;
    const asked = &question.weapon;
    if (asked.attacker != holder.ownerUnit() orelse return) return;
    if (asked.phase != .assault or asked.id != .c_14_rifle) return;
    const target = asked.target orelse return;
    if (reader.unitWithin(asked.attacker, target, frag_distance)) asked.surge_dice = .d6;
}

fn combatShieldResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .combat_shield,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// R-130: against Close Combat Attacks and every Damage of an enemy's Special Ability.
fn combatShieldAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .evade_granted) return;
    const grant = &question.evade_granted;
    if (grant.defender != holder.effect.unit) return;
    // No Unit behind it: a card's, which only an opponent aims at this Unit.
    if (grant.attacker) |attacker| {
        if (!reader.isEnemy(attacker, grant.defender)) return;
    }
    switch (grant.attack_kind orelse return) {
        .ranged => return,
        .close_combat, .impact, .hits => grant.granted = true,
        .ability => {
            grant.granted = true;
            grant.outside_attack = true;
        },
    }
}

fn raidersAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner) return;
    const raiders = holder.owner.owner.unit;
    // "Nominated to deploy from Reserves".
    if (reader.onBattlefield(raiders)) return;
    switch (question.*) {
        .usable_in_reserves => |*asked| {
            if (asked.unit == raiders and asked.ability == .stimpack) asked.allowed = true;
        },
        .ability_cost => |*asked| {
            if (asked.unit != raiders or asked.ability != .stimpack) return;
            asked.reduction += raiders_roll_reduction;
        },
        else => {},
    }
}

/// "This Unit" PLACEs itself: the ability allows no other Unit to PLACE from it.
fn reinforcementsArrive(_: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .place_from) return .{ .refused = .not_eligible_now };
    const enabler = arrival.via.place_from.enabler;
    if (!std.meta.eql(enabler, command.AbilityOwner{ .unit = arrival.unit })) {
        return .{ .refused = .not_eligible_now };
    }
    return .{ .allowed = .{
        .place = rapid_reinforcements_place,
        .enemy_distance_more_than = rapid_reinforcements_distance,
        .ends_activation = true,
    } };
}

fn slugthrowerAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const marines = holder.ownerUnit() orelse return;
    const weapon = switch (question.*) {
        .weapon => |*weapon| weapon,
        else => return,
    };
    if (weapon.id != .c_14_rifle) return;
    const target = weapon.target orelse return;
    if (!reader.unitWithin(marines, target, slugthrower_distance)) return;
    weapon.addKeyword(.{ .anti_evade = 1 });
}
