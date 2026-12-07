//! The Close Combat Attack Action, with Close Ranks (rules 8.8).
//! Not written yet: every attack is refused.

const ids = @import("../ids.zig");
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

pub const CloseCombatResolution = struct {
    unit: ids.UnitId,
};

pub fn attack(exec: *Exec, command: Command.Attack) Exec.Error!?Rejection {
    _ = exec;
    _ = command;
    return .not_implemented;
}

pub fn @"resume"(exec: *Exec, resolution: *CloseCombatResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}
