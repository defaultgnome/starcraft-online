//! Abilities the Terran Summoned Unit cards print (Auto-Turret, Holo Decoy, Point Defense Drone,
//! Sabotage Drone): add one here. `todo` marks an ability not written yet.

const Ability = @import("../../abilities.zig").Ability;

pub const decoy: Ability = .{ .kind = .passive };
pub const gliding = Ability.todo(.passive);
pub const have_a_nice_day = Ability.todo(.passive);
pub const lethal_hologram = Ability.todo(.passive);
pub const overwatch = Ability.todo(.reaction);
pub const point_defense_laser = Ability.todo(.passive);
pub const surprise = Ability.todo(.passive);
pub const timed_life = Ability.todo(.passive);
