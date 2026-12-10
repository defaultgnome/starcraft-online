//! Abilities the Roach Unit prints, upgrades included: add one here.
//! Its variants are here too: Corpser and Vile.
//! `todo` marks an ability not written yet.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

// Distances in 1/100 inch, as the cards print them.
const saliva_distance = 800;

const regeneration_heal = 2;

pub const burrow: Ability = .{ .kind = .active, .check = burrowCheck, .resolve = burrowResolve };
pub const debilitating_saliva: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = salivaEligible,
    .resolve = salivaResolve,
};
pub const glial_reconstitution: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = glialResolve,
};
pub const hydriodic_bile: Ability = .{ .kind = .passive };
pub const regeneration: Ability = .{
    .kind = .passive,
    .triggers = &.{.activation_started},
    .eligible = regenerationEligible,
    .on = regenerationOn,
};
pub const roachling_infestation: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    // Judged only when used: SUMMON sets a new Unit.
    .path_rule = .morph,
    .check = infestationCheck,
    .resolve = infestationResolve,
};
pub const tunneling_claws: Ability = .{ .kind = .passive, .answer = tunnelingClawsAnswer };

fn infestationCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    return if (use.path == null) .target_illegal else null;
}

/// R-173: the card's box reads 1-3 Models, and SUMMON brings the most.
fn infestationResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.summon(.roachling, use.acting_unit.?, use.path.?);
}

/// Ranged Attacks are the Assault Phase's. The shooter is the subject of range and sight.
fn salivaEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const shooter = occasion.trigger.attack_declared.unit;
    if (occasion.owner != .unit or reader.view.phase != .assault) return false;
    if (reader.owner(shooter) == occasion.player) return false;
    return reader.targetRefusal(occasion.owner, shooter, saliva_distance, .{}) == null;
}

fn salivaResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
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

fn regenerationEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const unit = occasion.trigger.activation_started.unit;
    if (occasion.owner != .unit or occasion.owner.unit != unit) return false;
    // The card prints it in the Assault Phase.
    if (reader.view.phase != .assault) return false;
    return reader.hasStatus(unit, .burrowed);
}

fn regenerationOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    try ctx.heal(occasion.owner.unit, regeneration_heal);
}

fn glialResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const unit = use.acting_unit.?;
    const inches: u8 = if (ctx.reader.onCreep(unit)) 2 else 1;
    try ctx.addEffect(unit, .{
        .source = .glial_reconstitution,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = inches } },
    });
}

fn tunnelingClawsAnswer(reader: *const Reader, _: abilities.Holder, question: *Question) void {
    if (question.* != .movement_rules) return;
    if (!reader.hasStatus(question.movement_rules.unit, .burrowed)) return;
    question.movement_rules.keeps_burrowed = true;
    question.movement_rules.through_units = true;
}

fn burrowCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (aim.unengaged(reader, use)) |why| return why;
    return null;
}

fn burrowResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const unit = use.acting_unit.?;
    if (ctx.reader.hasStatus(unit, .burrowed)) return ctx.removeStatus(unit, .burrowed);
    try ctx.addStatus(unit, .burrowed);
}
