//! Which abilities may be used now.
//! Reacting is not written yet: `step` refuses it, so no Reaction is listed.

const std = @import("std");
const data = @import("data");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const AbilityOwner = @import("../command.zig").AbilityOwner;
const GameView = @import("../game_view.zig").GameView;
const Trigger = @import("../trigger.zig").Trigger;
const scene = @import("scene.zig");
const abilities = @import("../abilities.zig");
const availability = @import("../abilities/availability.zig");
const content = @import("../content.zig");
const payment = @import("../abilities/payment.zig");

/// An ability and the Unit or card that prints it.
pub const AbilityOption = struct {
    owner: AbilityOwner,
    ability: data.AbilityId,
};

pub const Error = scene.Error || error{PlayerOutOfRange};

/// The Active Abilities `unit` could use in this Phase: written, not used up and affordable.
/// Targets and whose turn it is are not looked at. A Unit in Reserves has none.
pub fn usableAbilities(
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
) Error![]const AbilityOption {
    _ = try scene.load(arena, view);
    const acting = view.findUnit(unit) orelse return error.UnknownUnit;
    if (acting.owner >= ids.player_count) return error.PlayerOutOfRange;
    var found: std.ArrayList(AbilityOption) = .empty;
    const profile = content.unitProfile(view.rules_version, acting.profile);
    const own: AbilityOwner = .{ .unit = unit };
    for (profile.abilities) |text| try offer(arena, view, unit, own, text.id, &found);
    for (profile.upgrades) |upgrade| {
        const text = upgrade.ability orelse continue;
        try offer(arena, view, unit, own, text.id, &found);
    }
    for (view.players[acting.owner].cards, 0..) |held, index| {
        const texts = switch (held.card) {
            .faction => |id| content.factionCard(view.rules_version, id).abilities,
            .tactical => |id| content.tacticalCard(view.rules_version, id).abilities,
            .creep => |id| content.creepCard(view.rules_version, id).abilities,
        };
        const owner: AbilityOwner = .{ .card = @intCast(index) };
        for (texts) |text| try offer(arena, view, unit, owner, text.id, &found);
    }
    return found.items;
}

fn offer(
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
    owner: AbilityOwner,
    ability: data.AbilityId,
    found: *std.ArrayList(AbilityOption),
) Allocator.Error!void {
    if (!abilities.ability(ability).implemented) return;
    const player = view.findUnit(unit).?.owner;
    const printed = switch (availability.of(view, player, unit, owner, ability)) {
        .refused => return,
        .printed => |printed| printed,
    };
    const used_card = switch (owner) {
        .card => |index| index,
        .unit => null,
    };
    if (!payment.affordable(view, player, printed.cost, used_card)) return;
    try found.append(arena, .{ .owner = owner, .ability = ability });
}

/// The Reactions `player` could answer `trigger` with.
pub fn eligibleReactions(
    arena: Allocator,
    view: *const GameView,
    player: ids.PlayerId,
    trigger: Trigger,
) Error![]const AbilityOption {
    _ = try scene.load(arena, view);
    if (player >= ids.player_count) return error.PlayerOutOfRange;
    _ = trigger;
    return &.{};
}
