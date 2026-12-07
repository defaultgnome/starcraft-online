//! The Charge Action: declare, then the move once the Charge Roll Distance is known.
//! Not written yet: every command is refused.

const ids = @import("../ids.zig");
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

pub const ChargeResolution = struct {
    unit: ids.UnitId,
    targets: []const ids.UnitId,
    leader: ids.ModelIndex,
};

pub fn declare(exec: *Exec, declared: Command.DeclareCharge) Exec.Error!?Rejection {
    _ = exec;
    _ = declared;
    return .not_implemented;
}

pub fn move(exec: *Exec, charge_move: Command.ChargeMove) Exec.Error!?Rejection {
    _ = exec;
    _ = charge_move;
    return .not_implemented;
}

pub fn @"resume"(exec: *Exec, resolution: *ChargeResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}

/// A timeout at `charge_move`: the engine's own end of the Charge.
pub fn moveDefault(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    return .not_implemented;
}
