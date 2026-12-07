//! Zerg abilities, batch Z3, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const Ability = @import("../../abilities.zig").Ability;

/// `costs.zig` removes the Model and takes the BM off.
pub const consume: Ability = .{ .kind = .passive };
pub const creep_removal = Ability.todo(.passive);
pub const creep_speed = Ability.todo(.passive);
pub const creep_spread = Ability.todo(.active);
pub const domineering_presence = Ability.todo(.active);
pub const excrete_creep = Ability.todo(.active);
pub const glial_reconstitution = Ability.todo(.active);
pub const living_glob_of_tissue = Ability.todo(.passive);
pub const lurking = Ability.todo(.passive);
pub const psionic_link = Ability.todo(.passive);
pub const reactive_tissue = Ability.todo(.passive);
pub const source_of_creep = Ability.todo(.passive);
pub const spawn_creep_tumor = Ability.todo(.active);
pub const speed_on_creep = Ability.todo(.passive);
pub const wild_mutation = Ability.todo(.active);
