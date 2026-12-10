//! Abilities the Terran Summoned Unit cards print (Auto-Turret, Holo Decoy, Point Defense Drone,
//! Sabotage Drone): add one here. `todo` marks an ability not written yet.

const abilities = @import("../../abilities.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;

/// In 1/100 inch.
const hologram_distance = 400;

/// Its rules are where Structure's are: a Decoy is no target of an ability and contests no
/// Marker (`Reader`, `marker_control`), and cannot Charge (`charge.zig`).
// ponytail: "never Engaged, cannot Engage" is a geometry change in `geometry/engagement.zig`,
// not written yet (follow-up issue to file).
pub const decoy: Ability = .{ .kind = .passive };
// Not written yet: a Move step for a Unit that is no Unit Turn's (follow-up issue to file).
pub const gliding = Ability.todo(.passive);
pub const have_a_nice_day = Ability.todo(.passive);
pub const lethal_hologram: Ability = .{
    .kind = .passive,
    .aura = true,
    .answer = hologramAnswer,
};
// Not written yet: a Ranged Attack outside an Activation (follow-up issue to file).
pub const overwatch = Ability.todo(.reaction);
pub const point_defense_laser = Ability.todo(.passive);
// Not written yet: a Choice and a set in Coherency at the End of the Round (follow-up issue).
pub const surprise = Ability.todo(.passive);
pub const timed_life: Ability = .{
    .kind = .passive,
    .triggers = &.{.round_ending},
    .on = timedLifeOn,
};

fn timedLifeOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const unit = switch (occasion.owner) {
        .unit => |id| id,
        .card => return,
    };
    try ctx.removeUnit(unit);
}

/// "All Weapons of Friendly Units targeting an Enemy Unit Within 4" of this Unit gain
/// PRECISION (1)."
fn hologramAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .weapon) return;
    const decoy_unit = holder.ownerUnit() orelse return;
    const asked = &question.weapon;
    const target = asked.target orelse return;
    if (reader.isEnemy(decoy_unit, asked.attacker)) return;
    if (!reader.isEnemy(decoy_unit, target)) return;
    if (reader.unitWithin(decoy_unit, target, hologram_distance)) {
        asked.addKeyword(.{ .precision = 1 });
    }
}
