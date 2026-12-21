//! Abilities the Pylon, the Protoss Summoned Unit card, prints: add one here. `todo` marks an
//! ability not written yet.

const abilities = @import("../../abilities.zig");
const Ability = @import("../../abilities.zig").Ability;
const Arrival = abilities.Arrival;
const Permit = abilities.Permit;
const cards = @import("../cards.zig");
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const shared = @import("shared.zig");

// In 1/100 inch.
const ingenuity_distance = 400;

pub const khalai_ingenuity: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = ingenuityAnswer,
};
pub const pylon_overwatch: Ability = .{
    .kind = .reaction,
    .triggers = &.{.activation_ending},
    .eligible = overwatchEligible,
    .resolve = overwatchResolve,
};
pub const pylon_warp_conduit: Ability = .{ .kind = .passive, .arrive = conduitArrive };

/// "A Unit Within 8\"", whoever's: the owner of the Pylon is asked.
pub const bloodshard_monument: Ability = .{
    .kind = .passive,
    .triggers = &.{.supply_reduced},
    .eligible = monumentEligible,
    .on = monumentOn,
};
pub const explosive_charge: Ability = Ability.todo(.passive);
/// Against Attacks and Special Abilities alike, as Combat Shield grants it (R-130).
pub const nimble: Ability = .{ .kind = .passive, .answer = nimbleAnswer };
pub const proximity_detonation: Ability = Ability.todo(.passive);

// Distances in 1/100 inch, as the cards print them.
const overwatch_distance = 800;
const monument_distance = 800;

fn monumentEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const pylon = occasion.owner.unitOrNull() orelse return false;
    // The Pylon set this Round has no Special Abilities.
    if (reader.setThisRound(pylon)) return false;
    const reduced = occasion.trigger.supply_reduced;
    if (!shared.stoodWithin(reader, pylon, reduced.stood, monument_distance)) return false;
    return cards.nthNonUnique(reader.view, occasion.player, 0) != null;
}

/// R-122: the player picks among the cards when there is more than one.
fn monumentOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    try cards.readyOneNonUnique(ctx, occasion.player);
}

fn nimbleAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .evade_granted) return;
    const grant = &question.evade_granted;
    if (grant.defender != holder.owner.owner.unitOrNull()) return;
    grant.granted = true;
    if (grant.attack_kind == .ability) grant.outside_attack = true;
}

/// R-196, as the Auto-Turret's: offered once an Enemy Unit's Activation has ended.
fn overwatchEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const pylon = occasion.owner.unitOrNull() orelse return false;
    if (reader.setThisRound(pylon)) return false;
    const ending = occasion.trigger.activation_ending.unit;
    if (!reader.isEnemy(pylon, ending) or !reader.onBattlefield(ending)) return false;
    // Full aiming waits for `resolve`: HIDDEN or Engaged edge cases refuse there.
    return reader.unitWithin(pylon, ending, overwatch_distance) and
        reader.unitVisible(pylon, ending);
}

fn overwatchResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const pylon = use.owner.unitOrNull() orelse return;
    const target = use.trigger.?.activation_ending.unit;
    const slot = ctx.reader.loadout(pylon).slotOf(.overcharged_pylon).?;
    try ctx.rangedAttack(pylon, slot, target);
}

/// "This Unit's Activation ends": the Pylon's own, which it has none of, so the arriving Unit's.
fn conduitArrive(reader: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .entry_unit) return .{ .refused = .not_eligible_now };
    // The Pylon set this Round has no Special Abilities (Structure excepted).
    if (reader.setThisRound(arrival.via.entry_unit.unit)) return .{ .refused = .not_eligible_now };
    if (reader.hasTag(arrival.unit, .flying)) return .{ .refused = .target_illegal };
    return .{ .allowed = .{ .ends_activation = true, .once_per_round = true } };
}

/// Once per Round for the Pylon: a Friendly Unit that already had it reduced is the record.
fn ingenuityAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .ability_cost) return;
    const pylon = holder.ownerUnit() orelse return;
    if (reader.setThisRound(pylon)) return;
    const asked = &question.ability_cost;
    const user = asked.unit orelse return;
    // A free ability does not use up the once a Round.
    if (asked.cost == 0 or reader.isEnemy(pylon, user)) return;
    if (!reader.unitWithin(pylon, user, ingenuity_distance)) return;
    for (reader.view.units) |held| {
        if (reader.isEnemy(pylon, held.id)) continue;
        if (reader.findEffect(held.id, .khalai_ingenuity) != null) return;
    }
    asked.reduction +|= 1;
    asked.spend(.{ .source = .khalai_ingenuity, .lasts = .end_of_round });
}
