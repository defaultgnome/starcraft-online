//! Zerg abilities, batch Z1, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const Ability = @import("../../abilities.zig").Ability;

pub const adrenal_glands: Ability = .{ .kind = .passive };
pub const burrow = Ability.todo(.active);
pub const crushing_grip = Ability.todo(.active);
pub const grooved_spines: Ability = .{ .kind = .passive };
pub const hydriodic_bile: Ability = .{ .kind = .passive };
pub const lie_in_wait = Ability.todo(.active);
pub const nasty_surprise = Ability.todo(.active);
pub const rapid_burrowing = Ability.todo(.active);
pub const transfusion = Ability.todo(.reaction);
pub const zerg_creep: Ability = .{ .kind = .passive };
