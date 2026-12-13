//! Abilities the Goliath Unit prints, upgrades included: add one here.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const isOwnEffect = shared.isOwnEffect;
const leave = @import("../self_effects.zig").leave;
const selection_distance = shared.selection_distance;

pub const ares_class_targeting_system: Ability = .{ .kind = .passive };
pub const target_lock: Ability = .{
    .kind = .active,
    .check = selectionCheck,
    .target_kind = .unit,
    .resolve = targetLockResolve,
    .answer = targetLockAnswer,
};

/// One Enemy Unit Within 12".
fn selectionCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{ .side = .enemy, .range = selection_distance });
}

fn targetLockResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try leave(ctx, use, use.targets[0].unit);
}

/// The Effect sits on the selected enemy.
fn targetLockAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon or !isOwnEffect(holder)) return;
    const asked = &question.weapon;
    if (asked.target != holder.carrier() orelse return) return;
    const selector = (holder.heldEffect() orelse return).from_unit.?;
    if (reader.isEnemy(selector, asked.attacker)) return;
    if (reader.unit(asked.attacker).profile != .goliath) return;
    if (asked.id != .autocannon) return;
    asked.surge_tags_added.insert(.light);
    asked.surge_tags_added.insert(.armoured);
    asked.surge_dice = .d3_plus_1;
}
