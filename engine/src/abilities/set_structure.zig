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

/// "If there is no Friendly `profile` on the battlefield", set "anywhere on the GROUND LEVEL".
pub fn check(reader: *const Reader, use: abilities.Use, profile: data.UnitProfileId) ?Rejection {
    if (aim.noTarget(reader, use)) |why| return why;
    const path = use.path orelse return .target_illegal;
    if (reader.hasUnitOf(use.player, profile)) return .target_illegal;
    const card = content.unitProfile(reader.view.rules_version, profile);
    const base: geometry.Circle = .{ .centre = path.to, .radius = base_size.radiusOf(card) };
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
    try ctx.setUnit(profile, use.path.?, .{ .enemy_distance_more_than = enemy_distance });
    const set = ctx.reader.view.units[ctx.reader.view.units.len - 1].id;
    try ctx.addEffect(set, .{
        .source = source,
        .from_unit = use.acting_unit,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_round,
    });
}
