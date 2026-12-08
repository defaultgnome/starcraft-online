//! Abilities that decide who acts: a forced next Activation and a Borrowed Action.

const std = @import("std");
const assert = std.debug.assert;
const activation = @import("../flow/activation.zig");
const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;

/// R-115: the Unit, named now, is Activated when the active Unit's Activation ends, if it still
/// may be then; a later call names another in its place.
pub fn forceNextActivation(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
    assert(ctx.exec.view().findUnit(unit) != null);
    try ctx.exec.emit(.{ .next_activation_set = .{ .unit = unit } });
}

/// What befalls a Unit once its Borrowed Action is over.
pub const After = struct {
    non_lethal: u16 = 0,
};

/// The Unit performs one action of the Phase without being activated (R-116).
pub fn borrowAction(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
    return borrowActionThen(ctx, unit, .{});
}

/// `borrowAction`, then what `after` says (Khassar de Templari: NON-LETHAL DAMAGE (3)). The
/// Unit Turn it opens sits on the active Unit's, which goes on once it is over.
pub fn borrowActionThen(ctx: *Ctx, unit: ids.UnitId, after: After) Exec.Error!void {
    try activation.borrow(ctx.exec, unit, .{
        .player = ctx.player,
        .ability = ctx.ability,
        .non_lethal = after.non_lethal,
    });
}

test {
    _ = @import("activation_order_test.zig");
}
