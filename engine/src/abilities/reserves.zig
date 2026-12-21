//! Returning a Unit from the battlefield to Reserves (rules 8.5.5): it keeps its Damage,
//! Effects and Activation, drops a carried Artefact (R-110) and leaves SIEGE MODE (Part 11).
//! The tokens it made go, unless STAY IN PLAY.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const artefact_hunt = @import("../missions/artefact_hunt.zig");
const ids = @import("../ids.zig");
const statuses = @import("../statuses.zig");
const tokens = @import("tokens.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;

/// Nothing happens to a Unit that cannot be returned (R-111), or is not on the battlefield.
pub fn returnToReserves(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
    const found = ctx.exec.view().findUnit(unit) orelse return;
    if (!found.onBattlefield() or isBiologicalStructure(&ctx.reader, unit)) return;
    // Fetid Touch.
    if (ctx.reader.virusBars(unit, .fetid_touch)) return;
    assert(found.models.len > 0);
    try artefact_hunt.drop(ctx.exec, unit, found.models[0].position);
    try statuses.remove(ctx.exec, unit, .siege_mode);
    try ctx.exec.emit(.{ .unit_returned_to_reserves = .{ .unit = unit } });
    const back = ctx.exec.view().findUnit(unit).?;
    assert(!back.onBattlefield());
    assert(back.carrying_marker == null);
    // Each event replaces the slice; the one walked stays as it was.
    for (ctx.exec.view().tokens) |token| {
        if (token.from_unit != unit or token.stay_in_play) continue;
        try tokens.remove(ctx.exec, token);
    }
}

/// R-111, Underdeveloped Claws and ASHES OF THE UED: the Unit cannot gain BURROWED.
pub fn cannotBurrow(reader: *const Reader, unit: ids.UnitId) bool {
    return isBiologicalStructure(reader, unit) or
        reader.printsAbility(unit, .underdeveloped_claws) or
        reader.infestedByAshes(unit);
}

/// R-111: such a Unit cannot gain BURROWED or be returned to Reserves.
pub fn isBiologicalStructure(reader: *const Reader, unit: ids.UnitId) bool {
    for (reader.profile(unit).abilities) |printed| {
        if (printed.id == data.AbilityId.biological_structure) return true;
    }
    return false;
}
