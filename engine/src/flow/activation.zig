//! Whose turn it is within a Phase: activating a Unit, passing, ending an Activation.
//! Not written yet: every command is refused and no Unit may activate.

const ids = @import("../ids.zig");
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Rejection = @import("../rejection.zig").Rejection;

pub const ActivationResolution = struct {
    unit: ids.UnitId,
};

/// `step` sends it every command that names a Unit's Action or ability, at `activation` and at
/// `unit_turn`.
pub fn handleActivationCommand(
    exec: *Exec,
    player: ids.PlayerId,
    command: Command,
) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    _ = command;
    return .not_implemented;
}

pub fn handlePass(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    return .not_implemented;
}

pub fn handleEndActivation(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    return .not_implemented;
}

pub fn endActivation(exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    _ = exec;
    _ = unit;
}

pub fn unitMayActivate(view: *const GameView, unit: ids.UnitId) bool {
    _ = view;
    _ = unit;
    return false;
}

pub fn @"resume"(exec: *Exec, resolution: *ActivationResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}
