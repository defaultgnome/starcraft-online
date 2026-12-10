//! Abilities the Tauren Marine Unit prints, a convention special: add one here.
//! MRRGLRLRL! is Devastating Charge under its own name (`abilities/impact.zig` reads it).

const abilities = @import("../../abilities.zig");
const aim = @import("../aim.zig");
const Ability = @import("../../abilities.zig").Ability;
const Ctx = @import("../ctx.zig").Ctx;
const Reader = @import("../reader.zig").Reader;
const Rejection = @import("../../rejection.zig").Rejection;

// Distances in 1/100 inch, as the card prints them.
const stage_dive_distance = 600;
const black_party_distance = 400;

const ride_tough = 2;

pub const black_party: Ability = .{
    .kind = .active,
    .check = aim.noTarget,
    .resolve = blackPartyResolve,
};
pub const power_of_the_horde: Ability = .{ .kind = .passive };
pub const ride_the_lightning: Ability = .{
    .kind = .reaction,
    .triggers = &.{.armour_roll},
    .eligible = rideEligible,
    .for_unit = aim.armourRollUnit,
    .resolve = rideResolve,
};
pub const stage_dive: Ability = .{
    .kind = .active,
    .open_aim = true,
    .takes_path = true,
    .path_rule = .{ .place = .{ .distance = stage_dive_distance } },
    .check = stageDiveCheck,
    .resolve = stageDiveResolve,
};

/// "Each Unit": friend and enemy alike, Structures and Decoys too (R-176: an area effect reaches
/// them). Only a Unit Power of the Horde protects (another Tauren Marine) is left out.
fn blackPartyResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const party = use.acting_unit.?;
    for (ctx.reader.view.units) |other| {
        if (other.id == party or !ctx.reader.onBattlefield(other.id)) continue;
        if (ctx.reader.protectedByHorde(other.id)) continue;
        if (!ctx.reader.unitWithin(party, other.id, black_party_distance)) continue;
        try ctx.markActivated(other.id);
    }
}

fn rideEligible(_: *const Reader, occasion: abilities.Occasion) bool {
    const own = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    return occasion.trigger.armour_roll.unit == own;
}

fn rideResolve(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    try ctx.attackModifiers(.{ .guard = .{ .tough = ride_tough } });
}

fn stageDiveCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    if (use.path == null) return .target_illegal;
    return null;
}

fn stageDiveResolve(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    const diver = use.acting_unit.?;
    try ctx.place(diver, use.path.?, stage_dive_distance, .{});
    if (ctx.reader.engaged(diver)) try ctx.impactEngaged(diver);
}
