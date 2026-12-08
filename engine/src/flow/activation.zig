//! Whose turn it is within a Phase: activating a Unit, passing, ending an Activation.
//!
//! The `activation` Decision stays at the bottom of the stack for the whole Phase; a Unit Turn
//! sits on it while a Unit is Activated, and everything the Action asks sits above that.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const data = @import("data");
const ids = @import("../ids.zig");
const actions = @import("../action.zig");
const applying = @import("../apply.zig");
const geometry = @import("../geometry.zig");
const redaction = @import("../view_redaction.zig");
const supply = @import("../rules/supply.zig");
const ability_queries = @import("../query/abilities.zig");
const movement = @import("../actions/movement.zig");
const charge = @import("../actions/charge.zig");
const ranged_attack = @import("../actions/ranged_attack.zig");
const close_combat = @import("../actions/close_combat.zig");
const mission_action = @import("../actions/mission_action.zig");
const use = @import("../abilities/use.zig");
const expiry = @import("../abilities/expiry.zig");
const notify = @import("../abilities/notify.zig");
const summon = @import("../abilities/summon.zig");
const morph = @import("../abilities/morph.zig");
const kept_command = @import("kept_command.zig");
const abilities = @import("../abilities.zig");
const disengagePenalty = @import("../rules/penalty.zig").disengagePenalty;
const ActionKind = actions.ActionKind;
const Ctx = @import("../abilities/ctx.zig").Ctx;
const LeaderPath = @import("../command.zig").LeaderPath;
const Command = @import("../command.zig").Command;
const Decision = @import("../decision.zig").Decision;
const Event = @import("../event.zig").Event;
const State = @import("../state.zig").State;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Resolution = @import("../resolution.zig").Resolution;
const Trigger = @import("../trigger.zig").Trigger;
const Unit = @import("../unit.zig").Unit;
const Stage = Decision.UnitTurn.Stage;
const Lookup = abilities.Lookup;

const log = std.log.scoped(.activation);

/// Waits for what an Action or ability asks, then moves the Unit Turn on.
pub const ActivationResolution = struct {
    unit: ids.UnitId,
    /// The stage the Unit Turn reaches; it never goes back.
    stage: Stage = .after_action,
    /// The Unit Turn is not open yet: the command is still revealing the Unit.
    pending: bool = false,
    /// The Activation ends when this resumes, once its Action is reported resolved.
    ends: bool = false,
    /// The Action under way, whose `action_resolved` fires once it is over.
    action: ?ActionKind = null,
    /// The command waiting for what a Trigger of its start asked; it runs on resuming.
    deferred: ?Command = null,
    /// It waits beneath a Borrowed Action's Unit Turn, for what follows it.
    borrowed: ?Borrowed = null,
};

/// What follows a Borrowed Action (R-116), and whose ability gave it.
pub const Borrowed = struct {
    player: ids.PlayerId,
    ability: data.AbilityId,
    non_lethal: u16 = 0,
    /// The Unit's fired weapons before it: those it fires in the Borrowed Action are forgotten.
    fired_before: u8 = 0,
};

/// Tests only: the code a `use_ability` command runs in place of the engine's own abilities,
/// so a test can use one whose refusal comes after it has paid.
pub var test_use: if (builtin.is_test) ?*const UseFn else void = if (builtin.is_test) null else {};

pub const UseFn = fn (exec: *Exec, used: Command.UseAbility) Exec.Error!?Rejection;

/// `step` sends it every command that names a Unit's Action or ability, at `activation` and at
/// `unit_turn`.
pub fn handleActivationCommand(
    exec: *Exec,
    player: ids.PlayerId,
    command: Command,
) Exec.Error!?Rejection {
    return commandWith(notify.engineLookup(), exec, player, command);
}

/// `handleActivationCommand` with the passives' code from `lookup`, so tests can supply their
/// own. The command itself runs the engine's own abilities.
pub fn commandWith(
    lookup: *const Lookup,
    exec: *Exec,
    player: ids.PlayerId,
    command: Command,
) Exec.Error!?Rejection {
    const id = unitNamed(command);
    const view = exec.view();
    const unit = view.findUnit(id) orelse return .unit_not_found;
    if (unit.owner != player) {
        // A hidden Unit answers like a missing one, so Reserves cannot be probed (ADR-0012).
        const secret = view.roster == .closed and redaction.isHidden(unit);
        return if (secret) .unit_not_found else .unit_not_yours;
    }
    const reader: Reader = .{ .view = view, .arena = exec.arena };
    var start: Start = .{};
    switch (view.decisionTop().?) {
        .activation => {
            if (refusal(&reader, unit, command)) |why| return why;
            // The Unit forced to come next is coming: nothing names it from now on.
            try clearForced(exec);
            // No event may name a Closed Lists Unit before the command itself has shown it.
            const secret = view.roster == .closed and redaction.isHidden(unit);
            if (secret) return activateHidden(exec, id, command);
            try openTurn(exec, id);
            start.opened = true;
            try exec.pushResolution(.{ .activation = .{
                .unit = id,
                .stage = stageAfter(command, .before_action),
                .action = kindOf(command),
            } });
        },
        .unit_turn => |turn| {
            if (turn.unit != id) return .not_eligible_now;
            if (turnRefusal(&reader, unit, turn.stage, command)) |why| return why;
            // A further Batch is the same Action.
            start.further_batch = turn.stage == .in_action;
            try exec.pushResolution(.{ .activation = .{
                .unit = id,
                .stage = stageAfter(command, turn.stage),
                .action = kindOf(command),
            } });
        },
        else => return .wrong_decision,
    }
    return startThenPerform(lookup, exec, id, command, start);
}

pub fn handlePass(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const view = exec.view();
    if (view.decisionTop().? != .activation) return .pass_not_allowed;
    // R-114, R-115: the Unit forced to come next must.
    if (forcedNext(view) != null) return .pass_not_allowed;
    // 8.8: an Engaged Unit must fight.
    if (view.phase == .combat and eligibleUnit(view, player) != null) return .pass_not_allowed;
    if (extraTurn(view, player)) {
        try declineExtra(exec, player);
        return null;
    }
    try pass(exec, player);
    return null;
}

/// Whether the player's turn is an extra one, owed after an Activation of its own (Executor's
/// Will, R-164): the opponent has not passed, and the run has one left, this one. Only runs of
/// two are owed, so one owed is never the first of a run.
fn extraTurn(view: *const GameView, player: ids.PlayerId) bool {
    return view.activations_owed[player] == 1 and !view.players[1 - player].passed;
}

/// R-168: a Pass on an extra turn gives up only it: the turn goes over as after an Activation,
/// and the player has not Passed, so neither the Phase nor the First Player Marker hears of it.
fn declineExtra(exec: *Exec, player: ids.PlayerId) Exec.Error!void {
    try exec.emit(.{ .activations_owed_set = .{ .player = player, .count = 0 } });
    try exec.popDecision();
    try exec.pushDecision(.{ .activation = .{ .player = 1 - player } });
}

/// The Pass itself, also for a player who must (8.2.1). `phases.advance` hands over the turn
/// once whatever the second Pass sets off is answered.
pub fn pass(exec: *Exec, player: ids.PlayerId) Exec.Error!void {
    const view = exec.view();
    const first_to_pass = !view.players[1 - player].passed;
    const claims = view.phase == .movement or view.phase == .assault;
    if (first_to_pass and claims and !view.first_player_locked and view.first_player != player) {
        try exec.emit(.{ .first_player_set = .{ .player = player } });
    }
    try exec.emit(.{ .player_passed = .{ .player = player } });
    if (first_to_pass) return;
    // 8.9.4 order (R-098). What these ask is answered before `phases.advance` ends the Phase.
    try notify.notify(exec, .{ .phase_ending = .{ .round = view.round, .phase = view.phase } });
}

pub fn handleEndActivation(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const view = exec.view();
    const turn = switch (view.decisionTop().?) {
        .unit_turn => |turn| turn,
        else => return .wrong_decision,
    };
    assert(turn.player == player);
    // A Unit on the battlefield takes its Action first; Hold is one. One in Reserves that used
    // an ability there must Deploy (FAQ Raiders Roll: "nominated to deploy").
    const waiting = turn.stage == .before_action;
    if (waiting and !view.findUnit(turn.unit).?.destroyed) return .not_eligible_now;
    try endActivation(exec, turn.unit);
    return null;
}

/// The Unit Turn must be on top, unless the command that opens it is still running.
pub fn endActivation(exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    return endActivationWith(notify.engineLookup(), exec, unit);
}

/// An Action not yet reported resolves first: a Ranged Attack ended early, a failed Charge.
pub fn endActivationWith(lookup: *const Lookup, exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    if (pendingIndex(exec)) |index| {
        var waiting = exec.state.resolving[index].kind.activation;
        assert(waiting.unit == unit);
        waiting.ends = true;
        return setPending(exec, index, waiting);
    }
    // The clock may reach a Unit whose turn is gone (it was destroyed): nothing is left to end.
    const top = exec.view().decisionTop() orelse return;
    if (top != .unit_turn) return;
    const turn = top.unit_turn;
    assert(turn.unit == unit);
    return endTurn(lookup, exec, unit, turn.stage);
}

/// `reached` is how far the Unit Turn has got: a resuming Resolution knows it before the
/// Decision shows it. An `action_resolved` listener may ask, so an Action not yet reported
/// resolves in a Resolution of its own, which ends the Activation once that is answered.
fn endTurn(lookup: *const Lookup, exec: *Exec, unit: ids.UnitId, reached: Stage) Exec.Error!void {
    if (try unreported(exec, unit, reached)) |kind| {
        const reporting: ActivationResolution = .{ .unit = unit, .ends = true, .action = kind };
        return exec.pushResolution(.{ .activation = reporting });
    }
    // R-116: a Borrowed Action is no Activation: none ends, and the marker stays as it was.
    if (borrowing(exec.state) == unit) return exec.popDecision();
    const depth = exec.view().decisions.len;
    const ending: Trigger = .{ .activation_ending = .{ .unit = unit } };
    try notify.notifyFrom(lookup, exec, ending, .{});
    // What ends an Activation cannot wait for an answer.
    assert(exec.view().decisions.len == depth);
    try expiry.endActivation(exec, .plain);
    const phase = exec.view().phase;
    try exec.emit(.{ .activation_marked = .{ .unit = unit, .phase = phase } });
    const forced = try forceNext(exec, unit);
    try exec.popDecision();
    try exec.popDecision();
    const next = try nextPlayer(exec, exec.view().findUnit(unit).?.owner, forced);
    try exec.pushDecision(.{ .activation = .{ .player = next } });
    // A window this opens is answered before the next Unit activates.
    try expiry.endActivation(exec, .grants);
}

/// Who activates after a Unit of `player`'s: the owner of the Unit forced to come next (R-162),
/// else the player while it is owed Activations in a row (Executor's Will, R-164), else the
/// opponent unless that has passed.
fn nextPlayer(exec: *Exec, player: ids.PlayerId, forced: ?ids.PlayerId) Exec.Error!ids.PlayerId {
    const view = exec.view();
    const owed = view.activations_owed[player];
    if (owed > 0) {
        try exec.emit(.{ .activations_owed_set = .{ .player = player, .count = owed - 1 } });
    }
    if (forced) |owner| return owner;
    const other = 1 - player;
    if (view.players[other].passed) return player;
    if (owed > 1 and !view.players[player].passed) return player;
    return other;
}

/// R-116: whether `unit` may take a Borrowed Action now: another Unit's Unit Turn is open, none
/// borrowed already, and the Unit has an action of the Phase to take.
pub fn canBorrow(view: *const GameView, unit: ids.UnitId) bool {
    var active: ?ids.UnitId = null;
    for (view.decisions) |decision| {
        if (decision != .unit_turn) continue;
        // A second Unit's Unit Turn is a Borrowed Action under way.
        if (active != null and active.? != decision.unit_turn.unit) return false;
        active = decision.unit_turn.unit;
    }
    return canBorrowFrom(view, active orelse return false, unit);
}

/// `canBorrow` with `active` the Unit being Activated: at the `activation` Decision, a use for
/// the Unit about to activate opens its Unit Turn before it borrows (`commandWith`).
pub fn canBorrowFrom(view: *const GameView, active: ids.UnitId, unit: ids.UnitId) bool {
    if (active == unit) return false;
    const found = view.findUnit(unit) orelse return false;
    if (!found.onBattlefield()) return false;
    return switch (view.phase) {
        .movement, .assault => true,
        .combat => engaged(view, unit),
        .scoring => false,
    };
}

/// R-116: a Unit Turn for `unit` on top of the active Unit's, for one action. No Activation
/// starts or ends with it, the Unit uses no Active Ability, and what `borrowed` says follows.
/// The caller's check asks `canBorrow`.
pub fn borrow(exec: *Exec, unit: ids.UnitId, borrowed: Borrowed) Exec.Error!void {
    const view = exec.view();
    assert(canBorrow(view, unit));
    assert(borrowing(exec.state) == null);
    const found = view.findUnit(unit).?;
    var held = borrowed;
    held.fired_before = @intCast(@min(found.weapons_fired.len, std.math.maxInt(u8)));
    // It resumes once the Unit Turn above it is gone.
    try exec.pushResolution(.{ .activation = .{ .unit = unit, .borrowed = held } });
    try exec.pushDecision(.{ .unit_turn = .{
        .player = found.owner,
        .unit = unit,
        .stage = .before_action,
    } });
}

/// The Unit taking a Borrowed Action: what follows it waits until its Unit Turn is gone.
pub fn borrowing(state: *const State) ?ids.UnitId {
    for (state.resolving) |resolution| {
        if (resolution.kind != .activation) continue;
        if (resolution.kind.activation.borrowed != null) return resolution.kind.activation.unit;
    }
    return null;
}

/// What follows a Borrowed Action, its Unit Turn gone.
fn afterBorrowed(
    lookup: *const Lookup,
    exec: *Exec,
    unit: ids.UnitId,
    borrowed: Borrowed,
) Exec.Error!void {
    const found = exec.view().findUnit(unit) orelse return;
    // R-163: what it fired then does not stop it firing in an Activation of its own.
    if (found.weapons_fired.len > borrowed.fired_before) {
        try exec.emit(.{ .weapons_fired_cut = .{ .unit = unit, .count = borrowed.fired_before } });
    }
    if (borrowed.non_lethal == 0) return;
    if (!exec.view().findUnit(unit).?.onBattlefield()) return;
    var ctx: Ctx = .{
        .exec = exec,
        .reader = .{ .view = exec.view(), .arena = exec.arena },
        .player = borrowed.player,
        .ability = borrowed.ability,
        .resolving_floor = exec.state.resolving.len,
        .lookup = lookup,
    };
    try ctx.nonLethalDamage(unit, borrowed.non_lethal);
}

/// The owner of the Unit that must be Activated after `ended`, if one must: one an ability named
/// while it may still be (R-115), whoever's it is, else a Summoned Unit of its parent's (R-114).
/// An ability's choice comes first (R-159).
fn forceNext(exec: *Exec, ended: ids.UnitId) Exec.Error!?ids.PlayerId {
    const view = exec.view();
    if (view.next_activation) |named| {
        if (mayActivateNow(view, named)) return view.findUnit(named).?.owner;
        try exec.emit(.{ .next_activation_set = .{ .unit = null } });
    }
    const summoned = summonedAfter(view, ended) orelse return null;
    try exec.emit(.{ .next_activation_set = .{ .unit = summoned } });
    return view.findUnit(summoned).?.owner;
}

/// A Summoned Unit still to activate whose parent is `ended`, or the parent of `ended`: several
/// summoned by one parent follow it one after another.
fn summonedAfter(view: *const GameView, ended: ids.UnitId) ?ids.UnitId {
    const parent = summon.parentOf(view.findUnit(ended).?) orelse ended;
    const found = view.findUnit(parent) orelse return null;
    if (!found.onBattlefield()) return null;
    for (view.units) |unit| {
        if (summon.parentOf(&unit) != parent) continue;
        if (mayActivateNow(view, unit.id)) return unit.id;
    }
    return null;
}

/// `endActivation` for an Action that may have left Reaction Windows open: the Activation ends
/// when the command's Resolution resumes, so the Active Player stays who it was until then.
/// Without such a Resolution it ends at once.
pub fn endAfterAction(exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    for (exec.state.resolving, 0..) |resolution, index| {
        if (resolution.kind != .activation) continue;
        var waiting = resolution.kind.activation;
        // Beneath a Borrowed Action wait the active Unit's and the one for what follows it.
        if (waiting.borrowed != null or waiting.unit != unit) {
            assert(borrowing(exec.state) == unit);
            continue;
        }
        waiting.ends = true;
        return setPending(exec, index, waiting);
    }
    try endActivation(exec, unit);
}

/// The clock's own command for the Unit was refused, after its Triggers ran: as
/// `performDeferred` does, it is forfeited and no Action resolves. The Activation ends once
/// whatever those Triggers asked is answered.
pub fn forfeit(exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    const index = activationIndex(exec, unit) orelse return endActivation(exec, unit);
    var waiting = exec.state.resolving[index].kind.activation;
    waiting.action = null;
    waiting.deferred = null;
    waiting.ends = true;
    try setPending(exec, index, waiting);
}

/// The Action of the Unit Turn on top is fully resolved. With nothing left for the player to
/// do, the Activation ends (R-053).
pub fn finishAction(exec: *Exec) Exec.Error!void {
    if (pendingIndex(exec)) |index| {
        var waiting = exec.state.resolving[index].kind.activation;
        waiting.stage = .after_action;
        return setPending(exec, index, waiting);
    }
    const turn = exec.view().decisionTop().?.unit_turn;
    // Only a Ranged Attack stays in its Action from one command to the next.
    try endAction(exec, turn.unit, .ranged_attack);
}

/// R-101: an ability used "instead of performing an action" is the Unit's Action: it starts
/// (ending `until_action` Effects, R-100) and resolves. Its `check` refuses once the Action is
/// spent (`actionTaken`).
pub fn consumeAction(lookup: *const Lookup, exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    assert(!actionTaken(exec.view(), unit));
    try startAction(lookup, exec, unit, .ability);
    try endAction(exec, unit, .ability);
}

/// Whether the Unit's Activation is past the start of its Action.
pub fn actionTaken(view: *const GameView, unit: ids.UnitId) bool {
    var index = view.decisions.len;
    while (index > 0) {
        index -= 1;
        switch (view.decisions[index]) {
            .unit_turn => |turn| if (turn.unit == unit) return turn.stage != .before_action,
            else => {},
        }
    }
    return false;
}

/// The Unit's Action is over: its Activation's Resolution moves the Unit Turn on, and fires
/// `action_resolved`, when it resumes.
fn endAction(exec: *Exec, unit: ids.UnitId, kind: ActionKind) Exec.Error!void {
    if (activationIndex(exec, unit)) |index| {
        var waiting = exec.state.resolving[index].kind.activation;
        waiting.stage = .after_action;
        waiting.action = waiting.action orelse kind;
        return setPending(exec, index, waiting);
    }
    // Outside a command of the Unit's own (a Ranged Attack's last window answered).
    try exec.pushResolution(.{ .activation = .{ .unit = unit, .action = kind } });
}

/// Whether `unit` may be Activated now. The view must load as a board.
pub fn unitMayActivate(view: *const GameView, unit: ids.UnitId) bool {
    if (forcedNext(view)) |forced| return forced == unit;
    if (waitsForParent(view, unit)) return false;
    return mayActivateNow(view, unit);
}

/// The Unit that must be Activated next (R-114, R-115), while it still may be.
pub fn forcedNext(view: *const GameView) ?ids.UnitId {
    const next = view.next_activation orelse return null;
    return if (mayActivateNow(view, next)) next else null;
}

/// Nothing names the Unit forced to come next any longer.
pub fn clearForced(exec: *Exec) Exec.Error!void {
    if (exec.view().next_activation == null) return;
    try exec.emit(.{ .next_activation_set = .{ .unit = null } });
}

/// Once the Phase or the Round is over, no Unit is forced to activate next and no player is owed
/// Activations in a row.
pub fn clearOrder(exec: *Exec) Exec.Error!void {
    try clearForced(exec);
    for (0..ids.player_count) |index| {
        const player: ids.PlayerId = @intCast(index);
        if (exec.view().activations_owed[player] == 0) continue;
        try exec.emit(.{ .activations_owed_set = .{ .player = player, .count = 0 } });
    }
}

/// R-114: a Summoned Unit activates only right after its parent, while that is on the
/// battlefield.
fn waitsForParent(view: *const GameView, unit: ids.UnitId) bool {
    const parent = summon.parentOf(view.findUnit(unit) orelse return false) orelse return false;
    const found = view.findUnit(parent) orelse return false;
    return found.onBattlefield();
}

/// Whether `unit` may be Activated now, were nothing forced to come first.
fn mayActivateNow(view: *const GameView, unit: ids.UnitId) bool {
    const found = view.findUnit(unit) orelse return false;
    if (found.destroyed or view.players[found.owner].passed) return false;
    if (found.activated_in == view.phase or morph.barred(found)) return false;
    return switch (view.phase) {
        .movement => found.deployed or affordable(view, found),
        .assault => found.onBattlefield(),
        .combat => found.onBattlefield() and engaged(view, unit),
        .scoring => false,
    };
}

/// The player's eligible Unit with the lowest id: `units` ascend by id.
pub fn eligibleUnit(view: *const GameView, player: ids.PlayerId) ?ids.UnitId {
    for (view.units) |unit| {
        if (unit.owner == player and unitMayActivate(view, unit.id)) return unit.id;
    }
    return null;
}

pub fn @"resume"(exec: *Exec, resolution: *ActivationResolution) Exec.Error!void {
    return resumeWith(notify.engineLookup(), exec, resolution);
}

/// Each step pushes the Resolution again beneath what it may ask, so that the next resumes
/// once that is answered.
pub fn resumeWith(
    lookup: *const Lookup,
    exec: *Exec,
    resolution: *ActivationResolution,
) Exec.Error!void {
    if (resolution.borrowed) |borrowed| {
        return afterBorrowed(lookup, exec, resolution.unit, borrowed);
    }
    if (resolution.deferred) |command| {
        var later = resolution.*;
        later.deferred = null;
        try exec.pushResolution(.{ .activation = later });
        return performDeferred(exec, resolution.unit, command);
    }
    if (resolution.action) |kind| {
        if (resolution.ends or resolution.stage == .after_action) {
            var later = resolution.*;
            later.action = null;
            // Reported: whatever ends the Activation must not report it again.
            later.stage = .after_action;
            try exec.pushResolution(.{ .activation = later });
            return resolveAction(lookup, exec, resolution.unit, kind);
        }
    }
    const top = exec.view().decisionTop() orelse return;
    // The Action may have ended the Activation itself.
    if (top != .unit_turn or top.unit_turn.unit != resolution.unit) return;
    const turn = top.unit_turn;
    const later = @backingInt(resolution.stage) > @backingInt(turn.stage);
    const reached = if (later) resolution.stage else turn.stage;
    if (resolution.ends) return endTurn(lookup, exec, resolution.unit, reached);
    try advanceTurn(lookup, exec, turn, reached);
}

/// `stage` is never behind the Unit Turn's.
fn advanceTurn(
    lookup: *const Lookup,
    exec: *Exec,
    turn: Decision.UnitTurn,
    stage: Stage,
) Exec.Error!void {
    assert(@backingInt(stage) >= @backingInt(turn.stage));
    const gone = exec.view().findUnit(turn.unit).?.destroyed;
    // A Borrowed Action allows no ability after it either.
    const borrowed = borrowing(exec.state) == turn.unit;
    var next = turn;
    next.stage = stage;
    if (gone or (stage == .after_action and (borrowed or !try hasAbility(exec, next)))) {
        return endTurn(lookup, exec, turn.unit, stage);
    }
    if (stage == turn.stage) return;
    try exec.popDecision();
    try exec.pushDecision(.{ .unit_turn = next });
}

/// `turn` as it is about to stand: the Decision on the stack may not show the action taken yet,
/// and an ability that comes instead of it must not hold the Unit Turn open.
fn hasAbility(exec: *Exec, turn: Decision.UnitTurn) Exec.Error!bool {
    var view = exec.view().*;
    const decisions = try exec.arena.dupe(Decision, view.decisions);
    assert(decisions[decisions.len - 1].unit_turn.unit == turn.unit);
    decisions[decisions.len - 1] = .{ .unit_turn = turn };
    view.decisions = decisions;
    const usable = ability_queries.usableAbilities(exec.arena, &view, turn.unit) catch |err| {
        // The server's own view loads and holds the Unit.
        if (err == error.OutOfMemory) return error.OutOfMemory;
        unreachable;
    };
    return usable.len > 0;
}

fn openTurn(exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    const player = exec.view().findUnit(unit).?.owner;
    try exec.emit(.{ .unit_activated = .{ .unit = unit } });
    try exec.pushDecision(.{ .unit_turn = .{
        .player = player,
        .unit = unit,
        .stage = .before_action,
    } });
}

/// What starts with a command: the Activation, the Action.
const Start = struct {
    opened: bool = false,
    further_batch: bool = false,
};

/// The Triggers of the Activation and the Action starting, then the command. When one of them
/// asks a Decision, the command waits for the answer (`deferCommand`).
fn startThenPerform(
    lookup: *const Lookup,
    exec: *Exec,
    unit: ids.UnitId,
    command: Command,
    start: Start,
) Exec.Error!?Rejection {
    const opened = exec.state.*;
    const opened_events = exec.events.items.len;
    const depth = exec.view().decisions.len;
    if (start.opened) {
        const started: Trigger = .{ .activation_started = .{ .unit = unit } };
        try notify.notifyFrom(lookup, exec, started, .{});
    }
    if (kindOf(command)) |kind| {
        if (!start.further_batch) try startAction(lookup, exec, unit, kind);
    }
    if (exec.view().decisions.len == depth) return perform(exec, command);
    return deferCommand(exec, .{ .state = opened, .event_count = opened_events }, unit, command);
}

/// The game just before the command's Triggers.
const Snapshot = struct {
    state: State,
    event_count: usize,
};

/// The command is judged now against the game as it was before its Triggers (a refusal drops
/// the lot), then kept for its Activation's Resolution to run once the answer is in. The State
/// is a value whose slices events replace, never write, so a copy restores it.
fn deferCommand(
    exec: *Exec,
    before: Snapshot,
    unit: ids.UnitId,
    command: Command,
) Exec.Error!?Rejection {
    const asked = exec.state.*;
    const said = try exec.arena.dupe(Event, exec.events.items[before.event_count..]);
    exec.state.* = before.state;
    exec.events.shrinkRetainingCapacity(before.event_count);
    const refused = try perform(exec, command);
    exec.state.* = asked;
    exec.events.shrinkRetainingCapacity(before.event_count);
    try exec.events.appendSlice(exec.arena, said);
    if (refused) |why| return why;
    const index = activationIndex(exec, unit).?;
    var waiting = exec.state.resolving[index].kind.activation;
    waiting.deferred = try kept_command.owned(exec.arena, command);
    try setPending(exec, index, waiting);
    return null;
}

/// The answer may have changed the game: a command no longer possible is forfeited, as the
/// clock forfeits an attack that cannot be made, and no Action resolves. A refusal can come
/// after the first event (a Move an ability makes, once it is paid for and used): the game
/// goes back to how it stood before the command, as `step` does with a refused one.
fn performDeferred(exec: *Exec, unit: ids.UnitId, command: Command) Exec.Error!void {
    const top = exec.view().decisionTop();
    const turn_open = top != null and top.? == .unit_turn and top.?.unit_turn.unit == unit;
    const before = exec.state.*;
    const event_count = exec.events.items.len;
    const refused: ?Rejection = if (turn_open) try perform(exec, command) else .not_eligible_now;
    const why = refused orelse return;
    exec.state.* = before;
    exec.events.shrinkRetainingCapacity(event_count);
    log.warn("{t} of Unit {d} forfeited after its Triggers: {t}", .{ command, unit, why });
    const index = activationIndex(exec, unit) orelse return;
    var waiting = exec.state.resolving[index].kind.activation;
    waiting.action = null;
    try setPending(exec, index, waiting);
}

/// A Move Action a card gives besides the Unit's own (Go! Go! Go!), of at most `distance_max`
/// (1/100 inch): it starts and resolves like any Action (R-100), and the Unit Turn stays where
/// it was. A refused Move refuses the command (`ctx.rejected`).
pub fn extraMove(
    ctx: *Ctx,
    unit: ids.UnitId,
    path: LeaderPath,
    distance_max: i32,
) Exec.Error!void {
    try startAction(ctx.lookup, ctx.exec, unit, .move);
    if (try ctx.performMove(unit, path, distance_max) != null) return;
    try resolveAction(ctx.lookup, ctx.exec, unit, .move);
}

/// R-100: declaring an Action ends the Unit's `until_action` Effects. A hidden Unit's Action
/// starts before it is shown, so nothing hears of it.
fn startAction(
    lookup: *const Lookup,
    exec: *Exec,
    unit: ids.UnitId,
    kind: ActionKind,
) Exec.Error!void {
    const view = exec.view();
    if (view.roster == .closed and redaction.isHidden(view.findUnit(unit).?)) return;
    try expiry.endUntilAction(exec, unit);
    const started: Trigger = .{ .action_started = .{ .unit = unit, .action = kind } };
    try notify.notifyFrom(lookup, exec, started, .{});
}

/// Every Action, Hold included (FAQ). A Destroyed Unit's Action resolves with nobody to hear.
fn resolveAction(
    lookup: *const Lookup,
    exec: *Exec,
    unit: ids.UnitId,
    kind: ActionKind,
) Exec.Error!void {
    if (exec.view().findUnit(unit).?.destroyed) return;
    const resolved: Trigger = .{ .action_resolved = .{ .unit = unit, .action = kind } };
    try notify.notifyFrom(lookup, exec, resolved, .{});
}

/// The Action the Unit has not reported resolved yet, taken off its Resolution: one that
/// waits to report it, else a Ranged Attack still between Batches at `reached`.
fn unreported(exec: *Exec, unit: ids.UnitId, reached: Stage) Exec.Error!?ActionKind {
    if (activationIndex(exec, unit)) |index| {
        var waiting = exec.state.resolving[index].kind.activation;
        if (waiting.action) |kind| {
            if (waiting.deferred != null) return null;
            waiting.action = null;
            try setPending(exec, index, waiting);
            return kind;
        }
    }
    return if (reached == .in_action) .ranged_attack else null;
}

/// The topmost Resolution of the Unit's Activation.
fn activationIndex(exec: *const Exec, unit: ids.UnitId) ?usize {
    var index = exec.state.resolving.len;
    while (index > 0) {
        index -= 1;
        const resolution = exec.state.resolving[index];
        if (resolution.kind != .activation) continue;
        const waiting = resolution.kind.activation;
        if (waiting.unit == unit and waiting.borrowed == null) return index;
    }
    return null;
}

/// Runs the command first, so that it reveals the Unit, then puts the Unit Turn beneath
/// whatever the command left waiting.
fn activateHidden(exec: *Exec, unit: ids.UnitId, command: Command) Exec.Error!?Rejection {
    const mark = try beginHidden(exec, unit, stageAfter(command, .before_action));
    if (try perform(exec, command)) |why| return why;
    if (redaction.isHidden(exec.view().findUnit(unit).?)) return .not_eligible_now;
    try openHidden(exec, mark);
    return null;
}

/// Where the stacks stood before the command.
const Mark = struct {
    decision_count: usize,
    resolution_count: usize,
};

/// Starts the Activation without naming the Unit, so that Reactions to the command count in it.
fn beginHidden(exec: *Exec, unit: ids.UnitId, stage: Stage) Exec.Error!Mark {
    const mark: Mark = .{
        .decision_count = exec.view().decisions.len,
        .resolution_count = exec.state.resolving.len,
    };
    const player = exec.view().findUnit(unit).?.owner;
    try exec.emit(.{ .activation_started = .{ .player = player } });
    try exec.pushResolution(.{ .activation = .{ .unit = unit, .stage = stage, .pending = true } });
    return mark;
}

fn openHidden(exec: *Exec, mark: Mark) Exec.Error!void {
    var lifted: [applying.decision_stack_depth_max]Decision = undefined;
    const count = exec.view().decisions.len - mark.decision_count;
    @memcpy(lifted[0..count], exec.view().decisions[mark.decision_count..]);
    for (0..count) |_| try exec.popDecision();
    var waiting = exec.state.resolving[mark.resolution_count].kind.activation;
    waiting.pending = false;
    const above = exec.state.resolving[mark.resolution_count + 1 ..];
    const later = try exec.arena.dupe(Resolution, above);
    exec.state.resolving = exec.state.resolving[0..mark.resolution_count];
    try exec.pushDecision(.{ .unit_turn = .{
        .player = exec.view().findUnit(waiting.unit).?.owner,
        .unit = waiting.unit,
        .stage = .before_action,
    } });
    try exec.pushResolution(.{ .activation = waiting });
    for (lifted[0..count]) |decision| try exec.pushDecision(decision);
    const held = exec.state.resolving;
    const resolving = try std.mem.concat(exec.arena, Resolution, &.{ held, later });
    // Each now has the Unit Turn beneath it too.
    for (resolving[held.len..]) |*resolution| resolution.waits_on_depth += 1;
    exec.state.resolving = resolving;
    // A hidden Unit's command ran first: what this asks is answered after it.
    try notify.notify(exec, .{ .activation_started = .{ .unit = waiting.unit } });
}

fn pendingIndex(exec: *const Exec) ?usize {
    for (exec.state.resolving, 0..) |resolution, index| {
        if (resolution.kind == .activation and resolution.kind.activation.pending) return index;
    }
    return null;
}

fn setPending(exec: *Exec, index: usize, waiting: ActivationResolution) Exec.Error!void {
    const resolving = try exec.arena.dupe(Resolution, exec.state.resolving);
    resolving[index].kind = .{ .activation = waiting };
    exec.state.resolving = resolving;
}

/// Why `unit` cannot be Activated by `command`, or null.
fn refusal(reader: *const Reader, unit: *const Unit, command: Command) ?Rejection {
    const view = reader.view;
    if (unit.activated_in == view.phase) return .already_activated;
    if (forcedNext(view)) |forced| {
        if (forced != unit.id) return .not_eligible_now;
    }
    if (!unit.deployed and view.phase != .movement) return .unit_in_reserves;
    if (!unitMayActivate(view, unit.id)) {
        if (view.phase == .combat) return .unit_not_engaged;
        if (!unit.deployed and !unit.destroyed) return .not_enough_supply;
        return .not_eligible_now;
    }
    return actionRefusal(reader, unit, command);
}

fn turnRefusal(
    reader: *const Reader,
    unit: *const Unit,
    stage: Stage,
    command: Command,
) ?Rejection {
    // The ability's own file says when in a turn it may be used.
    if (command == .use_ability) return null;
    const another_batch = stage == .in_action and command == .ranged_attack;
    if (stage != .before_action and !another_batch) return .not_eligible_now;
    return actionRefusal(reader, unit, command);
}

fn actionRefusal(reader: *const Reader, unit: *const Unit, command: Command) ?Rejection {
    const view = reader.view;
    const kind = kindOf(command) orelse return null;
    // A Mission's Actions are Assault Actions in place of a standard one.
    if (command == .mission_action) {
        if (view.phase != .assault) return .not_eligible_now;
    } else if (std.mem.findScalar(ActionKind, actions.actionsInPhase(view.phase), kind) == null) {
        return .not_eligible_now;
    }
    if (kind == .deploy) return if (unit.deployed) .not_eligible_now else null;
    if (!unit.deployed) return .unit_in_reserves;
    // 8.5.4.
    const barred = kind == .ranged_attack or kind == .charge;
    if (barred and disengagePenalty(reader, unit.id)) return .not_eligible_now;
    return null;
}

/// Null for an ability, which is not an Action.
fn kindOf(command: Command) ?ActionKind {
    return switch (command) {
        .deploy => .deploy,
        .move => .move,
        .disengage => .disengage,
        .hold => .hold,
        .run => .run,
        .ranged_attack => .ranged_attack,
        .declare_charge => .charge,
        .close_combat_attack => .close_combat_attack,
        .mission_action => |action| if (action.kind == .gather) .gather else .sabotage,
        .use_ability => null,
        else => unreachable,
    };
}

fn unitNamed(command: Command) ids.UnitId {
    return switch (command) {
        inline .deploy,
        .move,
        .disengage,
        .hold,
        .run,
        .ranged_attack,
        .close_combat_attack,
        .use_ability,
        .declare_charge,
        .mission_action,
        => |payload| payload.unit,
        else => unreachable,
    };
}

fn stageAfter(command: Command, now: Stage) Stage {
    return switch (command) {
        .use_ability => now,
        // Further Batches follow; `finishAction` ends the Action.
        .ranged_attack => .in_action,
        else => .after_action,
    };
}

fn perform(exec: *Exec, command: Command) Exec.Error!?Rejection {
    return switch (command) {
        .deploy => |path| movement.deploy(exec, path.unit, path),
        .move => |path| movement.move(exec, path.unit, path),
        .disengage => |path| movement.disengage(exec, path.unit, path),
        .run => |path| movement.run(exec, path.unit, path),
        .hold => |held| movement.hold(exec, held.unit),
        .ranged_attack => |attack| ranged_attack.batch(exec, attack),
        .close_combat_attack => |attack| close_combat.attack(exec, attack),
        .declare_charge => |declared| charge.declare(exec, declared),
        .mission_action => |action| mission_action.handle(exec, action),
        .use_ability => |used| useAbility(exec, used),
        else => unreachable,
    };
}

fn useAbility(exec: *Exec, used: Command.UseAbility) Exec.Error!?Rejection {
    if (builtin.is_test) {
        if (test_use) |run| return run(exec, used);
    }
    return use.handleUse(exec, used);
}

/// 8.3.2: a Unit in Reserves can only be fielded within the Available Supply.
fn affordable(view: *const GameView, unit: *const Unit) bool {
    // Supply is read from the cards alone; nothing is allocated.
    const reader: Reader = .{ .view = view, .arena = .failing };
    const available = supply.availableSupply(&reader, unit.owner) orelse return true;
    return supply.poolSupply(&reader, unit.id) <= available;
}

/// `unitMayActivate` has no allocator to take: the Board is built on the stack.
fn engaged(view: *const GameView, unit: ids.UnitId) bool {
    // Hard limit: a full Board, with room for the list of Bodies to grow.
    const board_bytes_max = 4 * geometry.limits.board_model_count_max * @sizeOf(geometry.Body);
    var buffer: [board_bytes_max]u8 align(@alignOf(geometry.Body)) = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    const reader: Reader = .{ .view = view, .arena = fixed.allocator() };
    return reader.engaged(unit);
}

const hidden_setup: @import("../setup.zig").Setup = .{
    .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
    .units = &.{
        .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
    },
    .roster = .closed,
};

const revealed: Unit = .{
    .id = 1,
    .owner = 0,
    .profile = .marine,
    .deployed = true,
    .models = &.{.{
        .position = .{ .x = 500, .y = 500 },
        .base = .{ .circle = .{ .radius = 63 } },
        .damage = 0,
    }},
};

fn hiddenGame(arena: std.mem.Allocator) !@import("../state.zig").State {
    return @import("../game.zig").handBuiltGame(arena, hidden_setup, .current, 42);
}

test "only under Closed Lists does a first Deploy activate without naming the Unit" {
    for ([_]GameView.Roster{ .open, .closed }) |roster| {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        var setup = hidden_setup;
        setup.roster = roster;
        const game = @import("../game.zig");
        var state = try game.handBuiltGame(arena.allocator(), setup, .current, 42);
        var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
        const deploy: Command = .{ .deploy = .{ .unit = 1, .to = .{ .x = 500, .y = 500 } } };
        // Whatever the Deploy itself answers, the Activation has started by then.
        _ = try handleActivationCommand(&exec, 0, deploy);
        const started = exec.events.items[0];
        if (roster == .open) {
            try std.testing.expectEqual(1, started.unit_activated.unit);
        } else {
            try std.testing.expectEqual(0, started.activation_started.player);
        }
    }
}

test "R-076 a hidden Unit's Activation resets Reactions before its Action, not after" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try hiddenGame(arena.allocator());
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    state.public.players[1].reaction_used = true;
    const mark = try beginHidden(&exec, 1, .after_action);
    try std.testing.expect(!state.public.players[1].reaction_used);
    try std.testing.expectEqual(0, state.public.active_player.?);
    // The Action reveals the Unit, is reacted to and leaves a Choice waiting.
    try exec.emit(.{ .unit_deployed = revealed });
    state.public.players[1].reaction_used = true;
    try exec.pushResolution(.{ .scoring = .{} });
    try exec.pushDecision(.{ .choice = .{ .player = 1, .option_count = 1, .option_default = 0 } });
    try openHidden(&exec, mark);
    try std.testing.expect(state.public.players[1].reaction_used);
    const decisions = exec.view().decisions;
    try std.testing.expectEqual(1, decisions[1].unit_turn.unit);
    try std.testing.expectEqual(1, decisions[2].choice.player);
    try std.testing.expect(state.resolving[0].kind == .activation);
    try std.testing.expectEqual(3, state.resolving[0].waits_on_depth);
    try std.testing.expectEqual(3, state.resolving[1].waits_on_depth);
}

test "an Action may end or finish a hidden Unit's Activation before its Unit Turn opens" {
    for ([_]bool{ true, false }) |ends| {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        var state = try hiddenGame(arena.allocator());
        var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
        const mark = try beginHidden(&exec, 1, .in_action);
        try exec.emit(.{ .unit_deployed = revealed });
        if (ends) try endActivation(&exec, 1) else try finishAction(&exec);
        try openHidden(&exec, mark);
        // The Batch's Action is reported in a Resolution of its own.
        for (0..4) |_| {
            if (state.resolving.len == 0) break;
            var waiting = exec.popResolution().kind.activation;
            try @"resume"(&exec, &waiting);
        }
        try std.testing.expectEqual(0, state.resolving.len);
        try std.testing.expectEqual(.movement, state.public.units[0].activated_in.?);
        try std.testing.expectEqual(1, state.public.decisionTop().?.activation.player);
    }
}

test "HITS a hidden Unit's ability queues beneath a window it opened stay above the Activation" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try hiddenGame(arena.allocator());
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    const mark = try beginHidden(&exec, 1, .after_action);
    try exec.emit(.{ .unit_deployed = revealed });
    // The ability starts running above the Activation, opens a window, then queues HITS.
    var ctx: @import("../abilities/ctx.zig").Ctx = .{
        .exec = &exec,
        .reader = .{ .view = exec.view(), .arena = exec.arena },
        .player = 0,
        .ability = .stimpack,
        .resolving_floor = state.resolving.len,
    };
    try exec.pushResolution(.{ .scoring = .{} });
    try exec.pushDecision(.{ .choice = .{ .player = 1, .option_count = 1, .option_default = 0 } });
    try ctx.hits(.{ .unit = 1, .count = 1, .damage = 1 });
    try openHidden(&exec, mark);
    const resolving = state.resolving;
    try std.testing.expect(resolving[0].kind == .activation);
    try std.testing.expect(resolving[1].kind == .hits);
    try std.testing.expect(resolving[2].kind == .scoring);
    // Due once the window is answered and the Unit Turn is on top.
    try std.testing.expectEqual(3, resolving[1].waits_on_depth);
    try std.testing.expectEqual(3, exec.view().decisions.len);
}

test {
    _ = @import("activation_test.zig");
    _ = kept_command;
}
