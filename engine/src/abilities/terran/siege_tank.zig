//! Abilities the Siege Tank Unit prints, upgrades included: add one here.
//!
//! An Effect also reaches the questions about its carrier's attackers, so every answer checks
//! which Unit holds it.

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
const ownAttack = shared.ownAttack;

// Distances in 1/100 inch, as the cards print them.
const large_gap = 300;
const large_removes_size_max = 1;

const smart_shells_long_range_inches = 24;

/// How near the spotter a target must be for Coordinated Strike, in 1/100 inch.
const coordinated_strike_distance = 800;

pub const aftershock_rounds: Ability = .{ .kind = .passive, .answer = aftershockAnswer };
pub const coordinated_strike: Ability = .{
    .kind = .active,
    .check = coordinatedStrikeCheck,
    .resolve = coordinatedStrikeResolve,
    .answer = coordinatedStrikeAnswer,
};
pub const heavy_plating: Ability = .{ .kind = .passive, .answer = heavyPlatingAnswer };
pub const large: Ability = .{ .kind = .passive, .answer = largeAnswer };
pub const mode_transformation: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = modeTransformationResolve,
};
pub const point_blank: Ability = .{ .kind = .passive, .answer = pointBlankAnswer };
pub const shaped_blast: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = siegeAttackEligible,
    .resolve = shapedBlastResolve,
    .answer = shapedBlastAnswer,
};
pub const smart_shells: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = siegeAttackEligible,
    .resolve = smartShellsResolve,
    .answer = smartShellsAnswer,
};

fn aftershockAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .weapon) return;
    const asked = &question.weapon;
    if (asked.attacker != holder.ownerUnit() orelse return) return;
    if (!reader.hasStatus(asked.attacker, .siege_mode)) return;
    const target = asked.target orelse return;
    asked.damage_fixed = @max(1, characteristics.size(reader, target));
}

/// "Cannot target": asked of attacker and target alike.
fn pointBlankAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .may_target) return;
    const rule = &question.may_target;
    if (rule.attacker != holder.ownerUnit() orelse return) return;
    if (!reader.hasStatus(rule.attacker, .siege_mode)) return;
    const board = reader.loadBoard();
    if (geometry.engagement.unitsEngaged(board, rule.attacker, rule.target)) {
        rule.forbidden = true;
    }
}

fn siegeAttackEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const attack = ownAttack(occasion) orelse return false;
    return reader.hasStatus(attack.unit, .siege_mode);
}

fn shapedBlastAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .targeting_grant) return;
    question.targeting_grant.pinpoint = true;
}

fn shapedBlastResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .keywords = &.{ .pinpoint, .{ .locked_in = 4 } } });
}

fn smartShellsAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .targeting_grant) return;
    question.targeting_grant.indirect_fire = true;
    question.targeting_grant.long_range_inches = smart_shells_long_range_inches;
}

fn smartShellsResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .keywords = &.{
        .indirect_fire,
        .{ .long_range_inches = smart_shells_long_range_inches },
    } });
}

fn largeAnswer(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .owner or question.* != .movement_rules) return;
    question.movement_rules.gap_clearance = large_gap;
    question.movement_rules.removes_size_max = large_removes_size_max;
}

/// A friendly Unit, not Engaged now (R-057); no range or Line of Sight.
fn coordinatedStrikeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const rule: aim.UnitRule = .{ .side = .friend, .measured = false };
    if (aim.oneUnitRefusal(reader, use, rule)) |why| return why;
    const friend = aim.namedUnit(use);
    if (!reader.onBattlefield(friend) or reader.engaged(friend)) return .target_illegal;
    return null;
}

fn coordinatedStrikeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addEffect(use.targets[0].unit, .{
        .source = .coordinated_strike,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// The Unit carrying the Effect spots for the Shock Cannon of the tank that made it.
fn coordinatedStrikeAnswer(
    _: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    const spotter = holder.carrier() orelse return;
    const made = holder.heldEffect() orelse return;
    const origin = switch (question.*) {
        .range_origin => |*origin| origin,
        else => return,
    };
    if (origin.attacker != made.from_unit) return;
    if (origin.weapon != .shock_cannon) return;
    origin.allowSpotter(spotter, coordinated_strike_distance);
}

fn modeTransformationResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const tank = use.acting_unit.?;
    if (ctx.reader.hasStatus(tank, .siege_mode)) {
        try ctx.removeStatus(tank, .siege_mode);
    } else {
        try ctx.addStatus(tank, .siege_mode);
    }
}

fn heavyPlatingAnswer(reader: *const Reader, holder: abilities.Holder, question: *Question) void {
    const tank = holder.ownerUnit() orelse return;
    if (question.* != .target_keywords) return;
    if (reader.hasStatus(tank, .siege_mode)) return;
    question.target_keywords.addTough(1);
}
