//! What the pending Decision resolves to when its clock runs out (ADR-0013).
//! Not written yet: every timeout is refused.

const ids = @import("../ids.zig");
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

pub fn handleTimeout(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    return .not_implemented;
}
