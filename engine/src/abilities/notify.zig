//! Trigger dispatch: running the passives and Effects that listen for a Trigger, and what an
//! ability does to its Unit's turn. Not written yet.

const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;

/// "Instead of performing an action": the ability is the Unit's action (R-101).
pub fn consumeAction(_: *Ctx) Exec.Error!void {
    @panic("M3-X1");
}
