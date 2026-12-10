//! Abilities of the Terran Faction cards: add one here.
//! `todo` marks an ability not written yet.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const first_weapon = @import("../../attack/first_weapon.zig");
const questions = @import("../../rules/question.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const leave = @import("../self_effects.zig").leave;
const rememberOnSelf = @import("../self_effects.zig").rememberOnSelf;

// Distances in 1/100 inch, as the cards print them.
const ready_for_pickup_distance = 1200;
const pickup_rule: Ctx.PlaceRule = .{ .keeps_out_of_engagement = true };

// Blocked (#22, D12): no Unit profile for the Sabotage Drone it sets.
pub const griffin_support = Ability.todo(.active);
pub const mark_for_death: Ability = .{
    .kind = .active,
    .check = markCheck,
    .resolve = markResolve,
    .answer = markAnswer,
};
// Blocked (#22, D12): no Unit profile for the Point Defence Drone it sets.
pub const rapid_ingress = Ability.todo(.active);
pub const ready_for_pickup: Ability = .{
    .kind = .active,
    .gate = aim.beforeAction,
    .check = pickupCheck,
    .resolve = pickupResolve,
    .takes_path = true,
    .path_rule = .{ .place = .{ .distance = ready_for_pickup_distance, .rule = pickup_rule } },
    .open_aim = true,
};
pub const tactical_retreat: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = rememberOnSelf,
    .answer = retreatAnswer,
};
pub const terran_tenacity: Ability = .{
    .kind = .active,
    .check = terranTenacityCheck,
    .resolve = terranTenacityResolve,
};

fn markCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{ .side = .enemy });
}

fn markResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try leave(ctx, use, use.targets[0].unit);
}

/// R-099. A Mark names who made it (`from_unit`); an attacker's record of its spent first
/// weapon may be a bare Effect or share a Mark (`first_weapon.isSpent`).
fn markAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const marked = holder.carrier() orelse return;
    const made = holder.heldEffect() orelse return;
    if (question.* != .weapon or made.from_unit == null) return;
    const asked = &question.weapon;
    if (asked.target != marked or asked.attacker == marked) return;
    if (reader.findEffect(asked.attacker, .mark_for_death)) |held| {
        if (first_weapon.isSpent(held)) return;
    }
    const spent: questions.Spend = .{
        .source = .mark_for_death,
        .lasts = .end_of_activation,
    };
    asked.addKeywordOnce(.{ .critical_hit = 1 }, spent);
    asked.addKeywordOnce(.{ .precision = 1 }, spent);
}

fn retreatAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .disengage_penalty) return;
    const asked = &question.disengage_penalty;
    if (asked.unit == holder.effect.unit) asked.ignored = true;
}

fn pickupCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.beforeAction(reader, use)) |why| return why;
    if (aim.noTarget(reader, use)) |why| return why;
    if (use.path == null) return .target_illegal;
    return null;
}

/// R-101
fn pickupResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const unit = use.acting_unit.?;
    const path = use.path.?;
    try ctx.place(unit, path, ready_for_pickup_distance, pickup_rule);
    try ctx.consumeAction();
}

fn terranTenacityCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (reader.view.first_player_locked) return .not_eligible_now;
    return aim.noTarget(reader, use);
}

fn terranTenacityResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.claimFirstPlayer(use.player, true);
}
