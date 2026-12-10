//! Effects an ability leaves, on its own active Unit or on the Unit it names, shared by the ability
//! files of more than one Faction.

const abilities = @import("../abilities.zig");
const ids = @import("../ids.zig");
const Ctx = @import("ctx.zig").Ctx;
const Effect = @import("../effect.zig").Effect;

/// Until the End of the Round, on the active Unit, sourced by the ability used.
pub fn grant(ctx: *Ctx, use: abilities.Use, kind: Effect.Kind) Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{ .source = use.ability, .kind = kind });
}

/// An Effect on `carrier` that the source's `answer` reads, naming the active Unit as its maker.
pub fn leave(ctx: *Ctx, use: abilities.Use, carrier: ids.UnitId) Ctx.Error!void {
    try ctx.addEffect(carrier, .{
        .source = use.ability,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    });
}

/// An Effect on the active Unit that the source's `answer` reads until the End of the Round.
pub fn rememberOnSelf(ctx: *Ctx, use: abilities.Use) Ctx.Error!void {
    try grant(ctx, use, .{ .ability_defined = .{ 0, 0 } });
}
