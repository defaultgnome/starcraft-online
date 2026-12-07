//! What abilities do to cards. Not written yet.

const ids = @import("../ids.zig");
const CardIndex = @import("../player.zig").CardIndex;
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

/// Readies an Exhausted card of `player`'s.
pub fn readyCard(_: *Ctx, _: ids.PlayerId, _: CardIndex) Exec.Error!?Rejection {
    @panic("M3-X8");
}
