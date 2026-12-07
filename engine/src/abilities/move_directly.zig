//! A move Directly Towards or Away From something (rules 4.5), on a path the engine computes.
//! Not written yet.

const command = @import("../command.zig");
const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;

pub const Move = struct {
    unit: ids.UnitId,
    /// What it moves towards or away from.
    target: command.Target,
    direction: Direction,
    /// In 1/100 inch.
    distance: i32,

    pub const Direction = enum { towards, away };
};

pub fn moveDirectly(_: *Ctx, _: Move) Exec.Error!void {
    @panic("M3-X4");
}
