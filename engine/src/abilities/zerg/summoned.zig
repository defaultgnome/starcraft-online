//! Abilities the Zerg Summoned Unit cards print (Roachling, Omega Worm): add one here. `todo`
//! marks an ability not written yet.

const abilities = @import("../../abilities.zig");
const Ability = @import("../../abilities.zig").Ability;
const Arrival = abilities.Arrival;
const Permit = abilities.Permit;
const Reader = @import("../reader.zig").Reader;

/// Combined Supply that may arrive through the Omega Worm each Round.
const worm_supply_per_round = 2;

// ponytail: the clause that returns a Unit to Reserves after a Move ending in contact with the
// Worm is not written (follow-up issue to file).
pub const omega_worm_network: Ability = .{ .kind = .passive, .arrive = networkArrive };
/// Its rules are `reserves.cannotBurrow`, asked wherever BURROWED is given.
pub const underdeveloped_claws: Ability = .{ .kind = .passive };

/// Zagara's Infested Drop, with 2 Supply; the Worm set this Round has none of it.
fn networkArrive(reader: *const Reader, arrival: Arrival) Permit {
    if (arrival.via != .entry_unit) return .{ .refused = .not_eligible_now };
    if (reader.setThisRound(arrival.via.entry_unit.unit)) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .supply_per_round_max = worm_supply_per_round } };
}
