//! What the cards print about how often an ability may be used, read from the data at compile
//! time so `apply` can record a use.

const std = @import("std");
const data = @import("data");

pub const AbilityLimits = struct {
    reaction: bool = false,
    once_per_game: bool = false,
};

pub fn of(id: data.AbilityId) AbilityLimits {
    return table[@backingInt(id)];
}

const id_count = @typeInfo(data.AbilityId).@"enum".field_names.len;

const table: [id_count]AbilityLimits = build: {
    @setEvalBranchQuota(1_000_000);
    var limits: [id_count]AbilityLimits = @splat(.{});
    for (data.units) |profile| {
        for (profile.abilities) |ability| note(&limits, ability);
        for (profile.upgrades) |upgrade| {
            if (upgrade.ability) |ability| note(&limits, ability);
        }
    }
    for (data.faction_cards) |card| for (card.abilities) |ability| note(&limits, ability);
    for (data.tactical_cards) |card| for (card.abilities) |ability| note(&limits, ability);
    for (data.creep_cards) |card| for (card.abilities) |ability| note(&limits, ability);
    break :build limits;
};

/// The cards write "Once per Game." first; there is no data field for it yet.
fn note(limits: *[id_count]AbilityLimits, ability: data.AbilityText) void {
    const entry = &limits[@backingInt(ability.id)];
    if (ability.kind == .reaction) entry.reaction = true;
    if (std.ascii.startsWithIgnoreCase(ability.text, "once per game")) entry.once_per_game = true;
}

test "limits come from the card text" {
    try std.testing.expect(of(.terran_tenacity).once_per_game);
    try std.testing.expect(of(.concussive_shells).reaction);
    try std.testing.expect(!of(.stimpack).once_per_game);
    try std.testing.expect(!of(.stimpack).reaction);
}
