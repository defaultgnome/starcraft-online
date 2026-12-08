//! Offering Reaction Windows and resolving the Reaction picked (rules 2.7.3).
//!
//! A window is a Decision with an `OfferResolution` beneath it. Whoever offers pushes its own
//! Resolution first, so it resumes once every window is answered.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const abilities = @import("abilities.zig");
const command = @import("command.zig");
const geometry = @import("geometry.zig");
const ids = @import("ids.zig");
const availability = @import("abilities/availability.zig");
const costs = @import("abilities/costs.zig");
const owners = @import("abilities/owner.zig");
const payment = @import("abilities/payment.zig");
const use_file = @import("abilities/use.zig");
const listing = @import("query/abilities.zig");
const redaction = @import("view_redaction.zig");
const Command = command.Command;
const Decision = @import("decision.zig").Decision;
const Exec = @import("exec.zig").Exec;
const GameView = @import("game_view.zig").GameView;
const Reader = @import("abilities/reader.zig").Reader;
const Rejection = @import("rejection.zig").Rejection;
const Trigger = @import("trigger.zig").Trigger;

/// Hard limit: triggers waiting behind one open window. One command destroys at most every Model
/// on the board, and each Model's destruction and each Unit's are one Trigger apiece, so the
/// board sizes it and no player state reaches it.
pub const queued_triggers_max = 2 * geometry.limits.board_model_count_max;

const Lookup = abilities.Lookup;

pub const OfferResolution = struct {
    /// Asked about one after another.
    triggers: []const Trigger,
    /// Who is asked first about each: the Active Player, else the First Player Marker's holder.
    first: ids.PlayerId,
    trigger_index: u8 = 0,
    /// How many players have been asked about the current trigger.
    asked: u8 = 0,
};

/// Opens a window if somebody can react to `trigger`. While one is open, `trigger` waits behind
/// it instead.
pub fn offer(exec: *Exec, trigger: Trigger) Exec.Error!void {
    return offerWith(abilities.ability, exec, trigger);
}

/// `offer` with the abilities' code from `lookup`, so tests can supply their own.
pub fn offerWith(comptime lookup: Lookup, exec: *Exec, trigger: Trigger) Exec.Error!void {
    const named = trigger.named();
    for (named.single) |unit| {
        if (unit) |id| assert(exec.view().findUnit(id) != null);
    }
    for (named.listed) |id| assert(exec.view().findUnit(id) != null);
    // The caller's slices live only for this step; the Resolution keeps them.
    const kept = try owned(exec.arena, trigger);
    if (try openOffer(exec)) |open| {
        assert(open.triggers.len < queued_triggers_max);
        // The arena grows the last allocation in place, so a long queue is not copied per append.
        const grown = try exec.arena.realloc(@constCast(open.triggers), open.triggers.len + 1);
        grown[grown.len - 1] = kept;
        open.triggers = grown;
        return;
    }
    const view = exec.view();
    var resolution: OfferResolution = .{
        .triggers = try exec.arena.dupe(Trigger, &.{kept}),
        .first = view.active_player orelse view.first_player,
    };
    try resumeWith(lookup, exec, &resolution);
}

pub fn handleReact(exec: *Exec, player: ids.PlayerId, react: Command.React) Exec.Error!?Rejection {
    return reactWith(abilities.ability, exec, player, react);
}

/// The player is the one the open window names. Everything is checked before the first event
/// (R-054), except a Move the Reaction makes: its refusal comes after, and `step` drops the lot.
pub fn reactWith(
    comptime lookup: Lookup,
    exec: *Exec,
    player: ids.PlayerId,
    react: Command.React,
) Exec.Error!?Rejection {
    const view = exec.view();
    const resolving = exec.state.resolving;
    if (resolving.len == 0 or resolving[resolving.len - 1].kind != .reaction_offer) {
        return .wrong_decision;
    }
    const waiting = resolving[resolving.len - 1].kind.reaction_offer;
    const trigger = waiting.triggers[waiting.trigger_index];
    if (unitRefusal(view, player, react.unit)) |refused| return refused;
    if (view.players[player].reaction_used) return .reaction_used;
    const written = lookup(react.ability);
    if (!written.implemented) return .ability_not_implemented;
    const listing_reader = exec.readerOf(view);
    const options = try listing.reactionsWith(lookup, &listing_reader, player, trigger);
    const owner = ownerOf(options, react) orelse return .not_eligible_now;
    const printed = owners.printed(view, player, owner, react.ability).?;
    // R-131
    if (written.for_unit) |named| {
        if (react.unit != named(trigger)) return .not_eligible_now;
    }
    const acting = view.findUnit(react.unit).?;
    if (availability.usedUp(view, player, acting, owner, printed)) return .ability_used_up;
    if (use_file.targetsRefusal(view, player, react.targets)) |refused| return refused;
    const used_card = switch (owner) {
        .card => |index| index,
        .unit => null,
    };
    var use: abilities.Use = .{
        .player = player,
        .owner = owner,
        .ability = react.ability,
        .acting_unit = null,
        .targets = try exec.arena.dupe(command.Target, react.targets),
        .trigger = trigger,
    };
    const reader = exec.readerOf(view);
    const priced = costs.price(
        lookup,
        &reader,
        use,
        react.unit,
        printed,
        react.payment,
        react.discounts,
    );
    const due = switch (priced) {
        .refused => |refused| return refused,
        .due => |due| due,
    };
    if (payment.check(view, player, due.cost, used_card, react.payment)) |refused| {
        return refused;
    }
    use.paid = due.paid;
    if (written.check) |check| {
        if (check(&reader, use)) |refused| return refused;
    } else if (use.targets.len > 0) return .target_illegal;

    try exec.popDecision();
    // `price` refuses a card discount here, so there is no card to record.
    const discounts = try exec.arena.dupe(command.Discount, react.discounts);
    return use_file.payAndResolve(lookup, exec, use, react.unit, react.payment, discounts);
}

pub fn handleDecline(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const top = exec.view().decisionTop() orelse return .no_decision_pending;
    if (top != .reaction_window or top.reaction_window.player != player) return .wrong_decision;
    try exec.popDecision();
    return null;
}

pub fn @"resume"(exec: *Exec, resolution: *OfferResolution) Exec.Error!void {
    return resumeWith(abilities.ability, exec, resolution);
}

/// Opens the next window anyone is eligible for, if there is one.
pub fn resumeWith(
    comptime lookup: Lookup,
    exec: *Exec,
    resolution: *OfferResolution,
) Exec.Error!void {
    assert(resolution.first < ids.player_count);
    assert(resolution.asked <= ids.player_count);
    assert(resolution.trigger_index < resolution.triggers.len);
    var next = resolution.*;
    while (next.trigger_index < next.triggers.len) {
        const trigger = next.triggers[next.trigger_index];
        while (next.asked < ids.player_count) {
            const player: ids.PlayerId = @intCast((next.first + next.asked) % ids.player_count);
            next.asked += 1;
            const view = exec.view();
            const reader = exec.readerOf(view);
            const options = try listing.reactionsWith(lookup, &reader, player, trigger);
            if (options.len == 0) continue;
            try exec.pushResolution(.{ .reaction_offer = next });
            const window: Decision.ReactionWindow = .{ .player = player, .trigger = trigger };
            return exec.pushDecision(.{ .reaction_window = window });
        }
        next.trigger_index += 1;
        next.asked = 0;
    }
}

/// The offer whose window is the top Decision, to be changed in place.
fn openOffer(exec: *Exec) Exec.Error!?*OfferResolution {
    const held = exec.state.resolving;
    if (held.len == 0) return null;
    // Equal only while its window is unanswered.
    if (held[held.len - 1].waits_on_depth != exec.view().decisions.len) return null;
    if (held[held.len - 1].kind != .reaction_offer) return null;
    // `step` works on a copy of the State, so the slice is copied before it is written.
    const resolving = try exec.arena.dupe(@TypeOf(held[0]), held);
    exec.state.resolving = resolving;
    return &resolving[resolving.len - 1].kind.reaction_offer;
}

/// The Trigger with its slices copied into `arena`, to be kept past the step.
pub fn owned(arena: std.mem.Allocator, trigger: Trigger) Exec.Error!Trigger {
    var kept = trigger;
    switch (kept) {
        .charge_declared, .charge_succeeded => |*charge| {
            charge.targets = try arena.dupe(ids.UnitId, charge.targets);
        },
        .charge_rolled => |*rolled| {
            rolled.targets = try arena.dupe(ids.UnitId, rolled.targets);
            rolled.results = try arena.dupe(@TypeOf(rolled.results[0]), rolled.results);
        },
        .supply_reduced => |*reduced| {
            reduced.stood = try arena.dupe(@TypeOf(reduced.stood[0]), reduced.stood);
        },
        .attack_declared => |*attack| {
            attack.redirectable = try arena.dupe(ids.UnitId, attack.redirectable);
        },
        // Nothing to copy. The slices here, attacks' weapon names, point into static content.
        .activation_started,
        .activation_ending,
        .action_started,
        .attack_resolved,
        .ability_resolved,
        .debuff_received,
        .evade_roll,
        .place_resolved,
        .entered_battlefield,
        .phase_ending,
        .move_ended,
        .ability_cost,
        .unspecified,
        .armour_roll,
        .damage_total,
        .model_destroyed,
        .unit_destroyed,
        .unit_deployed,
        .hidden_lost,
        .round_started,
        .round_ending,
        .action_resolved,
        => {},
    }
    return kept;
}

fn unitRefusal(view: *const GameView, player: ids.PlayerId, id: ids.UnitId) ?Rejection {
    const unit = view.findUnit(id) orelse return .unit_not_found;
    if (unit.owner != player) {
        // Saying it is not theirs would confirm a hidden Unit exists (ADR-0012).
        const hidden = view.roster == .closed and redaction.isHidden(unit);
        return if (hidden) .unit_not_found else .unit_not_yours;
    }
    if (!unit.onBattlefield()) return .unit_in_reserves;
    return null;
}

/// The Unit's own printing of the ability, else the first card that offers it.
fn ownerOf(options: []const listing.AbilityOption, react: Command.React) ?command.AbilityOwner {
    for (options) |option| {
        if (option.ability != react.ability) continue;
        switch (option.owner) {
            .unit => |id| if (id == react.unit) return option.owner,
            .card => return option.owner,
        }
    }
    return null;
}

test {
    _ = @import("reactions_test.zig");
}
