//! What the cards print about how often an ability may be used (`AbilityText.frequency`), read
//! from the data at compile time so `apply` can record a use.

const std = @import("std");
const data = @import("data");
const content = @import("content.zig");
const RulesVersion = @import("rules_version.zig").RulesVersion;

pub const AbilityLimits = struct {
    reaction: bool = false,
    once_per_game: bool = false,
    repeatable: bool = false,
};

pub fn of(version: RulesVersion, id: data.AbilityId) AbilityLimits {
    return switch (version) {
        inline else => |running| table(running)[@backingInt(id)],
    };
}

const id_count = @typeInfo(data.AbilityId).@"enum".field_names.len;

fn table(comptime version: RulesVersion) *const [id_count]AbilityLimits {
    const built = comptime build(version);
    return &built;
}

fn build(version: RulesVersion) [id_count]AbilityLimits {
    @setEvalBranchQuota(1_000_000);
    const cards = content.tables(version);
    var limits: [id_count]AbilityLimits = @splat(.{});
    for (cards.units) |profile| {
        for (profile.abilities) |ability| note(&limits, ability);
        for (profile.upgrades) |upgrade| {
            if (upgrade.ability) |ability| note(&limits, ability);
        }
    }
    for (cards.faction_cards) |card| for (card.abilities) |ability| note(&limits, ability);
    for (cards.tactical_cards) |card| for (card.abilities) |ability| note(&limits, ability);
    for (cards.creep_cards) |card| for (card.abilities) |ability| note(&limits, ability);
    for (cards.virus_cards) |card| for (card.abilities) |ability| note(&limits, ability);
    return limits;
}

fn note(limits: *[id_count]AbilityLimits, ability: data.AbilityText) void {
    const entry = &limits[@backingInt(ability.id)];
    if (ability.kind == .reaction) entry.reaction = true;
    if (ability.frequency == .once_per_game) entry.once_per_game = true;
    if (ability.frequency == .repeatable) entry.repeatable = true;
}

test "limits come from the card text" {
    try std.testing.expect(of(.current, .terran_tenacity).once_per_game);
    try std.testing.expect(of(.current, .concussive_shells).reaction);
    try std.testing.expect(!of(.current, .stimpack).once_per_game);
    try std.testing.expect(!of(.current, .stimpack).reaction);
    try std.testing.expect(of(.current, .orders).repeatable);
    try std.testing.expect(!of(.current, .stimpack).repeatable);
}
