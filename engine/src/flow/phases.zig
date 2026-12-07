//! Moving the game from Phase to Phase and Round to Round (rules 8.1).
//! Not written yet: the game never moves on.

const ids = @import("../ids.zig");
const Exec = @import("../exec.zig").Exec;
const Phase = @import("../phase.zig").Phase;
const Rejection = @import("../rejection.zig").Rejection;

/// Returns false: nothing moves. `step` asks again for as long as it returns true.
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

/// `step` sends it the first activation and Start of Round order Choices.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    _ = option;
    return .not_implemented;
}
