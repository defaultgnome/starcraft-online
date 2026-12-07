//! The `ability_input` Decision: an ability waiting for targets or a position. Nothing pushes
//! one yet, so an answer is refused and a timeout only removes it.

const ids = @import("../ids.zig");
const Command = @import("../command.zig").Command;
const Ctx = @import("ctx.zig").Ctx;
const Decision = @import("../decision.zig").Decision;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

/// What an ability asks for.
pub const Input = struct {
    player: ids.PlayerId,
    kind: Decision.InputKind,
    /// Which of the ability's own steps the answer continues.
    stage: u8 = 0,
};

pub fn ask(_: *Ctx, _: Input) Exec.Error!void {
    @panic("M3-X1");
}

pub fn handleInput(
    _: *Exec,
    _: ids.PlayerId,
    _: Command.AbilityInput,
) Exec.Error!?Rejection {
    return .not_implemented;
}

/// The clock declines.
pub fn handleTimeout(exec: *Exec) Exec.Error!?Rejection {
    try exec.popDecision();
    return null;
}
