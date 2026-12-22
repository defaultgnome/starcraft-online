//! The Unit or card that prints an ability.

const std = @import("std");
const data = @import("data");
const command = @import("../command.zig");
const content = @import("../content.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const Unit = @import("../unit.zig").Unit;
const CardRef = @import("../player.zig").CardRef;
const RulesVersion = @import("../rules_version.zig").RulesVersion;

/// What `owner` prints for `ability`, or null: not `player`'s Unit or card, or it does not have
/// the ability. A Unit has its card's abilities and those of the upgrades it took.
pub fn printed(
    view: *const GameView,
    player: ids.PlayerId,
    owner: command.AbilityOwner,
    ability: data.AbilityId,
) ?data.AbilityText {
    const version = view.rules_version;
    switch (owner) {
        .unit => |id| {
            const unit = view.findUnit(id) orelse return null;
            if (unit.owner != player) return null;
            return onUnit(content.unitProfile(version, unit.profile), unit, ability);
        },
        .card => |index| {
            const cards = view.players[player].cards;
            if (index >= cards.len) return null;
            return find(cardAbilities(version, cards[index].card), ability);
        },
    }
}

/// What a Faction, Tactical, Creep or Virus Card prints.
pub fn cardAbilities(version: RulesVersion, card: CardRef) []const data.AbilityText {
    return switch (card) {
        .faction => |id| content.factionCard(version, id).abilities,
        .tactical => |id| content.tacticalCard(version, id).abilities,
        .creep => |id| content.creepCard(version, id).abilities,
        .virus => |id| content.virusCard(version, id).abilities,
    };
}

fn onUnit(
    profile: *const data.UnitProfile,
    unit: *const Unit,
    ability: data.AbilityId,
) ?data.AbilityText {
    if (find(profile.abilities, ability)) |text| return text;
    for (profile.upgrades) |upgrade| {
        const text = upgrade.ability orelse continue;
        if (text.id != ability) continue;
        if (std.mem.findScalar(data.UpgradeId, unit.upgrades, upgrade.id) != null) return text;
    }
    return null;
}

fn find(texts: []const data.AbilityText, ability: data.AbilityId) ?data.AbilityText {
    for (texts) |text| {
        if (text.id == ability) return text;
    }
    return null;
}

test "a Unit prints its card's abilities and those of the upgrades it took" {
    var units = [_]Unit{
        .{ .id = 1, .owner = 0, .profile = .marauder, .deployed = false, .models = &.{} },
    };
    const view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .assault,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &units,
        .decisions = &.{},
    };
    const owner: command.AbilityOwner = .{ .unit = 1 };
    const profile = content.unitProfile(.current, .marauder);
    for (profile.upgrades) |upgrade| {
        const granted = upgrade.ability orelse continue;
        units[0].upgrades = &.{};
        try std.testing.expectEqual(null, printed(&view, 0, owner, granted.id));
        units[0].upgrades = &.{upgrade.id};
        try std.testing.expectEqual(granted.id, printed(&view, 0, owner, granted.id).?.id);
        try std.testing.expectEqual(null, printed(&view, 1, owner, granted.id));
    }
    try std.testing.expect(printed(&view, 0, owner, .concussive_shells) != null);
    try std.testing.expectEqual(null, printed(&view, 0, owner, .coordinated_strike));
}

test "a card prints its own abilities, by its index among the player's cards" {
    var view: GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .assault,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
        .decisions = &.{},
    };
    const card = content.factionCard(.current, @fromBackingInt(@intCast(0)));
    view.players[1].cards = &.{.{ .card = .{ .faction = card.id } }};
    const first = card.abilities[0].id;
    try std.testing.expectEqual(first, printed(&view, 1, .{ .card = 0 }, first).?.id);
    try std.testing.expectEqual(null, printed(&view, 1, .{ .card = 1 }, first));
    try std.testing.expectEqual(null, printed(&view, 0, .{ .card = 0 }, first));
}
