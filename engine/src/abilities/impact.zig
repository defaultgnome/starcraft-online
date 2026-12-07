//! IMPACT, and a Charge an ability declares. Not written yet.

const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

/// A Charge that is not the Unit's Action (Lightning Dash).
pub const Charge = struct {
    unit: ids.UnitId,
    targets: []const ids.UnitId,
    /// May be declared while Engaged.
    ignore_engaged: bool = false,
    /// Whether it deals IMPACT Hits.
    impact: bool = true,
};

pub fn declareCharge(_: *Ctx, _: Charge) Exec.Error!?Rejection {
    @panic("M3-X3");
}
