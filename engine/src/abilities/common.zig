//! Abilities that cards of more than one Faction name, one declaration per `AbilityId`.
//! `todo` marks an ability not written yet.

const Ability = @import("../abilities.zig").Ability;

pub const commander = Ability.todo(.passive);
pub const detection = Ability.todo(.passive);
/// IMPACT (X) Y: the Charge resolves it (`impact.zig`), reading X and Y from this text.
pub const devastating_charge: Ability = .{ .kind = .passive };
pub const indomitable = Ability.todo(.passive);
pub const restoration = Ability.todo(.reaction);
pub const squadron = Ability.todo(.passive);
