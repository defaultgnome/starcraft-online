//! Which abilities may be used now.

const std = @import("std");
const data = @import("data");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const AbilityOwner = @import("../command.zig").AbilityOwner;
const game_view = @import("../game_view.zig");
const GameView = game_view.GameView;
const loadout = @import("../rules/loadout.zig");
const Lookup = @import("../abilities.zig").Lookup;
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

pub const Error = scene.Error ||
    error{
        PlayerOutOfRange,
        UnknownWeapon,
        RoundOutOfRange,
        OutsideBattlefield,
        CardOutOfRange,
        TokenNotFound,
        InvalidEdge,
    };

/// The Active Abilities `unit` could use in this Phase: written, not used up and affordable.
/// Targets and whose turn it is are not looked at. A Unit in Reserves has none.
pub fn usableAbilities(
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
) Error![]const AbilityOption {
    _ = try scene.load(arena, view);
    const acting = view.findUnit(unit) orelse return error.UnknownUnit;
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
    try checkTrigger(view, trigger);
    return reactionsWith(abilities.ability, arena, view, player, trigger);
}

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
    std.debug.assert(player < ids.player_count);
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
        .card => |index| blk: {
            // R-131
            if (written.for_unit) |named| {
                const unit = view.findUnit(named(asked.trigger)).?;
                if (availability.usedUp(view, asked.player, unit, owner, printed)) return;
            } else if (!anyUnitMayUse(view, asked.player, owner, printed)) return;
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

/// A card's use also counts once per Round against the Unit it is for (rules 10.2), which the
/// player names only in the answer when the card does not: one must be left that has not used it.
fn anyUnitMayUse(
    view: *const GameView,
    player: ids.PlayerId,
    owner: AbilityOwner,
    printed: data.AbilityText,
) bool {
    for (view.units) |*unit| {
        if (unit.owner != player or !unit.onBattlefield()) continue;
        if (!availability.usedUp(view, player, unit, owner, printed)) return true;
    }
    return false;
}

/// The trigger comes from the browser, and ability code panics on what is not in the view.
fn checkTrigger(view: *const GameView, trigger: Trigger) Error!void {
    const named = trigger.named();
    for (named.single) |unit| {
        if (unit) |id| _ = view.findUnit(id) orelse return error.UnknownUnit;
    }
    for (named.listed) |id| _ = view.findUnit(id) orelse return error.UnknownUnit;
    switch (trigger) {
        .attack_declared => |attack| {
            const unit = view.findUnit(attack.unit).?;
            const profile = content.unitProfile(view.rules_version, unit.profile);
            // Not the loadout: the weapon's Specialist may be gone since the declaration.
            if (!loadout.prints(profile, attack.weapon)) return error.UnknownWeapon;
        },
        .model_destroyed => |model| {
            if (!scene.onBattlefield(&view.map, model.position)) return error.OutsideBattlefield;
        },
        .attack_resolved => |attack| {
            const unit = view.findUnit(attack.unit).?;
            const profile = content.unitProfile(view.rules_version, unit.profile);
            if (!loadout.prints(profile, attack.weapon)) return error.UnknownWeapon;
        },
        .round_started, .round_ending => |started| try checkRound(started.round),
        .phase_ending => |ending| try checkRound(ending.round),
        .ability_resolved, .ability_cost => |used| try checkSeat(used.player),
        .supply_reduced => |reduced| try checkSeat(reduced.owner),
        .entered_battlefield => |entered| try checkEntry(view, entered),
        // Nothing but Units, and amounts and kinds that any value of is meaningful.
        .unspecified,
        .charge_declared,
        .charge_succeeded,
        .armour_roll,
        .damage_total,
        .unit_destroyed,
        .unit_deployed,
        .hidden_lost,
        .action_resolved,
        .activation_started,
        .activation_ending,
        .action_started,
        .debuff_received,
        .charge_rolled,
        .evade_roll,
        .place_resolved,
        .move_ended,
        => {},
    }
}

fn checkSeat(player: ids.PlayerId) Error!void {
    if (player >= ids.player_count) return error.PlayerOutOfRange;
}

/// The Units of `entered` are already known to be in the view.
fn checkEntry(view: *const GameView, entered: Trigger.Entered) Error!void {
    const enabler: ?AbilityOwner = switch (entered.via) {
        .entry_edge => null,
        .table_edge => |via| blk: {
            if (!via.edge.fits(&view.map)) return error.InvalidEdge;
            break :blk via.enabler;
        },
        .place_from, .entry_unit => |via| via.enabler,
        .place_from_entry_edge => |via| via.enabler,
        .faction_indicator => |via| for (view.tokens) |token| {
            if (token.id == via.token) break null;
        } else return error.TokenNotFound,
    };
    const owner = view.findUnit(entered.unit).?.owner;
    switch (enabler orelse return) {
        .unit => {},
        .card => |index| {
            if (index >= view.players[owner].cards.len) return error.CardOutOfRange;
        },
    }
}

fn checkRound(round: u8) Error!void {
    if (round < 1) return error.RoundOutOfRange;
    if (round > game_view.round_count_max) return error.RoundOutOfRange;
}
