//! Abilities the Zerg Summoned Unit cards print (Roachling, Omega Worm): add one here. `todo`
//! marks an ability not written yet.

const abilities = @import("../../abilities.zig");
const reserves = @import("../reserves.zig");
const summon = @import("../summon.zig");
const Ctx = @import("../ctx.zig").Ctx;
const Ability = @import("../../abilities.zig").Ability;
const Arrival = abilities.Arrival;
const Permit = abilities.Permit;
const reader_file = @import("../reader.zig");
const Reader = reader_file.Reader;

/// Combined Supply that may arrive through the Omega Worm each Round.
const worm_supply_per_round = 2;

/// The return to Reserves after a Move, Run or Disengage ending in contact (8.5.5), and the arrival
/// through it.
pub const omega_worm_network: Ability = .{
    .kind = .passive,
    .arrive = networkArrive,
    .triggers = &.{.move_ended},
    .eligible = networkReturnEligible,
    .on = networkReturnOn,
};
/// Its rules are `reserves.cannotBurrow`, asked wherever BURROWED is given.
pub const underdeveloped_claws: Ability = .{ .kind = .passive };

/// Zagara's Infested Drop, with 2 Supply; the Worm set this Round has none of it.
fn networkArrive(reader: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .entry_unit) return .{ .refused = .not_eligible_now };
    if (reader.setThisRound(arrival.via.entry_unit.unit)) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .supply_per_round_max = worm_supply_per_round } };
}

/// "If a Friendly Leading model finishes a Move, Disengage, or Run action in base-to-base contact
/// with the Omega Worm": moves an ability makes count, as for Creep Removal. Not the Worm set this
/// Round (R-175).
fn networkReturnEligible(reader: *const Reader, occasion: abilities.Occasion) bool {
    const worm = switch (occasion.owner) {
        .unit => |id| id,
        .card => return false,
    };
    const moved = occasion.trigger.move_ended;
    switch (moved.action) {
        .move, .run, .disengage => {},
        else => return false,
    }
    const leader = moved.leader orelse return false;
    if (moved.unit == worm or reader.owner(moved.unit) != occasion.player) return false;
    if (!reader.onBattlefield(worm) or reader.setThisRound(worm)) return false;
    if (!reader.onBattlefield(moved.unit) or reserves.isBiologicalStructure(reader, moved.unit)) {
        return false;
    }
    const lead = reader.unit(moved.unit).models[leader];
    return summon.touchesAny(reader.unit(worm), reader_file.circleOf(lead));
}

/// "May": by default the Unit stays.
fn networkReturnOn(ctx: *Ctx, occasion: abilities.Occasion) Ctx.Error!void {
    try ctx.choose(.{
        .player = occasion.player,
        .option_count = 2,
        .default = 0,
        .names = .stay_or_return,
    }, networkReturn);
}

fn networkReturn(ctx: *Ctx, waiting: Ctx.Waiting, option: u8) Ctx.Error!void {
    if (option == 0) return;
    try ctx.returnToReserves(waiting.trigger.?.move_ended.unit);
}
