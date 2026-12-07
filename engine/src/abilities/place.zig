//! Setting a Unit somewhere without a path: PLACE (X), and being set at a token. Not written
//! yet.

const command = @import("../command.zig");
const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

/// What a card's text changes about an ordinary PLACE. A field added here needs a default.
pub const Rule = struct {};

pub fn place(
    _: *Ctx,
    _: ids.UnitId,
    _: command.LeaderPath,
    _: i32,
    _: Rule,
) Exec.Error!?Rejection {
    @panic("M3-X5b");
}

pub fn setAtToken(_: *Ctx, _: ids.UnitId, _: u16) Exec.Error!?Rejection {
    @panic("M3-X5b");
}
