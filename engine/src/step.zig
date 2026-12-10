//! One command, all or nothing: it runs on a copy of the State, which replaces the State only if
//! the command is accepted. This file only routes; the owning file has the rules.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const missions = @import("missions.zig");
const activation = @import("flow/activation.zig");
const activation_order = @import("flow/activation_order.zig");
const ActivationCommand = @import("flow/activation_command.zig").ActivationCommand;
const phases = @import("flow/phases.zig");
const timeout = @import("flow/timeout.zig");
const scoring = @import("flow/scoring.zig");
const draft = @import("flow/draft.zig");
const charge = @import("actions/charge.zig");
const displacement = @import("actions/displacement.zig");
const ranged_attack = @import("actions/ranged_attack.zig");
const close_combat = @import("actions/close_combat.zig");
const sequence = @import("attack/sequence.zig");
const casualties = @import("attack/casualties.zig");
const reactions = @import("reactions.zig");
const stack = @import("decision_stack.zig");
const use = @import("abilities/use.zig");
const hits = @import("abilities/hits.zig");
const input = @import("abilities/input.zig");
const Command = @import("command.zig").Command;
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const Exec = @import("exec.zig").Exec;
const Rejection = @import("rejection.zig").Rejection;
const Resolution = @import("resolution.zig").Resolution;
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
/// `scratch` holds what only this call needs, the Boards the rules look at; `step` resets it
/// before it returns, so nothing in it survives. Running out of memory in either arena is
/// `error.OutOfMemory`, and then `state` is as it was too. The caller says when `arena` is
/// compacted (`compact.zig`): it grows by the garbage of every command.
///
/// The command's slices are the caller's and live only for this call: a handler that keeps one
/// in an event or in the State must dupe it into `exec.arena`. `step` does not check the option
/// of `choose` or `draft_pick` against the Decision: their handlers range-check it.
pub fn step(
    arena: Allocator,
    scratch: *std.heap.ArenaAllocator,
    state: *State,
    player: ids.PlayerId,
    command: Command,
) Allocator.Error!StepResult {
    assert(player < ids.player_count);
    defer resetScratch(scratch);
    var next = state.*;
    var exec = Exec.init(arena, &next);
    exec.scratch.arena = scratch.allocator();
    const refused = try handle(&exec, player, command);
    // Judged on a Board with no Models, a refusal is none.
    try exec.scratch.check();
    if (refused) |rejection| return .{ .rejected = rejection };
    try drive(&exec);
    if (exec.view().stage != .ended) try missions.settle(&exec);
    try exec.scratch.check();
    state.* = next;
    return .{ .accepted = exec.events.items };
}

/// Soft limit, bytes: the memory the step scratch keeps between commands. A command that needed
/// more gives the rest back when it ends.
const scratch_retained_bytes_max = 1 << 20;

/// A test frees all of it, so a Board used after the command is a read of poisoned memory.
fn resetScratch(scratch: *std.heap.ArenaAllocator) void {
    const mode: std.heap.ArenaAllocator.ResetMode = if (builtin.is_test)
        .free_all
    else
        .{ .retain_with_limit = scratch_retained_bytes_max };
    // Failing to keep the memory costs speed, not correctness.
    _ = scratch.reset(mode);
}

/// Resumes what no longer waits on a Decision, then lets the flow move on, until a player is
/// needed.
fn drive(exec: *Exec) Exec.Error!void {
    for (0..drive_iterations_max) |_| {
        try exec.scratch.check();
        if (exec.view().stage == .ended) return;
        if (stack.next(exec)) |resolution| {
            try resumeTop(exec, resolution);
        } else if (!try phases.advance(exec)) {
            return;
        }
    }
    unreachable;
}

/// The Resolution is off the stack while it runs; it waits again by asking or waiting once more.
fn resumeTop(exec: *Exec, resolution_taken: Resolution) Exec.Error!void {
    var resolution = resolution_taken;
    switch (resolution.kind) {
        .activation => |*payload| try activation.@"resume"(exec, payload),
        .charge => |*payload| try charge.@"resume"(exec, payload),
        .attack => |*payload| try sequence.@"resume"(exec, payload),
        .reaction_offer => |*payload| try reactions.@"resume"(exec, payload),
        .scoring => |*payload| try scoring.@"resume"(exec, payload),
        // Taken by their handlers through `answer`, with the answer to their Decision.
        .casualties, .draft, .ability, .displacement => unreachable,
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
        .displacement => switch (command) {
            .displace => |answer| displacement.handleDisplace(exec, answer.to),
            else => .wrong_decision,
        },
    };
}

fn concede(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    try exec.emit(.{ .game_ended = .{ .winner = 1 - player, .reason = .concede } });
    return null;
}

/// Commands of a player's turn, before and during an Activation.
fn onTurn(exec: *Exec, player: ids.PlayerId, command: Command) Exec.Error!?Rejection {
    return switch (command) {
        .pass => activation_order.handlePass(exec, player),
        .end_activation => activation.handleEndActivation(exec, player),
        else => if (ActivationCommand.from(command)) |named|
            activation.handleActivationCommand(exec, player, named)
        else
            .wrong_decision,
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
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    var state = try testGame(arena.allocator());
    var before: State = undefined;
    @memcpy(std.mem.asBytes(&before), std.mem.asBytes(&state));
    const result = try step(arena.allocator(), &scratch, &state, 0, .{ .hold = .{ .unit = 1 } });
    try std.testing.expectEqual(Rejection.unit_in_reserves, result.rejected);
    try std.testing.expectEqualSlices(u8, std.mem.asBytes(&before), std.mem.asBytes(&state));
}

test "the retired commands are refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    var state = try testGame(arena.allocator());
    const old: Command = .{ .charge = .{ .unit = 1, .target = 1, .to = .{ .x = 0, .y = 0 } } };
    const charged = try step(arena.allocator(), &scratch, &state, 0, old);
    try std.testing.expectEqual(Rejection.command_retired, charged.rejected);
    const close: Command = .{ .close_ranks = .{ .unit = 1 } };
    const ranks = try step(arena.allocator(), &scratch, &state, 0, close);
    try std.testing.expectEqual(Rejection.command_retired, ranks.rejected);
}

test "a command the pending Decision does not ask for is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    var state = try testGame(arena.allocator());
    const result = try step(arena.allocator(), &scratch, &state, 0, .decline_reaction);
    try std.testing.expectEqual(Rejection.wrong_decision, result.rejected);
}

test "either player may concede, and then the game is over" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    var state = try testGame(arena.allocator());
    // Player 1 is not the one the game waits for.
    const result = try step(arena.allocator(), &scratch, &state, 1, .concede);
    try std.testing.expectEqual(@as(?ids.PlayerId, 0), result.accepted[0].game_ended.winner);
    try std.testing.expectEqual(@as(?ids.PlayerId, 0), state.public.result.?.winner);
    const late = try step(arena.allocator(), &scratch, &state, 0, .pass);
    try std.testing.expectEqual(Rejection.game_over, late.rejected);
}

test "a Resolution resumes once its Decision is popped" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try testGame(arena.allocator());
    var exec = Exec.init(arena.allocator(), &state);
    try stack.wait(&exec, .{ .scoring = .{} });
    try stack.ask(&exec, .{ .activation = .{ .player = 1 } }, .nothing);
    try drive(&exec);
    try std.testing.expectEqual(@as(usize, 1), state.resolving.len);
    try stack.dismiss(&exec);
    try drive(&exec);
    try std.testing.expectEqual(@as(usize, 0), state.resolving.len);
}
