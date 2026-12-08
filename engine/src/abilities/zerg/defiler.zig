//! Abilities the Defiler Unit prints, upgrades included: add one here.
//! `todo` marks an ability not written yet.
//!
//! An ability that sets a token is refused while the data gives that token no size (#22, D13),
//! and is not listed as usable until then.

const abilities = @import("../../abilities.zig");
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
    .resolve = gestateResolve,
};
pub const gestate_dark_swarm = Ability.sizedBy(&.{.dark_swarm}, gestate_dark_swarm_written);
// Blocked: no Template sizes in the data (#22, D2).
pub const plague = Ability.todo(.active);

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
    const defiler = switch (occasion.owner) {
        .unit => |unit| unit,
        .card => return false,
    };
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
    try ctx.attackModifiers(.{ .evade_granted = true, .evade_modifier = @intFromBool(small) });
}
