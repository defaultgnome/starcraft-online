//! The Actions a Mission adds: Sabotage and Gather.
//! Not written yet: every one is refused.

const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

pub fn handle(exec: *Exec, action: Command.MissionAction) Exec.Error!?Rejection {
    _ = exec;
    _ = action;
    return .not_implemented;
}
