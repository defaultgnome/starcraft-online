//! Abilities the Zealot Unit prints, upgrades included: add one here.
//! Its variants are here too: Praetor Guard.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const characteristics = @import("../../rules/characteristics.zig");
const geometry = @import("../../geometry.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const attackOf = shared.attackOf;
const hasWeapon = shared.hasWeapon;
const unitOf = shared.unitOf;

// Distances in 1/100 inch, as the cards print them.
const leg_enhancements_distance = 200;

/// Titan Killers: "Size 3 or larger".
const titan_size_min = 3;

/// "Roll 2D6 instead of D6 and use the higher result."
const charge_dice = 2;

pub const charge: Ability = .{
    .kind = .active,
    .gate = aim.beforeAction,
    .check = chargeCheck,
    .resolve = chargeResolve,
    .answer = chargeAnswer,
};
pub const leg_enhancements: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .move = leg_enhancements_distance },
    .check = legEnhancementsCheck,
    .resolve = legEnhancementsResolve,
};
pub const my_life_for_aiur: Ability = .{ .kind = .passive, .answer = myLifeForAiurAnswer };
pub const precognition: Ability = .{ .kind = .passive, .answer = precognitionAnswer };
pub const titan_killers: Ability = .{ .kind = .passive, .answer = titanKillersAnswer };
pub const we_stand_as_one: Ability = .{ .kind = .passive, .answer = weStandAsOneAnswer };
pub const zealous_round: Ability = .{
    .kind = .reaction,
    .triggers = &.{.damage_total},
    .eligible = zealousRoundEligible,
    .resolve = zealousRoundResolve,
};

fn titanKillersAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const held = switch (holder) {
        .owner => |held| held,
        .effect, .token => return,
    };
    if (question.* != .weapon or question.weapon.phase != .combat) return;
    // A Unit's passive: no card prints it.
    if (question.weapon.attacker != held.owner.unit) return;
    const target = question.weapon.target orelse return;
    if (characteristics.size(reader, target) >= titan_size_min) question.weapon.damage_fixed = 2;
}

fn chargeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.beforeAction(reader, use)) |why| return why;
    return if (use.targets.len == 0) null else .target_illegal;
}

/// An Effect on the active Unit that `chargeAnswer` reads, for this Activation's Charges.
fn chargeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .charge,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_activation,
    });
}

fn chargeAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .charge_roll) return;
    if (question.charge_roll.unit != holder.effect.unit) return;
    question.charge_roll.dice = @max(question.charge_roll.dice, charge_dice);
}

/// The Unit that took the upgrade asks for its own IMPACT; immunity is the target's to say.
fn myLifeForAiurAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or holder.owner.owner != .unit or question.* != .impact) return;
    if (question.impact.attacker != holder.owner.owner.unit) return;
    question.impact.dice_per_model +|= 1;
}

/// The Move itself is judged as it is made: a refused one refuses the command.
fn legEnhancementsCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    return if (use.path == null) .end_illegal else null;
}

fn legEnhancementsResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.extraMove(use.acting_unit.?, use.path.?, leg_enhancements_distance);
}

fn precognitionAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    const guard = unitOf(holder) orelse return;
    if (question.* != .evade_granted or question.evade_granted.defender != guard) return;
    question.evade_granted.granted = true;
}

fn weStandAsOneAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const attack = attackOf(holder, question) orelse return;
    const attacker = attack.weapon.attacker;
    if (!hasWeapon(reader, attacker, attack.weapon.id, .combat)) return;
    const board = reader.loadBoard();
    for (reader.view.units) |friend| {
        if (friend.id == attacker or friend.owner != reader.owner(attacker)) continue;
        if (!geometry.engagement.unitsEngaged(board, friend.id, attack.target)) continue;
        attack.weapon.addKeyword(.{ .precision = 2 });
        return;
    }
}

fn zealousRoundEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const zealots = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    if (occasion.trigger.damage_total.unit != zealots) return false;
    return !reader.activatedThisPhase(zealots);
}

fn zealousRoundResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.markActivated(use.owner.unit);
    try ctx.reducePendingDamage(2);
}
