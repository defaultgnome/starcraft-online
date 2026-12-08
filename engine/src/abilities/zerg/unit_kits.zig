//! Zerg abilities of a Unit's own kit (Zergling, Roach, Hydralisk, Queen, Kerrigan, Burrow) and the
//! Zerg swarm cards that name them: add a new Zerg Unit's own ability here.

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const ids = @import("../../ids.zig");
const Ability = abilities.Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Reader = @import("../reader.zig").Reader;
const reserves = @import("../reserves.zig");
const Rejection = @import("../../rejection.zig").Rejection;

/// How near the Enemy Unit must be for Crushing Grip, in 1/100 inch.
const crushing_grip_distance = 1200;
/// How near the hurt friend must be for Transfusion, in 1/100 inch.
const transfusion_distance = 400;
const transfusion_reduction = 2;

pub const adrenal_glands: Ability = .{ .kind = .passive };
pub const burrow: Ability = .{ .kind = .active, .check = burrowCheck, .resolve = burrowResolve };
pub const crushing_grip: Ability = .{
    .kind = .active,
    .check = crushingGripCheck,
    .resolve = crushingGripResolve,
};
pub const grooved_spines: Ability = .{ .kind = .passive };
pub const hydriodic_bile: Ability = .{ .kind = .passive };
pub const lie_in_wait: Ability = .{
    .kind = .active,
    .check = lieInWaitCheck,
    .resolve = lieInWaitResolve,
};
pub const nasty_surprise: Ability = .{
    .kind = .active,
    .check = nastySurpriseCheck,
    .resolve = nastySurpriseResolve,
};
pub const rapid_burrowing: Ability = .{
    .kind = .active,
    .check = rapidBurrowingCheck,
    .resolve = rapidBurrowingResolve,
};
pub const transfusion: Ability = .{
    .kind = .reaction,
    .triggers = &.{.damage_total},
    .eligible = transfusionEligible,
    .resolve = transfusionResolve,
};
pub const zerg_creep: Ability = .{ .kind = .passive };

fn burrowCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (aim.unengaged(reader, use)) |why| return why;
    return null;
}

fn burrowResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const unit = use.acting_unit.?;
    if (ctx.reader.hasStatus(unit, .burrowed)) return ctx.removeStatus(unit, .burrowed);
    try ctx.addStatus(unit, .burrowed);
}

fn lieInWaitCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (aim.unengaged(reader, use)) |why| return why;
    return burrowRefusal(reader, use.acting_unit.?);
}

fn lieInWaitResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addStatus(use.acting_unit.?, .burrowed);
}

fn nastySurpriseCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (!reader.hasTag(use.acting_unit.?, .ground)) return .target_illegal;
    return null;
}

fn nastySurpriseResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.removeStatus(use.acting_unit.?, .burrowed);
}

fn rapidBurrowingCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    const rule: aim.UnitRule = .{ .side = .friend, .measured = false };
    if (aim.oneUnitRefusal(reader, use, rule)) |why| return why;
    const friend = aim.namedUnit(use);
    if (!reader.onBattlefield(friend)) return .target_illegal;
    if (reader.profile(friend).faction != .zerg) return .target_illegal;
    return burrowRefusal(reader, friend);
}

fn rapidBurrowingResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try ctx.addStatus(use.targets[0].unit, .burrowed);
}

/// Why a card cannot give this Unit the Burrowed Status: it wants an Unengaged Ground Unit.
fn burrowRefusal(reader: *const Reader, unit: ids.UnitId) ?Rejection {
    if (!reader.hasTag(unit, .ground) or reader.engaged(unit)) return .target_illegal;
    // R-111: a Biological Structure cannot gain BURROWED, and that is all the card does.
    if (reserves.isBiologicalStructure(reader, unit)) return .target_illegal;
    return null;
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

/// Another friendly Biological Unit within 4" that the user sees, as Concussive Shells sees the
/// friend it is used for (FAQ).
fn transfusionEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const healer = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    const hurt = occasion.trigger.damage_total.unit;
    if (hurt == healer or reader.isEnemy(healer, hurt)) return false;
    if (!reader.hasTag(hurt, .biological)) return false;
    return reader.targetRefusal(occasion.owner, hurt, transfusion_distance, .{}) == null;
}

fn transfusionResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.reducePendingDamage(transfusion_reduction);
}
