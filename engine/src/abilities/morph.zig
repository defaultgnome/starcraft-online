//! MORPH (Name) X: one Model of another card is set in Base-to-Base contact with the active Unit
//! and forms a new Unit, then X of the active Unit's Models leave the battlefield. The new Unit
//! is new to the game, as a Summoned Unit is (`summon.zig`), but scores as any other Unit (FAQ,
//! `Unit.morphed`). It cannot activate for the rest of the Round.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const casualties = @import("../attack/casualties.zig");
const command = @import("../command.zig");
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const expiry = @import("expiry.zig");
const ids = @import("../ids.zig");
const summon = @import("summon.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;
const Unit = @import("../unit.zig").Unit;
const limits = geometry.limits;

/// What the Effect barring a MORPHED Unit's Activations for the Round holds: no ability stores
/// these in an Effect of its own.
const barred_values: [2]u32 = @splat(std.math.maxInt(u32));

/// The new Model cannot be set within this of any Enemy Unit, in 1/100 inch.
const enemy_distance = 100;

pub const Morph = struct {
    unit: ids.UnitId,
    /// The card of the new Unit.
    profile: data.UnitProfileId,
    /// The Models of `unit` it is made from.
    removed: []const ids.ModelIndex,
    /// Where the new Unit is set.
    at: command.LeaderPath,
};

/// The player needs the Available Supply for the new Unit as the game stands, the removed Models
/// still counted (R-160). Removing them reduces Supply, which the opponent scores (FAQ), but
/// destroys nothing, so no Reaction hears of it (R-160). A refused MORPH emits nothing
/// (`Ctx.rejected`).
pub fn morph(ctx: *Ctx, morphed: Morph) Exec.Error!?Rejection {
    const view = ctx.exec.view();
    const found = view.findUnit(morphed.unit) orelse return refuse(ctx, .unit_not_found);
    if (found.owner != ctx.player) return refuse(ctx, .unit_not_yours);
    if (!found.onBattlefield()) return refuse(ctx, .unit_in_reserves);
    if (!removable(found, morphed.removed)) return refuse(ctx, .target_illegal);
    var unit = summon.newUnit(view, found.owner, morphed.profile, 1, null);
    // Not a Summoned Unit: it scores as any other (FAQ).
    unit.summoned_by = null;
    unit.morphed = true;
    if (summon.contactProblem(ctx.exec, unit, found, morphed.at)) |why| return refuse(ctx, why);
    // MORPH says "any Enemy Unit". The Engagement end rule below passes over one whose Flying
    // state differs, so the distance is measured here too.
    const card = content.unitProfile(view.rules_version, morphed.profile);
    const circle: geometry.Circle = .{ .centre = morphed.at.to, .radius = summon.radiusOf(card) };
    if (summon.enemyNear(view, found.owner, circle, enemy_distance)) {
        return refuse(ctx, .end_illegal);
    }
    // R-160
    if (try summon.bringIn(ctx, unit, morphed.at, .out_of_engagement)) |why| return why;
    try expiry.addEffect(ctx.exec, unit.id, .{
        .source = ctx.ability,
        .from_unit = unit.id,
        .kind = .{ .ability_defined = barred_values },
    });
    // R-160: `instant`, as no Reaction hears of Models leaving that nothing destroyed.
    try casualties.destroy(ctx.exec, morphed.unit, morphed.removed, true);
    return null;
}

/// Whether a MORPH this Round bars the Unit from activating.
pub fn barred(unit: *const Unit) bool {
    for (unit.effects) |held| {
        if (held.kind != .ability_defined) continue;
        if (std.mem.eql(u32, &held.kind.ability_defined, &barred_values)) return true;
    }
    return false;
}

/// Some of the Unit's Models, each named once.
fn removable(unit: *const Unit, removed: []const ids.ModelIndex) bool {
    if (removed.len == 0 or removed.len > unit.models.len) return false;
    comptime assert(limits.unit_model_count_max <= 64);
    var named: u64 = 0;
    for (removed) |model| {
        if (model >= unit.models.len) return false;
        const bit = @as(u64, 1) << @intCast(model);
        if (named & bit != 0) return false;
        named |= bit;
    }
    return true;
}

fn refuse(ctx: *Ctx, why: Rejection) ?Rejection {
    ctx.rejected = why;
    return why;
}
