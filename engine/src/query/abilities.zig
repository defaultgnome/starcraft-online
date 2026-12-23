//! Which abilities may be used now.

const std = @import("std");
const data = @import("data");
const geometry = @import("../geometry.zig");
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
const Scratch = @import("Scratch.zig");
const owners = @import("../abilities/owner.zig");
const scene = @import("scene.zig");
const summon_query = @import("summon.zig");
const PointAim = @import("shading.zig").PointAim;
const abilities = @import("../abilities.zig");
const availability = @import("../abilities/availability.zig");
const content = @import("../content.zig");
const command = @import("../command.zig");
const costs = @import("../abilities/costs.zig");
const payment = @import("../abilities/payment.zig");
const CardIndex = @import("../player.zig").CardIndex;
const use_file = @import("../abilities/use.zig");

/// An ability and the Unit or card that prints it.
pub const AbilityOption = struct {
    owner: AbilityOwner,
    ability: data.AbilityId,
    /// The cards that may be named to discount it (`Discount.card`); only `usableAbilities` fills
    /// this. An ability here with no card is affordable as it is, and one with cards may be
    /// affordable only through one.
    discounts: []const CardIndex = &.{},
    /// The ability's options, chosen by `Command.UseAbility.option`; 1 for one that has none.
    option_count: u8 = 1,
    /// The cards that may pay its cost, each on its own (`payment.check`).
    payers: []const CardIndex = &.{},
    /// For a card's Reaction: the Units the Trigger names, among them the one it is for (R-131).
    named: []const ids.UnitId = &.{},
    /// What its targets are (`Ability.target_kind`); null: it names none.
    target_kind: ?command.TargetKind = null,
    /// It moves or sets Models: the command's `path`.
    takes_path: bool = false,
    /// Its path can be shaded (`moveReach` with `ability`): a move or a PLACE.
    shaded: bool = false,
    /// The Unit its path brings in or sets (SUMMON, MORPH, a card-set Unit, an answer); null for
    /// any other ability.
    arrives: ?summon_query.Arrival = null,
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

/// The Active Abilities `unit` could use in this Phase: written, not used up, affordable and
/// with something its `check` accepts (see `Ability.open_aim`). Whose turn it is is not looked
/// at. A Unit in Reserves has only what says it works there.
pub fn usableAbilities(
    arena: Allocator,
    view: *const GameView,
    unit: ids.UnitId,
) Error![]const AbilityOption {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = try usableAbilitiesOf(&reader, unit);
    const offered = try withoutFutile(&reader, unit, found);
    try scratch.check();
    return offered;
}

/// What a player is shown of `usableAbilitiesOf` (`Ability.futile`).
fn withoutFutile(
    reader: *const Reader,
    unit: ids.UnitId,
    found: []const AbilityOption,
) Allocator.Error![]const AbilityOption {
    var kept: std.ArrayList(AbilityOption) = .empty;
    for (found) |option| {
        if (reader.lookup(option.ability).futile) |futile| {
            const use: abilities.Use = .{
                .player = reader.view.findUnit(unit).?.owner,
                .owner = option.owner,
                .ability = option.ability,
                .acting_unit = unit,
                .targets = &.{},
            };
            if (futile(reader, use) != null) continue;
        }
        try kept.append(reader.arena, option);
    }
    return kept.items;
}

/// `usableAbilities` over a Reader, whose `lookup` is the abilities' code (tests supply their
/// own). The Reader's Board must be built and its arena must hold the result.
pub fn usableAbilitiesOf(reader: *const Reader, unit: ids.UnitId) Error![]const AbilityOption {
    const view = reader.view;
    const acting = view.findUnit(unit) orelse return error.UnknownUnit;
    var found: std.ArrayList(AbilityOption) = .empty;
    const profile = content.unitProfile(view.rules_version, acting.profile);
    const own: AbilityOwner = .{ .unit = unit };
    for (profile.abilities) |text| try offer(reader, unit, own, text.id, &found);
    for (profile.upgrades) |upgrade| {
        const text = upgrade.ability orelse continue;
        try offer(reader, unit, own, text.id, &found);
    }
    for (view.players[acting.owner].cards, 0..) |held, index| {
        const texts = owners.cardAbilities(view.rules_version, held.card);
        const owner: AbilityOwner = .{ .card = @intCast(index) };
        for (texts) |text| try offer(reader, unit, owner, text.id, &found);
    }
    return found.items;
}

fn offer(
    reader: *const Reader,
    unit: ids.UnitId,
    owner: AbilityOwner,
    ability: data.AbilityId,
    found: *std.ArrayList(AbilityOption),
) Allocator.Error!void {
    const view = reader.view;
    const written = reader.lookup(ability);
    if (!written.implemented) return;
    const player = view.findUnit(unit).?.owner;
    const printed = switch (availability.of(reader, player, unit, owner, ability)) {
        .refused => return,
        .printed => |printed| printed,
    };
    for (0..written.option_count) |option| {
        var use: abilities.Use = .{
            .player = player,
            .owner = owner,
            .ability = ability,
            .acting_unit = unit,
            .targets = &.{},
            .option = @intCast(option),
        };
        var discounts: []const CardIndex = &.{};
        const affordable = costs.affordable(reader, use, unit, printed);
        if (!affordable) {
            discounts = try costs.discounters(reader.arena, reader, use, unit, printed);
            if (discounts.len == 0) continue;
        }
        use.paid = costs.amountOf(written, reader, use, printed) orelse 1;
        if (written.gate) |gate| {
            if (gate(reader, use) != null) continue;
        }
        if (!written.open_aim and !accepts(written, reader, use)) continue;
        if (affordable) {
            discounts = try costs.discounters(reader.arena, reader, use, unit, printed);
        }
        return found.append(reader.arena, .{
            .owner = owner,
            .ability = ability,
            .discounts = discounts,
            .option_count = written.option_count,
            .payers = try payersOf(reader, player, owner),
            .target_kind = written.target_kind,
            .takes_path = written.takes_path,
            .shaded = written.path_rule != .none,
            .arrives = summon_query.arrivalOf(reader, ability, unit),
        });
    }
}

/// Whether the ability's `check` accepts no target, or one of its `target_kind`.
fn accepts(written: abilities.Ability, reader: *const Reader, use: abilities.Use) bool {
    if (written.check.?(reader, use) == null) return true;
    const view = reader.view;
    switch (written.target_kind orelse return false) {
        .unit => for (view.units) |unit| {
            if (acceptsOne(written, reader, use, .{ .unit = unit.id })) return true;
        },
        .marker => for (0..view.markers.len) |marker| {
            if (acceptsOne(written, reader, use, .{ .marker = @intCast(marker) })) return true;
        },
        .card => for (0..view.players[use.player].cards.len) |card| {
            if (acceptsOne(written, reader, use, .{ .card = @intCast(card) })) return true;
        },
        // `open_aim`, which is not asked (`flaw`).
        .model, .point, .token, .edge => {},
    }
    return false;
}

fn acceptsOne(
    written: abilities.Ability,
    reader: *const Reader,
    use: abilities.Use,
    target: command.Target,
) bool {
    return acceptsTargets(written, reader, use, &.{target});
}

fn acceptsTargets(
    written: abilities.Ability,
    reader: *const Reader,
    use: abilities.Use,
    targets: []const command.Target,
) bool {
    const hiding = use_file.ownHiddenFor(written);
    if (use_file.targetsRefusalHiding(reader.view, use.player, targets, hiding) != null) {
        return false;
    }
    var aimed = use;
    aimed.targets = targets;
    return written.check.?(reader, aimed) == null;
}

/// The Units the ability's `check` takes as its next target, after `aim.targets`. Empty for an
/// ability not aimed at a Unit, and for a Reaction the window on top does not open.
// ponytail: one check per Unit, every call.
pub fn abilityTargets(
    arena: Allocator,
    view: *const GameView,
    aim: PointAim,
) Error![]const ids.UnitId {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    var use = try aimedUse(view, aim);
    var found: std.ArrayList(ids.UnitId) = .empty;
    const written = reader.lookup(aim.ability);
    const aimed = written.implemented and written.target_kind == .unit;
    if (!aimed or aim.option >= written.option_count) return found.items;
    if (aim.targets.len >= use_file.command_targets_max) return found.items;
    const reacts = written.kind == .reaction;
    if (reacts) {
        // As `reactions.handleReact` has it: the Trigger, and no acting Unit.
        const trigger = triggerFor(view, use.player, written) orelse return found.items;
        try checkTrigger(view, trigger);
        use.trigger = trigger;
        use.acting_unit = null;
    }
    const targets = try arena.alloc(command.Target, aim.targets.len + 1);
    @memcpy(targets[0..aim.targets.len], aim.targets);
    // A variable cost: the least one pays.
    use.paid = 1;
    for (view.units) |unit| {
        if (reacts and reader.growingBars(use.player, aim.ability, null, &.{unit.id})) continue;
        targets[aim.targets.len] = .{ .unit = unit.id };
        if (acceptsTargets(written, &reader, use, targets)) try found.append(arena, unit.id);
    }
    try scratch.check();
    return found.items;
}

/// The Trigger of the Reaction Window `player` is asked in, if it is one that opens `written`.
fn triggerFor(view: *const GameView, player: ids.PlayerId, written: abilities.Ability) ?Trigger {
    const top = view.decisionTop() orelse return null;
    if (top != .reaction_window or top.reaction_window.player != player) return null;
    const trigger = top.reaction_window.trigger;
    const opens = std.mem.findScalar(TriggerKind, written.triggers, trigger) != null;
    return if (opens) trigger else null;
}

/// What the cards must still pay for the ability with these targets and discounts, after every
/// reduction; null when the player chooses it ("X") or `costs.price` refuses.
// ponytail: a Reaction is priced without its Trigger; pass it if a cost ever reads it.
pub fn abilityDue(
    arena: Allocator,
    view: *const GameView,
    aim: PointAim,
    discounts: []const command.Discount,
) Error!?u8 {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    var use = try aimedUse(view, aim);
    use.targets = aim.targets;
    const hiding = use_file.ownHiddenFor(reader.lookup(aim.ability));
    if (use_file.targetsRefusalHiding(view, use.player, aim.targets, hiding) != null) return null;
    const printed = owners.printed(view, use.player, aim.owner, aim.ability) orelse return null;
    const price = costs.price(&reader, use, aim.unit, printed, &.{}, discounts);
    try scratch.check();
    return switch (price) {
        .refused => null,
        .due => |due| switch (due.cost orelse return 0) {
            .amount => |amount| amount,
            .variable => null,
        },
    };
}

/// The use `aim` describes, its targets left to the caller.
fn aimedUse(view: *const GameView, aim: PointAim) Error!abilities.Use {
    const unit = view.findUnit(aim.unit) orelse return error.UnknownUnit;
    switch (aim.owner) {
        .unit => |id| _ = view.findUnit(id) orelse return error.UnknownUnit,
        .card => |index| {
            if (index >= view.players[unit.owner].cards.len) return error.CardOutOfRange;
        },
    }
    return .{
        .player = unit.owner,
        .owner = aim.owner,
        .ability = aim.ability,
        .acting_unit = aim.unit,
        .targets = &.{},
        .option = aim.option,
        .facings = aim.facings,
    };
}

/// The Reactions `player` could answer `trigger` with (rules 2.7.3): none once they have reacted
/// in this Activation, or in this Phase outside one (R-076).
pub fn eligibleReactions(
    arena: Allocator,
    view: *const GameView,
    player: ids.PlayerId,
    trigger: Trigger,
) Error![]const AbilityOption {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    if (player >= ids.player_count) return error.PlayerOutOfRange;
    try checkTrigger(view, trigger);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = try reactionsOf(&reader, player, trigger);
    try scratch.check();
    return found;
}

/// `eligibleReactions` over a Reader, whose `lookup` is the abilities' code.
/// The view must load as a board and the trigger name only Units of it. Units come first, by id,
/// then cards.
pub fn reactionsOf(
    reader: *const Reader,
    player: ids.PlayerId,
    trigger: Trigger,
) Allocator.Error![]const AbilityOption {
    const view = reader.view;
    std.debug.assert(player < ids.player_count);
    var found: std.ArrayList(AbilityOption) = .empty;
    if (view.players[player].reaction_used) return found.items;
    const asked: Asked = .{ .reader = reader, .player = player, .trigger = trigger };
    for (view.units) |unit| {
        if (unit.owner != player or !standsFor(&unit, trigger)) continue;
        const profile = content.unitProfile(view.rules_version, unit.profile);
        const own: AbilityOwner = .{ .unit = unit.id };
        for (profile.abilities) |text| try offerReaction(asked, own, text.id, &found);
        for (profile.upgrades) |upgrade| {
            const text = upgrade.ability orelse continue;
            try offerReaction(asked, own, text.id, &found);
        }
    }
    for (view.players[player].cards, 0..) |held, index| {
        const owner: AbilityOwner = .{ .card = @intCast(index) };
        for (owners.cardAbilities(view.rules_version, held.card)) |text| {
            try offerReaction(asked, owner, text.id, &found);
        }
    }
    return found.items;
}

/// On the battlefield, or the Unit whose last Model has just been Destroyed: "immediately
/// before any Models are Destroyed" is still its to answer.
pub fn standsFor(unit: *const @import("../unit.zig").Unit, trigger: Trigger) bool {
    if (unit.onBattlefield()) return true;
    if (trigger != .model_destroyed) return false;
    return unit.deployed and trigger.model_destroyed.unit == unit.id;
}

const Asked = struct {
    reader: *const Reader,
    player: ids.PlayerId,
    trigger: Trigger,
};

/// Growing Infestation: a Unit with INFESTATION may not use, or be the Unit named by, a Reaction
/// of its own player's, except Restoration. The card's holder is not barred.
fn infestedBars(
    reader: *const Reader,
    player: ids.PlayerId,
    owner: AbilityOwner,
    ability: data.AbilityId,
    trigger: Trigger,
) bool {
    const named = reader.lookup(ability).for_unit;
    // R-131: a card Reaction that names its Unit is used by that Unit.
    const using: ?ids.UnitId = switch (owner) {
        .unit => |id| id,
        .card => if (named) |unit| unit(trigger) else null,
    };
    const pointed: []const ids.UnitId = if (named) |unit| &.{unit(trigger)} else &.{};
    return reader.growingBars(player, ability, using, pointed);
}

fn offerReaction(
    asked: Asked,
    owner: AbilityOwner,
    ability: data.AbilityId,
    found: *std.ArrayList(AbilityOption),
) Allocator.Error!void {
    const reader = asked.reader;
    const view = reader.view;
    const written = reader.lookup(ability);
    if (!written.implemented or written.kind != .reaction) return;
    if (std.mem.findScalar(TriggerKind, written.triggers, asked.trigger) == null) return;
    // Null for an upgrade the Unit did not take.
    const printed = owners.printed(view, asked.player, owner, ability) orelse return;
    if (printed.phase != .any) {
        if (!std.mem.eql(u8, @tagName(printed.phase), @tagName(view.phase))) return;
    }
    if (infestedBars(reader, asked.player, owner, ability, asked.trigger)) return;
    const use: abilities.Use = .{
        .player = asked.player,
        .owner = owner,
        .ability = ability,
        .acting_unit = null,
        .targets = &.{},
        .trigger = asked.trigger,
    };
    switch (owner) {
        .unit => |id| {
            const unit = view.findUnit(id).?;
            if (availability.usedUp(view, asked.player, unit, owner, printed)) return;
            if (!costs.affordable(reader, use, id, printed)) return;
        },
        // R-131
        .card => if (written.for_unit) |named| {
            const unit = view.findUnit(named(asked.trigger)).?;
            if (availability.usedUp(view, asked.player, unit, owner, printed)) return;
            if (!costs.affordable(reader, use, unit.id, printed)) return;
        } else if (!anyUnitMayUse(reader, use, printed)) return,
    }
    const occasion: abilities.Occasion = .{
        .player = asked.player,
        .owner = owner,
        .ability = ability,
        .trigger = asked.trigger,
    };
    if (!written.eligible.?(reader, occasion)) return;
    try found.append(reader.arena, .{
        .owner = owner,
        .ability = ability,
        .option_count = written.option_count,
        .payers = try payersOf(reader, asked.player, owner),
        .target_kind = written.target_kind,
        .named = if (owner == .card) try namedOf(reader.arena, asked.trigger) else &.{},
    });
}

fn payersOf(
    reader: *const Reader,
    player: ids.PlayerId,
    owner: AbilityOwner,
) Allocator.Error![]const CardIndex {
    const used: ?CardIndex = switch (owner) {
        .card => |index| index,
        .unit => null,
    };
    return payment.payers(reader.arena, reader.view, player, used);
}

/// `Trigger.named`, each Unit once. Ids not in the view are kept: nothing here reads the view.
pub fn namedOf(arena: Allocator, trigger: Trigger) Allocator.Error![]const ids.UnitId {
    const named = trigger.named();
    var units: std.ArrayList(ids.UnitId) = .empty;
    for (named.single) |unit| {
        const id = unit orelse continue;
        if (std.mem.findScalar(ids.UnitId, units.items, id) == null) try units.append(arena, id);
    }
    for (named.listed) |id| {
        if (std.mem.findScalar(ids.UnitId, units.items, id) == null) try units.append(arena, id);
    }
    return units.items;
}

/// A card's use also counts once per Round against the Unit it is for (rules 10.2), which the
/// player names only in the answer when the card does not: one must be left that has not used it
/// and for which it is affordable.
fn anyUnitMayUse(
    reader: *const Reader,
    use: abilities.Use,
    printed: data.AbilityText,
) bool {
    const view = reader.view;
    for (view.units) |*unit| {
        if (unit.owner != use.player or !unit.onBattlefield()) continue;
        if (reader.growingBars(use.player, use.ability, unit.id, &.{})) continue;
        if (availability.usedUp(view, use.player, unit, use.owner, printed)) continue;
        if (costs.affordable(reader, use, unit.id, printed)) return true;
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
        .supply_reduced => |reduced| try checkSupplyReduced(view, reduced),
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
        .activation_ended,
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

fn checkSupplyReduced(view: *const GameView, reduced: Trigger.SupplyReduced) Error!void {
    try checkSeat(reduced.owner);
    if (reduced.stood.len > geometry.limits.unit_model_count_max) return error.TooManyModels;
    for (reduced.stood) |circle| {
        if (!scene.onBattlefield(&view.map, circle.centre)) return error.OutsideBattlefield;
        if (circle.radius < 0) return error.OutsideBattlefield;
        if (circle.radius > geometry.limits.base_radius_max) return error.OutsideBattlefield;
    }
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

test "the data names as many options as the engine's option_count" {
    for (data.units) |profile| {
        for (profile.abilities) |text| try expectOptionsNamed(text);
        for (profile.upgrades) |upgrade| {
            if (upgrade.ability) |text| try expectOptionsNamed(text);
        }
    }
    for (data.faction_cards) |card| for (card.abilities) |text| try expectOptionsNamed(text);
    for (data.tactical_cards) |card| for (card.abilities) |text| try expectOptionsNamed(text);
    for (data.creep_cards) |card| for (card.abilities) |text| try expectOptionsNamed(text);
    for (data.virus_cards) |card| for (card.abilities) |text| try expectOptionsNamed(text);
}

fn expectOptionsNamed(text: data.AbilityText) !void {
    const count = abilities.ability(text.id).option_count;
    const named: usize = if (count > 1) count else 0;
    try std.testing.expectEqual(named, text.options.len);
}
