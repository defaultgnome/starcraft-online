//! What the cards print about how often an ability may be used, read from the data at compile
//! time so `apply` can record a use.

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
    return limits;
}

const once_per_game = "once per game";
const repeatable = "repeatable";

/// The cards write "Once per Game." and "REPEATABLE." first; there are no data fields for them
/// yet.
fn note(limits: *[id_count]AbilityLimits, ability: data.AbilityText) void {
    const entry = &limits[@backingInt(ability.id)];
    if (ability.kind == .reaction) entry.reaction = true;
    // Only ever run at compile time, so this stops the build.
    if (misplaces(ability.text, once_per_game)) {
        @panic("\"Once per Game\" must come first: " ++ @tagName(ability.id));
    }
    if (misplaces(ability.text, repeatable)) {
        @panic("\"REPEATABLE\" must come first: " ++ @tagName(ability.id));
    }
    if (std.ascii.startsWithIgnoreCase(ability.text, once_per_game)) entry.once_per_game = true;
    if (std.ascii.startsWithIgnoreCase(ability.text, repeatable)) entry.repeatable = true;
}

fn misplaces(text: []const u8, limit: []const u8) bool {
    const at = std.ascii.findIgnoreCase(text, limit) orelse return false;
    return at != 0;
}

test "a limit printed anywhere but first is caught" {
    try std.testing.expect(!misplaces("Once Per Game. Do it.", once_per_game));
    try std.testing.expect(!misplaces("Once per Round. Do it.", once_per_game));
    try std.testing.expect(misplaces("Do it. Once per game.", once_per_game));
    try std.testing.expect(!misplaces("REPEATABLE. Do it.", repeatable));
    try std.testing.expect(misplaces("Do it. REPEATABLE.", repeatable));
}

test "limits come from the card text" {
    try std.testing.expect(of(.current, .terran_tenacity).once_per_game);
    try std.testing.expect(of(.current, .concussive_shells).reaction);
    try std.testing.expect(!of(.current, .stimpack).once_per_game);
    try std.testing.expect(!of(.current, .stimpack).reaction);
    try std.testing.expect(of(.current, .orders).repeatable);
    try std.testing.expect(!of(.current, .stimpack).repeatable);
}
