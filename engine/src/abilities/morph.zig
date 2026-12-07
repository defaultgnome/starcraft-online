//! MORPH: Models of one Unit become a Unit of another card. Not written yet.

const data = @import("data");
const command = @import("../command.zig");
const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

pub const Morph = struct {
    unit: ids.UnitId,
    /// The card of the new Unit.
    profile: data.UnitProfileId,
    /// The Models of `unit` it is made from.
    removed: []const ids.ModelIndex,
    /// Where the new Unit is set.
    at: command.LeaderPath,
};

pub fn morph(_: *Ctx, _: Morph) Exec.Error!?Rejection {
    @panic("M3-X7");
}
