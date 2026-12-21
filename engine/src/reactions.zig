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
const notify = @import("abilities/notify.zig");
const redaction = @import("view_redaction.zig");
const stack = @import("decision_stack.zig");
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
    const named = trigger.named();
    for (named.single) |unit| {
        if (unit) |id| assert(exec.view().findUnit(id) != null);
    }
    for (named.listed) |id| assert(exec.view().findUnit(id) != null);
    // The caller's slices live only for this step; the Resolution keeps them.
    const kept = try owned(exec.arena, trigger);
    if (try stack.paired(exec, .reaction_offer)) |open| {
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
    try @"resume"(exec, &resolution);
}

pub fn handleReact(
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
    if (unitRefusal(view, player, react.unit, trigger)) |refused| return refused;
    if (view.players[player].reaction_used) return .reaction_used;
    const written = exec.state.lookup(react.ability);
    if (!written.implemented) return .ability_not_implemented;
    const listing_reader = exec.readerOf(view);
    const options = try listing.reactionsOf(&listing_reader, player, trigger);
    const owner = ownerOf(options, react) orelse return .not_eligible_now;
    const printed = owners.printed(view, player, owner, react.ability).?;
    // R-131
    if (written.for_unit) |named| {
        if (react.unit != named(trigger)) return .not_eligible_now;
    }
    const acting = view.findUnit(react.unit).?;
    if (availability.usedUp(view, player, acting, owner, printed)) return .ability_used_up;
    if (use_file.targetsRefusal(view, player, react.targets)) |refused| return refused;
    if (growingRefusal(&listing_reader, player, react)) |refused| return refused;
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

    try stack.dismiss(exec);
    // `price` refuses a card discount here, so there is no card to record.
    const discounts = try exec.arena.dupe(command.Discount, react.discounts);
    return use_file.payAndResolve(exec, use, react.unit, react.payment, discounts);
}

/// Growing Infestation: the Unit using a Reaction, or a Unit it targets, is the player's own and
/// infested. Restoration is spared.
fn growingRefusal(reader: *const Reader, player: ids.PlayerId, react: Command.React) ?Rejection {
    if (react.ability == .restoration) return null;
    if (reader.virusBars(react.unit, .growing_infestation)) return .not_eligible_now;
    for (react.targets) |target| {
        if (target != .unit or reader.owner(target.unit) != player) continue;
        if (reader.virusBars(target.unit, .growing_infestation)) return .target_illegal;
    }
    return null;
}

pub fn handleDecline(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const top = exec.view().decisionTop() orelse return .no_decision_pending;
    if (top != .reaction_window or top.reaction_window.player != player) return .wrong_decision;
    try stack.dismiss(exec);
    return null;
}

/// Opens the next window anyone is eligible for, if there is one.
pub fn @"resume"(
    exec: *Exec,
    resolution: *OfferResolution,
) Exec.Error!void {
    assert(resolution.first < ids.player_count);
    assert(resolution.asked <= ids.player_count);
    assert(resolution.trigger_index < resolution.triggers.len);
    var next = resolution.*;
    while (next.trigger_index < next.triggers.len) {
        const trigger = next.triggers[next.trigger_index];
        // Passives hear `activation_ended` last, once every window before it is answered (R-213).
        const later = next.triggers[next.trigger_index + 1 ..];
        if (trigger == .activation_ended and endedBefore(later)) {
            const moved = try exec.arena.alloc(Trigger, next.triggers.len);
            const at = next.trigger_index;
            @memcpy(moved[0..at], next.triggers[0..at]);
            @memcpy(moved[at .. moved.len - 1], next.triggers[at + 1 ..]);
            moved[moved.len - 1] = trigger;
            next.triggers = moved;
            continue;
        }
        while (next.asked < ids.player_count) {
            const player: ids.PlayerId = @intCast((next.first + next.asked) % ids.player_count);
            next.asked += 1;
            const view = exec.view();
            const reader = exec.readerOf(view);
            const options = try listing.reactionsOf(&reader, player, trigger);
            if (options.len == 0) continue;
            const window: Decision.ReactionWindow = .{ .player = player, .trigger = trigger };
            return stack.ask(exec, .{ .reaction_window = window }, .{
                .@"resume" = .{ .reaction_offer = next },
            });
        }
        if (trigger == .activation_ended) try notify.notify(exec, trigger);
        next.trigger_index += 1;
        next.asked = 0;
    }
}

/// Whether something other than `activation_ended` still waits after it: moving it to the end
/// only helps then, and two of them would swap forever.
fn endedBefore(later: []const Trigger) bool {
    for (later) |trigger| {
        if (trigger != .activation_ended) return true;
    }
    return false;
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
        .activation_ended,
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

fn unitRefusal(
    view: *const GameView,
    player: ids.PlayerId,
    id: ids.UnitId,
    trigger: Trigger,
) ?Rejection {
    const unit = view.findUnit(id) orelse return .unit_not_found;
    if (unit.owner != player) {
        // Saying it is not theirs would confirm a hidden Unit exists (ADR-0012).
        const hidden = view.roster == .closed and redaction.isHidden(unit);
        return if (hidden) .unit_not_found else .unit_not_yours;
    }
    if (!listing.standsFor(unit, trigger)) return .unit_in_reserves;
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
