//! Terran abilities, one declaration per `AbilityId` that Terran cards name.

const Ability = @import("../abilities.zig").Ability;

pub const stimpack: Ability = .{ .kind = .active, .resolve = resolveStimpack };
pub const concussive_shells: Ability = .{ .kind = .reaction, .resolve = resolveConcussiveShells };

/// Stub: no effect yet.
fn resolveStimpack() void {}

/// Stub: no effect yet.
fn resolveConcussiveShells() void {}
