//! Whose turn it is within a Phase: activating a Unit, passing, ending an Activation.
//!
//! The `activation` Decision stays at the bottom of the stack for the whole Phase; a Unit Turn
//! sits on it while a Unit is Activated, and everything the Action asks sits above that.

const std = @import("std");
const assert = std.debug.assert;
const ids = @import("../ids.zig");
const actions = @import("../action.zig");
const applying = @import("../apply.zig");
const geometry = @import("../geometry.zig");
const redaction = @import("../view_redaction.zig");
const scene = @import("../query/scene.zig");
const supply = @import("../rules/supply.zig");
const ability_queries = @import("../query/abilities.zig");
const movement = @import("../actions/movement.zig");
const charge = @import("../actions/charge.zig");
const ranged_attack = @import("../actions/ranged_attack.zig");
const close_combat = @import("../actions/close_combat.zig");
const mission_action = @import("../actions/mission_action.zig");
const use = @import("../abilities/use.zig");
const ActionKind = actions.ActionKind;
const Command = @import("../command.zig").Command;
const Decision = @import("../decision.zig").Decision;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Resolution = @import("../resolution.zig").Resolution;
const Unit = @import("../unit.zig").Unit;
const Stage = Decision.UnitTurn.Stage;

/// Waits for what an Action or ability asks, then moves the Unit Turn on.
pub const ActivationResolution = struct {
    unit: ids.UnitId,
    /// The stage the Unit Turn reaches; it never goes back.
    stage: Stage = .after_action,
};

/// `step` sends it every command that names a Unit's Action or ability, at `activation` and at
/// `unit_turn`.
pub fn handleActivationCommand(
    exec: *Exec,
    player: ids.PlayerId,
    command: Command,
) Exec.Error!?Rejection {
    const id = unitNamed(command);
    const view = exec.view();
    const unit = view.findUnit(id) orelse return .unit_not_found;
    if (unit.owner != player) return .unit_not_yours;
    switch (view.decisionTop().?) {
        .activation => {
            if (refusal(view, unit, command)) |why| return why;
            // No event may name a Closed Lists Unit before the command itself has shown it.
            if (redaction.isHidden(unit)) return activateHidden(exec, id, command);
            try openTurn(exec, id);
            try exec.pushResolution(.{ .activation = .{
                .unit = id,
                .stage = stageAfter(command, .before_action),
            } });
        },
        .unit_turn => |turn| {
            if (turn.unit != id) return .not_eligible_now;
            if (turnRefusal(view, unit, turn.stage, command)) |why| return why;
            try exec.pushResolution(.{ .activation = .{
                .unit = id,
                .stage = stageAfter(command, turn.stage),
            } });
        },
        else => return .wrong_decision,
    }
    return perform(exec, command);
}

pub fn handlePass(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const view = exec.view();
    if (view.decisionTop().? != .activation) return .pass_not_allowed;
    // 8.8: an Engaged Unit must fight.
    if (view.phase == .combat and eligibleUnit(view, player) != null) return .pass_not_allowed;
    try pass(exec, player);
    return null;
}

/// The Pass itself, also for a player who must (8.2.1). `phases.advance` hands over the turn.
pub fn pass(exec: *Exec, player: ids.PlayerId) Exec.Error!void {
    const view = exec.view();
    const first = !view.players[1 - player].passed;
    const claims = view.phase == .movement or view.phase == .assault;
    if (first and claims and !view.first_player_locked and view.first_player != player) {
        try exec.emit(.{ .first_player_set = .{ .player = player } });
    }
    try exec.emit(.{ .player_passed = .{ .player = player } });
}

pub fn handleEndActivation(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const view = exec.view();
    const turn = switch (view.decisionTop().?) {
        .unit_turn => |turn| turn,
        else => return .wrong_decision,
    };
    assert(turn.player == player);
    // A Unit on the battlefield takes its Action first; Hold is one.
    const waiting = turn.stage == .before_action;
    if (waiting and view.findUnit(turn.unit).?.onBattlefield()) return .not_eligible_now;
    try endActivation(exec, turn.unit);
    return null;
}

/// The Unit Turn must be on top.
pub fn endActivation(exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    assert(exec.view().decisionTop().?.unit_turn.unit == unit);
    try dropActivationEffects(exec);
    const phase = exec.view().phase;
    try exec.emit(.{ .activation_marked = .{ .unit = unit, .phase = phase } });
    try exec.popDecision();
    const player = exec.view().decisionTop().?.activation.player;
    const other = 1 - player;
    try exec.popDecision();
    const next = if (exec.view().players[other].passed) player else other;
    try exec.pushDecision(.{ .activation = .{ .player = next } });
}

/// The Action of the Unit Turn on top is fully resolved. With nothing left for the player to
/// do, the Activation ends (R-053).
pub fn finishAction(exec: *Exec) Exec.Error!void {
    const turn = exec.view().decisionTop().?.unit_turn;
    try advanceTurn(exec, turn, .after_action);
}

/// Whether `unit` may be Activated now. The view must load as a board.
pub fn unitMayActivate(view: *const GameView, unit: ids.UnitId) bool {
    const found = view.findUnit(unit) orelse return false;
    if (found.destroyed or view.players[found.owner].passed) return false;
    if (found.activated_in == view.phase) return false;
    return switch (view.phase) {
        .movement => found.deployed or affordable(view, found),
        .assault => found.onBattlefield(),
        .combat => found.onBattlefield() and engaged(view, found),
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
    const top = exec.view().decisionTop() orelse return;
    // The Action may have ended the Activation itself.
    if (top != .unit_turn or top.unit_turn.unit != resolution.unit) return;
    try advanceTurn(exec, top.unit_turn, resolution.stage);
}

fn advanceTurn(exec: *Exec, turn: Decision.UnitTurn, reached: Stage) Exec.Error!void {
    const later = @backingInt(reached) > @backingInt(turn.stage);
    const stage = if (later) reached else turn.stage;
    const gone = exec.view().findUnit(turn.unit).?.destroyed;
    if (gone or (stage == .after_action and !try hasAbility(exec, turn.unit))) {
        return endActivation(exec, turn.unit);
    }
    if (stage == turn.stage) return;
    var next = turn;
    next.stage = stage;
    try exec.popDecision();
    try exec.pushDecision(.{ .unit_turn = next });
}

fn hasAbility(exec: *Exec, unit: ids.UnitId) Exec.Error!bool {
    const usable = ability_queries.usableAbilities(exec.arena, exec.view(), unit) catch |err| {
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

/// Runs the command first, so that it reveals the Unit, then puts the Unit Turn beneath
/// whatever the command left waiting.
fn activateHidden(exec: *Exec, unit: ids.UnitId, command: Command) Exec.Error!?Rejection {
    const decision_count = exec.view().decisions.len;
    const resolution_count = exec.state.resolving.len;
    if (try perform(exec, command)) |why| return why;
    if (redaction.isHidden(exec.view().findUnit(unit).?)) return .not_eligible_now;
    const waiting: ActivationResolution = .{
        .unit = unit,
        .stage = stageAfter(command, .before_action),
    };
    try openTurnBeneath(exec, waiting, decision_count, resolution_count);
    return null;
}

fn openTurnBeneath(
    exec: *Exec,
    waiting: ActivationResolution,
    decision_count: usize,
    resolution_count: usize,
) Exec.Error!void {
    var lifted: [applying.decision_stack_depth_max]Decision = undefined;
    const count = exec.view().decisions.len - decision_count;
    @memcpy(lifted[0..count], exec.view().decisions[decision_count..]);
    for (0..count) |_| try exec.popDecision();
    const later = try exec.arena.dupe(Resolution, exec.state.resolving[resolution_count..]);
    exec.state.resolving = exec.state.resolving[0..resolution_count];
    try openTurn(exec, waiting.unit);
    try exec.pushResolution(.{ .activation = waiting });
    for (lifted[0..count]) |decision| try exec.pushDecision(decision);
    const held = exec.state.resolving;
    const resolving = try std.mem.concat(exec.arena, Resolution, &.{ held, later });
    // Each now has the Unit Turn beneath it too.
    for (resolving[held.len..]) |*resolution| resolution.waits_on_depth += 1;
    exec.state.resolving = resolving;
}

/// Why `unit` cannot be Activated by `command`, or null.
fn refusal(view: *const GameView, unit: *const Unit, command: Command) ?Rejection {
    if (unit.activated_in == view.phase) return .already_activated;
    if (!unit.deployed and view.phase != .movement) return .unit_in_reserves;
    if (!unitMayActivate(view, unit.id)) {
        if (view.phase == .combat) return .unit_not_engaged;
        if (!unit.deployed and !unit.destroyed) return .not_enough_supply;
        return .not_eligible_now;
    }
    return actionRefusal(view, unit, command);
}

fn turnRefusal(
    view: *const GameView,
    unit: *const Unit,
    stage: Stage,
    command: Command,
) ?Rejection {
    // The ability's own file says when in a turn it may be used.
    if (command == .use_ability) return null;
    const another_batch = stage == .in_action and command == .ranged_attack;
    if (stage != .before_action and !another_batch) return .not_eligible_now;
    return actionRefusal(view, unit, command);
}

fn actionRefusal(view: *const GameView, unit: *const Unit, command: Command) ?Rejection {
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
    if (barred and unit.disengage_penalty) return .not_eligible_now;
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
        .use_ability => |used| use.handleUse(exec, used),
        else => unreachable,
    };
}

fn dropActivationEffects(exec: *Exec) Exec.Error!void {
    // Events replace the slices, so these stay as they were while they are walked.
    for (exec.view().units) |unit| {
        for (unit.effects) |held| {
            if (held.expires != .end_of_activation) continue;
            try exec.emit(.{ .effect_removed = .{ .unit = unit.id, .source = held.source } });
        }
    }
}

/// 8.3.2: a Unit in Reserves can only be fielded within the Available Supply.
fn affordable(view: *const GameView, unit: *const Unit) bool {
    // Supply is read from the cards alone; nothing is allocated.
    const reader: Reader = .{ .view = view, .arena = .failing };
    const available = supply.availableSupply(&reader, unit.owner) orelse return true;
    return supply.poolSupply(&reader, unit.id) <= available;
}

/// Engagement concerns two Units and the terrain, so a Board of just those two answers it
/// without an allocator.
fn engaged(view: *const GameView, unit: *const Unit) bool {
    var bodies: [2 * geometry.limits.unit_model_count_max]geometry.Body = undefined;
    for (view.units) |*other| {
        if (other.owner == unit.owner or !other.onBattlefield()) continue;
        var count: usize = 0;
        for ([_]*const Unit{ unit, other }) |side| {
            for (0..side.models.len) |model| {
                bodies[count] = scene.bodyOf(view.rules_version, side, @intCast(model));
                count += 1;
            }
        }
        const board: geometry.Board = .init(&view.map, view.present(), bodies[0..count]);
        if (geometry.engagement.unitsEngaged(&board, unit.id, other.id)) return true;
    }
    return false;
}

test "a Unit Turn goes beneath what the command that revealed the Unit left waiting" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{
            .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
        },
    };
    var state = try @import("../game.zig").newGame(arena.allocator(), setup, .current, 42);
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    // What a command left behind: a Resolution waiting on a Choice, above `activation`.
    try exec.pushResolution(.{ .scoring = .{} });
    try exec.pushDecision(.{ .choice = .{ .player = 1, .option_count = 1, .option_default = 0 } });
    try openTurnBeneath(&exec, .{ .unit = 1 }, 1, 0);
    const decisions = exec.view().decisions;
    try std.testing.expectEqual(1, decisions[1].unit_turn.unit);
    try std.testing.expectEqual(1, decisions[2].choice.player);
    try std.testing.expect(state.resolving[0].kind == .activation);
    try std.testing.expectEqual(3, state.resolving[0].waits_on_depth);
    try std.testing.expectEqual(3, state.resolving[1].waits_on_depth);
}
