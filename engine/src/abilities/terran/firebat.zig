//! Abilities the Firebat Unit prints, upgrades included: add one here. `todo` marks an ability
//! not written yet: Fire It Up, Need a Light? and Incinerator Gauntlets wait for Flamer Template
//! attacks and the Fire Wall token (`attack_not_supported` today).
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const isOwnEffect = @import("shared.zig").isOwnEffect;
const leave = @import("../self_effects.zig").leave;

/// NON-LETHAL DAMAGE (X), BUFF Speed (X) and PRECISION (X) of Stimpack.
const stimpack_damage = 2;
const stimpack_speed = 3;
const stimpack_precision = 3;

pub const fire_it_up: Ability = Ability.todo(.passive);
pub const firebat_stimpack: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = stimpackResolve,
    .answer = stimpackAnswer,
};
pub const incinerator_gauntlets: Ability = Ability.todo(.active);
pub const need_a_light: Ability = Ability.todo(.passive);

fn stimpackResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.nonLethalDamage(use.acting_unit.?, stimpack_damage);
    try leave(ctx, use, use.acting_unit.?);
}

/// The Perdition Flamethrower and every Close Combat Weapon gain PRECISION (3).
fn stimpackAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (!isOwnEffect(holder)) return;
    const carrier = holder.carrier() orelse return;
    switch (question.*) {
        .speed => |*tally| tally.addBuff(stimpack_speed),
        .weapon => |*asked| {
            if (asked.attacker != carrier) return;
            if (asked.id != .perdition_flamethrower and asked.phase != .combat) return;
            asked.addKeyword(.{ .precision = stimpack_precision });
        },
        else => {},
    }
}
