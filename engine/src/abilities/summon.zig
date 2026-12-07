//! Summoned Units: SUMMON, and Units a card's text sets. Not written yet.

const data = @import("data");
const command = @import("../command.zig");
const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

/// What a card's text changes about setting a Unit. A field added here needs a default.
pub const Rule = struct {};

pub fn summon(
    _: *Ctx,
    _: data.UnitProfileId,
    _: ids.UnitId,
    _: command.LeaderPath,
) Exec.Error!?Rejection {
    @panic("M3-X7");
}

pub fn setUnit(
    _: *Ctx,
    _: data.UnitProfileId,
    _: command.LeaderPath,
    _: Rule,
) Exec.Error!?Rejection {
    @panic("M3-X7");
}
