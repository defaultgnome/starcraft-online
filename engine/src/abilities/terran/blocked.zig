//! Terran abilities not written yet because no Unit profile exists for what they set: add a Terran
//! `todo` here and move it out when its profile lands. `todo` marks an ability not written yet.

const Ability = @import("../../abilities.zig").Ability;

// Blocked (#22, D12): no Unit profile for the Auto-Turret it sets.
pub const deploy_auto_turret = Ability.todo(.active);
// Blocked (#22, D12): no Unit profile for the Auto-Turret, whose Gauss Cannon it changes.
pub const explosive_shrapnel_shells = Ability.todo(.passive);
// Blocked (#22, D12): no Unit profile for the Sabotage Drone it sets.
pub const griffin_support = Ability.todo(.active);
// Blocked (#22, D12): no Unit profile for the Holo Decoy it SUMMONs.
pub const holo_decoy = Ability.todo(.active);
// Blocked (#22, D12): no Unit profile for the Point Defence Drone it sets.
pub const rapid_ingress = Ability.todo(.active);
