//! Abilities the Stalker Unit prints, upgrades included: add one here.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const shared = @import("shared.zig");
const attackOf = shared.attackOf;
const blink_distance = shared.blink_distance;
const pathCheck = shared.pathCheck;
const shadowsResolve = shared.shadowsResolve;

pub const blink: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .check = pathCheck,
    .resolve = blinkResolve,
};
pub const fury_of_the_nerazim: Ability = .{ .kind = .passive, .answer = furyOfTheNerazimAnswer };
pub const path_of_shadows: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = shadowsResolve,
};

fn blinkResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const rule: Ctx.PlaceRule = .{ .keeps_out_of_engagement = true };
    try ctx.place(use.acting_unit.?, use.path.?, blink_distance, rule);
}

fn furyOfTheNerazimAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    const attack = attackOf(holder, question) orelse return;
    if (attack.weapon.id != .particle_disruptors) return;
    if (!reader.isEnemy(attack.weapon.attacker, attack.target)) return;
    if (!reader.activatedThisPhase(attack.target)) return;
    attack.weapon.addKeyword(.instant);
}
