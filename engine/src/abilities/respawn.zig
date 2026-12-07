//! RESPAWN: returning destroyed Models to their Unit. Not written yet.

const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;

/// Up to `count` Models return.
pub fn respawn(_: *Ctx, _: ids.UnitId, _: u8) Exec.Error!void {
    @panic("M3-X5b");
}
