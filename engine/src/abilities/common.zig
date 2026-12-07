//! Abilities that cards of more than one Faction name, one declaration per `AbilityId`.
//! Every resolve is a stub with no effect yet.

const Ability = @import("../abilities.zig").Ability;

pub const commander: Ability = .{ .kind = .passive, .resolve = stub };
pub const detection: Ability = .{ .kind = .passive, .resolve = stub };
pub const devastating_charge: Ability = .{ .kind = .passive, .resolve = stub };
pub const indomitable: Ability = .{ .kind = .passive, .resolve = stub };
pub const restoration: Ability = .{ .kind = .reaction, .resolve = stub };
pub const squadron: Ability = .{ .kind = .passive, .resolve = stub };

fn stub() void {}
