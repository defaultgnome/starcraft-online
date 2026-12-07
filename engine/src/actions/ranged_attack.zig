//! The Ranged Attack Action, one Batch per command (rules 8.7).
//! Not written yet: every Batch is refused.

const ids = @import("../ids.zig");
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

pub const RangedAttackResolution = struct {
    unit: ids.UnitId,
};

pub fn batch(exec: *Exec, attack: Command.Attack) Exec.Error!?Rejection {
    _ = exec;
    _ = attack;
    return .not_implemented;
}

pub fn @"resume"(exec: *Exec, resolution: *RangedAttackResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}
