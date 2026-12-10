//! Abilities the Zerg Summoned Unit cards print (Roachling, Omega Worm): add one here. `todo`
//! marks an ability not written yet.

const Ability = @import("../../abilities.zig").Ability;

pub const omega_worm_network = Ability.todo(.passive);
/// Its rules are `reserves.cannotBurrow`, asked wherever BURROWED is given.
pub const underdeveloped_claws: Ability = .{ .kind = .passive };
