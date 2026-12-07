//! Which abilities may be used now.

const std = @import("std");
const data = @import("data");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const AbilityOwner = @import("../command.zig").AbilityOwner;
const GameView = @import("../game_view.zig").GameView;
const Trigger = @import("../trigger.zig").Trigger;
const TriggerKind = @import("../trigger.zig").TriggerKind;
const Reader = @import("../abilities/reader.zig").Reader;
const owners = @import("../abilities/owner.zig");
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

/// The Reactions `player` could answer `trigger` with (rules 2.7.3): none once they have reacted
/// in this Activation, or in this Phase outside one (R-076).
pub fn eligibleReactions(
    arena: Allocator,
    view: *const GameView,
    player: ids.PlayerId,
    trigger: Trigger,
) Error![]const AbilityOption {
    _ = try scene.load(arena, view);
    if (player >= ids.player_count) return error.PlayerOutOfRange;
    // The trigger comes from the browser, and ability code panics on an unknown Unit.
    if (!namesKnownUnits(view, trigger)) return error.UnknownUnit;
    return reactionsWith(abilities.ability, arena, view, player, trigger);
}

const Lookup = fn (data.AbilityId) abilities.Ability;

/// `eligibleReactions` with the abilities' code from `lookup`, so tests can supply their own.
/// The view must load as a board and the trigger name only Units of it. Units come first, by id,
/// then cards.
pub fn reactionsWith(
    comptime lookup: Lookup,
    arena: Allocator,
    view: *const GameView,
    player: ids.PlayerId,
    trigger: Trigger,
) Allocator.Error![]const AbilityOption {
    var found: std.ArrayList(AbilityOption) = .empty;
    if (view.players[player].reaction_used) return found.items;
    const asked: Asked = .{ .arena = arena, .view = view, .player = player, .trigger = trigger };
    for (view.units) |unit| {
        if (unit.owner != player or !unit.onBattlefield()) continue;
        const profile = content.unitProfile(view.rules_version, unit.profile);
        const own: AbilityOwner = .{ .unit = unit.id };
        for (profile.abilities) |text| try offerReaction(lookup, asked, own, text.id, &found);
        for (profile.upgrades) |upgrade| {
            const text = upgrade.ability orelse continue;
            try offerReaction(lookup, asked, own, text.id, &found);
        }
    }
    for (view.players[player].cards, 0..) |held, index| {
        const owner: AbilityOwner = .{ .card = @intCast(index) };
        for (owners.cardAbilities(view.rules_version, held.card)) |text| {
            try offerReaction(lookup, asked, owner, text.id, &found);
        }
    }
    return found.items;
}

const Asked = struct {
    arena: Allocator,
    view: *const GameView,
    player: ids.PlayerId,
    trigger: Trigger,
};

fn offerReaction(
    comptime lookup: Lookup,
    asked: Asked,
    owner: AbilityOwner,
    ability: data.AbilityId,
    found: *std.ArrayList(AbilityOption),
) Allocator.Error!void {
    const view = asked.view;
    const written = lookup(ability);
    if (!written.implemented or written.kind != .reaction) return;
    if (std.mem.findScalar(TriggerKind, written.triggers, asked.trigger) == null) return;
    // Null for an upgrade the Unit did not take.
    const printed = owners.printed(view, asked.player, owner, ability) orelse return;
    if (printed.phase != .any) {
        if (!std.mem.eql(u8, @tagName(printed.phase), @tagName(view.phase))) return;
    }
    const used_card = switch (owner) {
        .unit => |id| blk: {
            const unit = view.findUnit(id).?;
            if (availability.usedUp(view, asked.player, unit, owner, printed)) return;
            break :blk null;
        },
        // Which Unit it is for is only known once the player answers.
        .card => |index| blk: {
            if (availability.cardSpent(view, asked.player, index, ability)) return;
            break :blk index;
        },
    };
    if (!payment.affordable(view, asked.player, printed.cost, used_card)) return;
    const reader: Reader = .{ .view = view, .arena = asked.arena };
    const occasion: abilities.Occasion = .{
        .player = asked.player,
        .owner = owner,
        .ability = ability,
        .trigger = asked.trigger,
    };
    if (!written.eligible.?(&reader, occasion)) return;
    try found.append(asked.arena, .{ .owner = owner, .ability = ability });
}

fn namesKnownUnits(view: *const GameView, trigger: Trigger) bool {
    return switch (trigger) {
        .unspecified, .round_started, .round_ending => true,
        .charge_declared, .charge_succeeded => |charge| {
            for (charge.targets) |target| {
                if (!known(view, target)) return false;
            }
            return known(view, charge.unit);
        },
        .attack_declared => |attack| known(view, attack.unit) and known(view, attack.target),
        .armour_roll, .damage_total => |damage| known(view, damage.unit) and
            (damage.attacker == null or known(view, damage.attacker.?)),
        .model_destroyed => |model| known(view, model.unit),
        .unit_destroyed, .unit_deployed, .hidden_lost => |ref| known(view, ref.unit),
        .action_resolved => |action| known(view, action.unit),
    };
}

fn known(view: *const GameView, unit: ids.UnitId) bool {
    return view.findUnit(unit) != null;
}
