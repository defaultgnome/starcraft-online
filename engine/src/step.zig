//! One command, all or nothing: it runs on a copy of the State, which replaces the State only if
//! the command is accepted. This file only routes; the owning file has the rules.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const missions = @import("missions.zig");
const activation = @import("flow/activation.zig");
const phases = @import("flow/phases.zig");
const timeout = @import("flow/timeout.zig");
const scoring = @import("flow/scoring.zig");
const draft = @import("flow/draft.zig");
const charge = @import("actions/charge.zig");
const ranged_attack = @import("actions/ranged_attack.zig");
const close_combat = @import("actions/close_combat.zig");
const sequence = @import("attack/sequence.zig");
const casualties = @import("attack/casualties.zig");
const reactions = @import("reactions.zig");
const use = @import("abilities/use.zig");
const hits = @import("abilities/hits.zig");
const input = @import("abilities/input.zig");
const Command = @import("command.zig").Command;
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const Exec = @import("exec.zig").Exec;
const Rejection = @import("rejection.zig").Rejection;
const State = @import("state.zig").State;

/// Hard limit: no command resumes or advances this many times.
const drive_iterations_max = 1024;

pub const StepResult = union(enum) {
    accepted: []const Event,
    rejected: Rejection,
};

/// Server only: validates `command` from `player`, rolling any dice from the State's PRNG.
/// `arena` holds the events and what the State grows into, so it must outlive the State. A
/// rejected command leaves `state` as it was.
///
/// The command's slices are the caller's and live only for this call: a handler that keeps one
/// in an event or in the State must dupe it into `exec.arena`. `step` does not check the option
/// of `choose` or `draft_pick` against the Decision: their handlers range-check it.
pub fn step(
    arena: Allocator,
    state: *State,
    player: ids.PlayerId,
    command: Command,
) Allocator.Error!StepResult {
    assert(player < ids.player_count);
    var next = state.*;
    var exec: Exec = .{ .arena = arena, .state = &next };
    if (try handle(&exec, player, command)) |rejection| return .{ .rejected = rejection };
    try drive(&exec);
    if (exec.view().stage != .ended) try missions.settle(&exec);
    state.* = next;
    return .{ .accepted = exec.events.items };
}

/// Resumes what no longer waits on a Decision, then lets the flow move on, until a player is
/// needed.
fn drive(exec: *Exec) Exec.Error!void {
    for (0..drive_iterations_max) |_| {
        if (exec.view().stage == .ended) return;
        const resolving = exec.state.resolving;
        const depth = exec.view().decisions.len;
        if (resolving.len > 0 and resolving[resolving.len - 1].waits_on_depth > depth) {
            try resumeTop(exec);
        } else if (!try phases.advance(exec)) {
            return;
        }
    }
    unreachable;
}

/// The Resolution is off the stack while it runs; it pushes itself again to keep waiting.
fn resumeTop(exec: *Exec) Exec.Error!void {
    var resolution = exec.popResolution();
    switch (resolution.kind) {
        .activation => |*payload| try activation.@"resume"(exec, payload),
        .charge => |*payload| try charge.@"resume"(exec, payload),
        .attack => |*payload| try sequence.@"resume"(exec, payload),
        .casualties => |*payload| try casualties.@"resume"(exec, payload),
        .reaction_offer => |*payload| try reactions.@"resume"(exec, payload),
        .ability => |*payload| try use.@"resume"(exec, payload),
        .scoring => |*payload| try scoring.@"resume"(exec, payload),
        .draft => |*payload| try draft.@"resume"(exec, payload),
        .close_combat => |*payload| try close_combat.@"resume"(exec, payload),
        .ranged_attack => |*payload| try ranged_attack.@"resume"(exec, payload),
        .round_start => |*payload| try phases.@"resume"(exec, payload),
        .hits => |*payload| try hits.@"resume"(exec, payload),
    }
}

fn handle(exec: *Exec, player: ids.PlayerId, command: Command) Exec.Error!?Rejection {
    const view = exec.view();
    if (view.stage == .ended) return .game_over;
    switch (command) {
        .concede => return concede(exec, player),
        .charge, .close_ranks => return .command_retired,
        else => {},
    }
    const top = view.decisionTop() orelse return .no_decision_pending;
    if (top.player() != player) return .not_your_decision;
    if (command == .timeout) return timeout.handleTimeout(exec, player);
    if (unwritten(command)) return .not_implemented;
    return switch (top) {
        .activation, .unit_turn => onTurn(exec, player, command),
        .reaction_window => switch (command) {
            .react => |react| reactions.handleReact(exec, player, react),
            .decline_reaction => reactions.handleDecline(exec, player),
            else => .wrong_decision,
        },
        .choice => |choice| switch (command) {
            .choose => |pick| choose(exec, choice, pick.option),
            else => .wrong_decision,
        },
        .draft_pick => switch (command) {
            .draft_pick => |pick| draft.handlePick(exec, player, pick.option),
            else => .wrong_decision,
        },
        .charge_move => switch (command) {
            .charge_move => |move| charge.move(exec, move),
            else => .wrong_decision,
        },
        .casualties => switch (command) {
            .remove_casualties => |removal| casualties.handleRemove(exec, player, removal.models),
            else => .wrong_decision,
        },
        .ability_input => switch (command) {
            .ability_input => |answer| input.handleInput(exec, player, answer),
            else => .wrong_decision,
        },
    };
}

/// A command asking for what no rule reads yet: logged now, it could replay differently later.
/// `use_ability` refuses its own.
fn unwritten(command: Command) bool {
    return switch (command) {
        .deploy, .move, .run, .disengage => |sent| sent.via != .entry_edge,
        .declare_charge => |declared| declared.nominated.len > 0,
        .charge_move => |move| move.impact.len > 0,
        else => false,
    };
}

fn concede(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    try exec.emit(.{ .game_ended = .{ .winner = 1 - player, .reason = .concede } });
    return null;
}

/// Commands of a player's turn, before and during an Activation.
fn onTurn(exec: *Exec, player: ids.PlayerId, command: Command) Exec.Error!?Rejection {
    return switch (command) {
        .pass => activation.handlePass(exec, player),
        .end_activation => activation.handleEndActivation(exec, player),
        .deploy,
        .move,
        .disengage,
        .hold,
        .run,
        .ranged_attack,
        .close_combat_attack,
        .use_ability,
        .declare_charge,
        .mission_action,
        => activation.handleActivationCommand(exec, player, command),
        else => .wrong_decision,
    };
}

pub fn choose(exec: *Exec, choice: Decision.Choice, option: u8) Exec.Error!?Rejection {
    const player = choice.player;
    return switch (choice.kind) {
        .first_activation => phases.handleChoose(exec, player, option),
        .colour, .draft_control, .first_player_marker => draft.handleChoose(exec, player, option),
        .claim_marker => scoring.handleChoose(exec, player, option),
        // Both the start and the end of a Round order effects.
        .effect_order => if (exec.view().phase == .scoring)
            scoring.handleChoose(exec, player, option)
        else
            phases.handleChoose(exec, player, option),
        .generic => use.handleChoose(exec, player, option),
    };
}

const test_setup: @import("setup.zig").Setup = .{
    .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
    .units = &.{
        .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
    },
};

fn testGame(arena: Allocator) !State {
    return @import("game.zig").handBuiltGame(arena, test_setup, .current, 42);
}

test "a rejected command leaves the State as it was, byte for byte" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try testGame(arena.allocator());
    var before: State = undefined;
    @memcpy(std.mem.asBytes(&before), std.mem.asBytes(&state));
    const result = try step(arena.allocator(), &state, 0, .{ .hold = .{ .unit = 1 } });
    try std.testing.expectEqual(Rejection.unit_in_reserves, result.rejected);
    try std.testing.expectEqualSlices(u8, std.mem.asBytes(&before), std.mem.asBytes(&state));
}

test "the retired commands are refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try testGame(arena.allocator());
    const old: Command = .{ .charge = .{ .unit = 1, .target = 1, .to = .{ .x = 0, .y = 0 } } };
    const charged = try step(arena.allocator(), &state, 0, old);
    try std.testing.expectEqual(Rejection.command_retired, charged.rejected);
    const ranks = try step(arena.allocator(), &state, 0, .{ .close_ranks = .{ .unit = 1 } });
    try std.testing.expectEqual(Rejection.command_retired, ranks.rejected);
}

test "a command the pending Decision does not ask for is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try testGame(arena.allocator());
    const result = try step(arena.allocator(), &state, 0, .decline_reaction);
    try std.testing.expectEqual(Rejection.wrong_decision, result.rejected);
}

test "either player may concede, and then the game is over" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try testGame(arena.allocator());
    // Player 1 is not the one the game waits for.
    const result = try step(arena.allocator(), &state, 1, .concede);
    try std.testing.expectEqual(@as(?ids.PlayerId, 0), result.accepted[0].game_ended.winner);
    try std.testing.expectEqual(@as(?ids.PlayerId, 0), state.public.result.?.winner);
    const late = try step(arena.allocator(), &state, 0, .pass);
    try std.testing.expectEqual(Rejection.game_over, late.rejected);
}

test "a Resolution resumes once its Decision is popped" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try testGame(arena.allocator());
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    try exec.pushResolution(.{ .scoring = .{} });
    try exec.pushDecision(.{ .activation = .{ .player = 1 } });
    try drive(&exec);
    try std.testing.expectEqual(@as(usize, 1), state.resolving.len);
    try exec.popDecision();
    try drive(&exec);
    try std.testing.expectEqual(@as(usize, 0), state.resolving.len);
}
