//! How ability code changes a game: every method emits events. Append-only (ADR-0001): never
//! change what a method means.
//! It has no methods yet.

const data = @import("data");
const command = @import("../command.zig");
const ids = @import("../ids.zig");
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const Trigger = @import("../trigger.zig").Trigger;

pub const Ctx = struct {
    exec: *Exec,
    reader: Reader,
};

/// An ability waiting on a Decision it asked for.
pub const AbilityResolution = struct {
    player: ids.PlayerId,
    owner: command.AbilityOwner,
    ability: data.AbilityId,
    acting_unit: ?ids.UnitId,
    targets: []const command.Target,
    trigger: ?Trigger = null,
    /// Which of the ability's own steps comes next.
    stage: u8 = 0,
};
