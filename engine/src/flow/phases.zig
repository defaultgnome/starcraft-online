//! Moving the game from Phase to Phase and Round to Round (rules 8.1).

const ids = @import("../ids.zig");
const Exec = @import("../exec.zig").Exec;
const Phase = @import("../phase.zig").Phase;
const Rejection = @import("../rejection.zig").Rejection;

/// Moves the flow on if nothing more is asked of a player. True if it did anything, so `step`
/// asks again.
pub fn advance(exec: *Exec) Exec.Error!bool {
    _ = exec;
    return false;
}

pub fn startRound(exec: *Exec) Exec.Error!void {
    _ = exec;
}

pub fn startPhase(exec: *Exec, phase: Phase) Exec.Error!void {
    _ = exec;
    _ = phase;
}

/// Who activates first, and the order of Start of Round effects.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    _ = option;
    return .not_implemented;
}
