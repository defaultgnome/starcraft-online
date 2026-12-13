//! Abilities the Kerrigan Unit prints, upgrades included: add one here.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const ids = @import("../../ids.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Question = @import("../../rules/question.zig").Question;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;
const grant = @import("../self_effects.zig").grant;

// Distances in 1/100 inch, as the cards print them.
const mutating_carapace_distance = 1800;

// Distances in 1/100 inch.
const leaping_strike_distance = 600;

const mutating_carapace_modifier = 2;

/// How near the Enemy Unit must be for Crushing Grip, in 1/100 inch.
const crushing_grip_distance = 1200;

pub const crushing_grip: Ability = .{
    .kind = .active,
    .check = crushingGripCheck,
    .target_kind = .unit,
    .resolve = crushingGripResolve,
};
pub const leaping_strike: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .place = .{ .distance = leaping_strike_distance } },
    .gate = aim.unengaged,
    .check = leapingStrikeCheck,
    .resolve = leapingStrikeResolve,
};
pub const mutating_carapace: Ability = .{
    .kind = .active,
    .check = mutatingCarapaceCheck,
    .target_kind = .unit,
    .resolve = mutatingCarapaceResolve,
    .answer = mutatingCarapaceAnswer,
};

fn mutatingCarapaceCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{
        .side = .enemy,
        .range = mutating_carapace_distance,
    });
}

fn mutatingCarapaceResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .ability_defined = .{ use.targets[0].unit, 0 } });
}

/// Against the selected Unit's attacks; Damage from an ability is not one (R-107).
fn mutatingCarapaceAnswer(
    _: *const Reader,
    holder: abilities.Holder,
    question: *Question,
) void {
    const carrier = holder.carrier() orelse return;
    const made = holder.heldEffect() orelse return;
    const selected: ids.UnitId = @intCast(made.kind.ability_defined[0]);
    switch (question.*) {
        .evade_granted => |*asked| {
            if (asked.defender != carrier or asked.attacker != selected) return;
            if (asked.attack_kind == .ability) return;
            asked.granted = true;
        },
        .evade_roll => |*roll| {
            if (roll.defender != carrier or roll.attacker != selected) return;
            roll.tally.addModifier(mutating_carapace_modifier);
        },
        else => {},
    }
}

fn leapingStrikeCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (use.path == null) return .end_illegal;
    return aim.unengaged(reader, use);
}

fn leapingStrikeResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.place(use.acting_unit.?, use.path.?, leaping_strike_distance, .{});
}

/// Rules 10.1: the Enemy Unit is selected, so it must be seen as well as in range.
fn crushingGripCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return aim.oneUnitRefusal(reader, use, .{
        .side = .enemy,
        .range = crushing_grip_distance,
    });
}

fn crushingGripResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.markActivated(use.targets[0].unit);
}
