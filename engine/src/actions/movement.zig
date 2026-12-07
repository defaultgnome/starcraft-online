//! The Actions that move a Unit, and Hold (rules 8.4 and 8.5).
//! Not written yet: every one is refused.

const ids = @import("../ids.zig");
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

pub fn deploy(exec: *Exec, unit: ids.UnitId, path: Command.UnitPath) Exec.Error!?Rejection {
    return notYet(exec, unit, path);
}

pub fn move(exec: *Exec, unit: ids.UnitId, path: Command.UnitPath) Exec.Error!?Rejection {
    return notYet(exec, unit, path);
}

pub fn disengage(exec: *Exec, unit: ids.UnitId, path: Command.UnitPath) Exec.Error!?Rejection {
    return notYet(exec, unit, path);
}

pub fn run(exec: *Exec, unit: ids.UnitId, path: Command.UnitPath) Exec.Error!?Rejection {
    return notYet(exec, unit, path);
}

/// 8.5.1: the Unit does nothing.
pub fn hold(exec: *Exec, unit: ids.UnitId) Exec.Error!?Rejection {
    _ = exec;
    _ = unit;
    return null;
}

fn notYet(exec: *Exec, unit: ids.UnitId, path: Command.UnitPath) ?Rejection {
    _ = exec;
    _ = unit;
    _ = path;
    return .not_implemented;
}
