//! What the cards print about how often an ability may be used, read from the data at compile
//! time so `apply` can record a use.

const std = @import("std");
const data = @import("data");
const content = @import("content.zig");
const RulesVersion = @import("rules_version.zig").RulesVersion;

pub const AbilityLimits = struct {
    reaction: bool = false,
    once_per_game: bool = false,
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
    return limits;
}

const once_per_game = "once per game";

/// The cards write "Once per Game." first; there is no data field for it yet.
fn note(limits: *[id_count]AbilityLimits, ability: data.AbilityText) void {
    const entry = &limits[@backingInt(ability.id)];
    if (ability.kind == .reaction) entry.reaction = true;
    // Only ever run at compile time, so this stops the build.
    if (misplacesOncePerGame(ability.text)) {
        @panic("\"Once per Game\" must come first: " ++ @tagName(ability.id));
    }
    if (std.ascii.startsWithIgnoreCase(ability.text, once_per_game)) entry.once_per_game = true;
}

fn misplacesOncePerGame(text: []const u8) bool {
    const at = std.ascii.findIgnoreCase(text, once_per_game) orelse return false;
    return at != 0;
}

test "a limit printed anywhere but first is caught" {
    try std.testing.expect(!misplacesOncePerGame("Once Per Game. Do it."));
    try std.testing.expect(!misplacesOncePerGame("Once per Round. Do it."));
    try std.testing.expect(misplacesOncePerGame("Do it. Once per game."));
}

test "limits come from the card text" {
    try std.testing.expect(of(.current, .terran_tenacity).once_per_game);
    try std.testing.expect(of(.current, .concussive_shells).reaction);
    try std.testing.expect(!of(.current, .stimpack).once_per_game);
    try std.testing.expect(!of(.current, .stimpack).reaction);
}
