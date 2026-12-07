//! Abilities that decide who acts: a forced next Activation and a Borrowed Action. Not written
//! yet.

const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;

pub fn forceNextActivation(_: *Ctx, _: ids.UnitId) Exec.Error!void {
    @panic("M3-X7");
}

/// The Unit performs one action of the Phase without being activated (R-116).
pub fn borrowAction(_: *Ctx, _: ids.UnitId) Exec.Error!void {
    @panic("M3-X7");
}
