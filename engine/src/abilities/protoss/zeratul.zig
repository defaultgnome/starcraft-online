//! Abilities the Zeratul Unit prints, upgrades included: add one here.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const geometry = @import("../../geometry.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const blink_distance = shared.blink_distance;
const hasWeapon = shared.hasWeapon;
const indicatorResolve = shared.indicatorResolve;
const pathCheck = shared.pathCheck;
const spotsRefusal = shared.spotsRefusal;
const targetedEligible = shared.targetedEligible;

// Distances in 1/100 inch, as the cards print them.
const void_prison_range = 800;
const void_prison_reach = 200;

pub const one_with_the_shadows: Ability = .{
    .kind = .passive,
    .triggers = &.{.action_resolved},
    .on = oneWithTheShadowsOn,
};
pub const prophetic_vision: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = targetedEligible,
    .resolve = propheticVisionResolve,
};
pub const sentenced_to_death: Ability = .{
    .kind = .active,
    .check = sentencedToDeathCheck,
    .target_kind = .unit,
    .resolve = sentencedToDeathResolve,
    .answer = sentencedToDeathAnswer,
};
pub const shadow_strike: Ability = .{
    .kind = .active,
    .check = shadowStrikeCheck,
    .resolve = shadowStrikeResolve,
};
pub const void_blink: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .place = .{ .distance = blink_distance } },
    .gate = aim.unengaged,
    .check = voidBlinkCheck,
    .resolve = voidBlinkResolve,
};
pub const void_prison_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = voidPrisonCheck,
    .target_kind = .point,
    .resolve = indicatorResolve,
    .aura = true,
    .answer = voidPrisonAnswer,
};
pub const void_prison = Ability.sizedBy(&.{.faction_indicator}, void_prison_written);

fn voidBlinkCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.unengaged(reader, use)) |why| return why;
    return pathCheck(reader, use);
}

fn voidBlinkResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.place(use.acting_unit.?, use.path.?, blink_distance, .{});
}

fn voidPrisonCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return spotsRefusal(reader, use, .faction_indicator, 1, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = void_prison_range },
    });
}

fn voidPrisonAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .token or question.* != .token_speed) return;
    const indicator = holder.token;
    const asked = &question.token_speed;
    if (reader.owner(asked.unit) == indicator.owner) return;
    if (!reader.tokenWithin(asked.unit, indicator.id, void_prison_reach)) return;
    asked.tally.addDebuff(2);
}

fn propheticVisionResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .evade_fixed = 4 } });
}

fn oneWithTheShadowsOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    const zeratul = occasion.owner.unitOrNull() orelse return;
    if (occasion.trigger.action_resolved.unit != zeratul) return;
    try ctx.addStatus(zeratul, .hidden);
}

/// The text names no range; rules 10.1 still ask for Line of Sight.
fn sentencedToDeathCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{ .side = .enemy });
}

/// Carried by Zeratul, since a weapon asks only its attacker's Effects.
fn sentencedToDeathResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .sentenced_to_death,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ use.targets[0].unit, 0 } },
    });
}

fn sentencedToDeathAnswer(
    reader: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    const held = switch (holder) {
        .effect => |held| held,
        .owner, .token => return,
    };
    if (question.* != .weapon) return;
    const weapon = &question.weapon;
    if (weapon.attacker != held.unit) return;
    const target = weapon.target orelse return;
    if (target != held.effect.kind.ability_defined[0]) return;
    if (!hasWeapon(reader, held.unit, weapon.id, .combat)) return;
    weapon.addKeyword(.{ .critical_hit = 2 });
}

fn shadowStrikeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (!reader.engaged(use.acting_unit.?)) return .unit_not_engaged;
    return null;
}

fn shadowStrikeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const board = ctx.reader.loadBoard();
    for (ctx.reader.view.units) |other| {
        if (other.owner == use.player) continue;
        if (!geometry.engagement.unitsEngaged(board, use.acting_unit.?, other.id)) continue;
        try ctx.hits(.{ .unit = other.id, .count = 4, .damage = 1 });
    }
}
