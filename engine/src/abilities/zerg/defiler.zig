//! Abilities the Defiler Unit prints, upgrades included: add one here.
//! `todo` marks an ability not written yet.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const std = @import("std");
const abilities = @import("../../abilities.zig");
const dice = @import("../../dice.zig");
const geometry = @import("../../geometry.zig");
const template = @import("../../attack/template.zig");
const tokens = @import("../tokens.zig");
const aim = @import("../aim.zig");
const characteristics = @import("../../rules/characteristics.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const shared = @import("shared.zig");
const oneTokenRefusal = shared.oneTokenRefusal;
const setToken = shared.setToken;
const tokenAt = shared.tokenAt;

// Distances in 1/100 inch.
const dark_swarm_set_range = 400;
const dark_swarm_reach = 400;
const plague_range = 1000;
const plague_dice_base = 2;
const plague_bm_min = 1;
const plague_bm_max = 3;
/// The Target Number at 1 BM; each BM more makes it 1 easier.
const plague_target_base = 5;

/// `costs.zig` removes the Model and takes the BM off.
pub const consume: Ability = .{ .kind = .passive };
pub const dark_swarm: Ability = .{
    .kind = .reaction,
    .triggers = &.{.attack_declared},
    .eligible = darkSwarmEligible,
    .resolve = darkSwarmResolve,
};
pub const gestate_dark_swarm_written: Ability = .{
    .kind = .active,
    .open_aim = true,
    .gate = aim.oneToken,
    .check = gestateCheck,
    .target_kind = .point,
    .resolve = gestateResolve,
};
pub const gestate_dark_swarm = Ability.sizedBy(&.{.dark_swarm}, gestate_dark_swarm_written);
pub const plague: Ability = .{
    .kind = .active,
    .open_aim = true,
    .check = plagueCheck,
    .target_kind = .point,
    .resolve = plagueResolve,
};

/// "Wholly Within 10" and Line of Sight of this Unit" (R-178: the template is 5" across).
fn plagueCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (use.paid < plague_bm_min or use.paid > plague_bm_max) return .payment_illegal;
    if (use.targets.len != 1 or use.targets[0] != .point) return .target_illegal;
    const circle: geometry.Circle = .{ .centre = use.targets[0].point, .radius = template.radius };
    return tokens.placeable(reader, circle, .{
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .wholly_within = plague_range },
        .seen_by = use.acting_unit.?,
    });
}

/// Each Unit under the template loses HIDDEN, then takes NON-LETHAL DAMAGE (1) for each die
/// that passes: 5+ for 1 BM, 4+ for 2, 3+ for 3.
fn plagueResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const number: u8 = plague_target_base - use.paid + 1;
    const under = try template.cover(&ctx.reader, use.targets[0].point, .ability);
    for (under) |covered| {
        try ctx.removeStatus(covered.unit, .hidden);
        const count = @min(plague_dice_base + covered.count, std.math.maxInt(u8));
        var effects: u16 = 0;
        for (try ctx.rollD6(@intCast(count))) |face| {
            if (dice.passes(face, number)) effects += 1;
        }
        try ctx.nonLethalDamageFrom(use.acting_unit, covered.unit, effects);
    }
}

fn gestateCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return oneTokenRefusal(reader, use, .dark_swarm, .{
        .unoccupied = true,
        .anchors = &.{.{ .unit = use.acting_unit.? }},
        .proximity = .{ .within = dark_swarm_set_range },
        .seen_by = use.acting_unit.?,
    });
}

fn gestateResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    var token = tokenAt(use, 0, .dark_swarm);
    token.displacement = true;
    try setToken(ctx, token);
}

/// A friendly target and this Defiler both near the same friendly Dark Swarm token.
fn darkSwarmEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const defiler = occasion.owner.unitOrNull() orelse return false;
    const target = occasion.trigger.attack_declared.target;
    if (reader.owner(target) != occasion.player) return false;
    for (reader.view.tokens) |token| {
        if (token.kind != .dark_swarm or token.owner != occasion.player) continue;
        if (!reader.tokenWithin(target, token.id, dark_swarm_reach)) continue;
        if (reader.tokenWithin(defiler, token.id, dark_swarm_reach)) return true;
    }
    return false;
}

fn darkSwarmResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const target = use.trigger.?.attack_declared.target;
    const small = characteristics.size(&ctx.reader, target) == 1;
    try ctx.attackModifiers(.{ .guard = .{
        .evade_granted = true,
        .evade_modifier = @intFromBool(small),
    } });
}
