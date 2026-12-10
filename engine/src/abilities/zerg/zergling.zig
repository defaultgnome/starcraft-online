//! Abilities the Zergling Unit prints, upgrades included: add one here.
//! Its variants are here too: Raptor, Swarmling, Vileling and Kerrigan swarm Raptor.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const impactCheck = shared.impactCheck;
const impactModifierAnswer = shared.impactModifierAnswer;
const rememberOnSelf = @import("../self_effects.zig").rememberOnSelf;
const missingModels = shared.missingModels;

const leap_bonus_inches = 2;
const metabolic_boost_dice = 2;
const raptor_strain_size_max = 4;
const reconstitution_models = 2;
const reconstitution_models_on_creep = 3;

pub const adrenal_glands: Ability = .{ .kind = .passive };
pub const adrenal_overload: Ability = .{
    .kind = .active,
    .check = impactCheck,
    .resolve = rememberOnSelf,
    .answer = impactModifierAnswer,
};
pub const debilitating_claws: Ability = .{
    .kind = .passive,
    .triggers = &.{.attack_resolved},
    .eligible = clawsEligible,
    .on = clawsOn,
};
pub const leap: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = rememberOnSelf,
    .answer = leapAnswer,
};
pub const metabolic_boost: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = rememberOnSelf,
    .answer = metabolicBoostAnswer,
};
pub const raptor_strain: Ability = .{ .kind = .passive, .answer = raptorStrainAnswer };
pub const zergling_reconstitution: Ability = .{
    .kind = .active,
    .check = reconstitutionCheck,
    .resolve = reconstitutionResolve,
};

/// The card prints it in the Combat Phase.
fn clawsEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const attack = occasion.trigger.attack_resolved;
    if (occasion.owner != .unit or occasion.owner.unit != attack.unit) return false;
    if (reader.view.phase != .combat) return false;
    if (attack.damage_dealt == 0 or attack.destroyed) return false;
    return reader.isEnemy(attack.unit, attack.target);
}

fn clawsOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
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

fn leapAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder.carrier() == null or question.* != .charge_roll) return;
    question.charge_roll.bonus +|= leap_bonus_inches;
}

fn metabolicBoostAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder.carrier() == null or question.* != .charge_roll) return;
    question.charge_roll.dice = @max(question.charge_roll.dice, metabolic_boost_dice);
}

fn raptorStrainAnswer(_: *const Reader, _: abilities.Holder, question: *Question) void {
    if (question.* != .movement_rules) return;
    question.movement_rules.passes_size_max = raptor_strain_size_max;
    question.movement_rules.ignores_access_points = true;
}

fn reconstitutionCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    return if (missingModels(reader, use.acting_unit.?)) null else .not_eligible_now;
}

fn reconstitutionResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const unit = use.acting_unit.?;
    const count: u8 = if (ctx.reader.onCreep(unit))
        reconstitution_models_on_creep
    else
        reconstitution_models;
    try ctx.respawn(unit, count);
}
