//! Returning a Unit from the battlefield to Reserves. Not written yet.

const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;

/// Nothing happens to a Unit that cannot be returned (R-111).
pub fn returnToReserves(_: *Ctx, _: ids.UnitId) Exec.Error!void {
    @panic("M3-X5b");
}
