//! Abilities the Pylon, the Protoss Summoned Unit card, prints: add one here. `todo` marks an
//! ability not written yet.

const abilities = @import("../../abilities.zig");
const Ability = @import("../../abilities.zig").Ability;
const Arrival = abilities.Arrival;
const Permit = abilities.Permit;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;

// In 1/100 inch.
const ingenuity_distance = 400;

pub const khalai_ingenuity: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = ingenuityAnswer,
};
pub const pylon_overwatch: Ability = Ability.todo(.reaction);
pub const pylon_warp_conduit: Ability = .{ .kind = .passive, .arrive = conduitArrive };

pub const bloodshard_monument: Ability = Ability.todo(.passive);
pub const explosive_charge: Ability = Ability.todo(.passive);
pub const nimble: Ability = Ability.todo(.passive);
pub const proximity_detonation: Ability = Ability.todo(.passive);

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
