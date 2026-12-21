//! A faction card that sets a Structure Summoned Unit (Pylon, Omega Worm): the same text twice.

const abilities = @import("../abilities.zig");
const aim = @import("aim.zig");
const base_size = @import("../base_size.zig");
const content = @import("../content.zig");
const data = @import("data");
const geometry = @import("../geometry.zig");
const reader_file = @import("reader.zig");
const Ctx = @import("ctx.zig").Ctx;
const Reader = reader_file.Reader;
const Rejection = @import("../rejection.zig").Rejection;

/// "More than 10\" away from any Enemy model", in 1/100 inch.
const enemy_distance = 1000;

/// What the Units this sets keep from the enemy.
pub const rule: Ctx.SetRule = .{ .enemy_distance_more_than = enemy_distance };

/// The player's `profile` is on the battlefield already, so no path sets one.
pub fn standing(
    reader: *const Reader,
    use: abilities.Use,
    profile: data.UnitProfileId,
) ?Rejection {
    return if (reader.hasUnitOf(use.player, profile)) .target_illegal else null;
}

/// "If there is no Friendly `profile` on the battlefield", set "anywhere on the GROUND LEVEL".
pub fn check(reader: *const Reader, use: abilities.Use, profile: data.UnitProfileId) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    const path = use.path orelse return .target_illegal;
    if (standing(reader, use, profile)) |why| return why;
    const card = content.unitProfile(reader.view.rules_version, profile);
    const base = base_size.baseOf(card).at(path.to, 0);
    return if (reader.groundLevel(base)) null else .end_illegal;
}

/// "This Round, the Unit is not eligible to use its Special Abilities (excluding Structure)":
/// an Effect of the card's ability that ends with the Round (`Reader.setThisRound`).
pub fn resolve(
    ctx: *Ctx,
    use: abilities.Use,
    profile: data.UnitProfileId,
    source: data.AbilityId,
) Ctx.Error!void {
    try ctx.setUnit(profile, use.path.?, rule);
    const set = ctx.reader.view.units[ctx.reader.view.units.len - 1].id;
    try ctx.addEffect(set, .{
        .source = source,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_round,
    });
}
