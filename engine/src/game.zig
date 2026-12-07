//! The engine API (ARCHITECTURE §6.4). No I/O, no clock, no global RNG: the caller provides
//! memory and randomness.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const Command = @import("command.zig").Command;
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const game_view = @import("game_view.zig");
const GameView = game_view.GameView;
const Rejection = @import("rejection.zig").Rejection;
const RulesVersion = @import("rules_version.zig").RulesVersion;
const Setup = @import("setup.zig").Setup;
const State = @import("state.zig").State;

/// Hard limit for the rules: reactions and choices nest only a few deep. `apply` still checks
/// it, because in the browser its input comes from JavaScript.
pub const decision_stack_depth_max = 16;

/// Why `apply` refused an event. Only malformed input reaches these: a server applying its own
/// events asserts they never happen.
pub const ApplyError = Allocator.Error || error{
    RoundOutOfRange,
    DecisionStackFull,
    DecisionStackEmpty,
};

pub const StepResult = union(enum) {
    accepted: []const Event,
    rejected: Rejection,
};

/// The state borrows `setup`'s slices, so `setup` must outlive it. Memory the game grows into
/// comes from `arena`.
pub fn newGame(arena: Allocator, setup: Setup, rules_version: RulesVersion, seed: u64) !State {
    assert(@backingInt(rules_version) >= @backingInt(RulesVersion.oldest_supported));
    assert(@backingInt(rules_version) <= @backingInt(RulesVersion.current));
    for (setup.units) |unit| {
        assert(unit.owner < ids.player_count);
        assert(!unit.deployed);
    }
    const decisions = try arena.alloc(Decision, 1);
    // ponytail: player 0 always activates first; the initiative roll is not modelled yet.
    decisions[0] = .{ .activation = .{ .player = 0 } };
    return .{
        .seed = seed,
        .prng = .init(seed),
        .public = .{
            .rules_version = rules_version,
            .round = 1,
            .phase = .movement,
            .map = setup.map,
            .units = setup.units,
            .decisions = decisions,
        },
    };
}

/// Server only: validates `command` from `player` and rolls any dice with `rng`. Event slices
/// are allocated from `arena`.
pub fn step(
    arena: Allocator,
    state: *const State,
    player: ids.PlayerId,
    command: Command,
    rng: std.Random,
) StepResult {
    assert(player < ids.player_count);
    _ = arena;
    _ = command;
    _ = rng;
    const top = state.public.decisionTop() orelse return .{ .rejected = .no_decision_pending };
    if (top.player() != player) return .{ .rejected = .not_your_decision };
    return .{ .rejected = .not_implemented };
}

/// Server and browser. Applies one event; a grown decision stack is allocated from `arena`.
/// Validates instead of asserting: the browser passes views and events from JavaScript.
pub fn apply(arena: Allocator, game: *GameView, event: Event) ApplyError!void {
    switch (event) {
        .phase_started => |started| {
            if (started.round < 1) return error.RoundOutOfRange;
            if (started.round > game_view.round_count_max) return error.RoundOutOfRange;
            game.round = started.round;
            game.phase = started.phase;
        },
        .decision_pushed => |decision| {
            if (game.decisions.len >= decision_stack_depth_max) return error.DecisionStackFull;
            const decisions = try arena.alloc(Decision, game.decisions.len + 1);
            @memcpy(decisions[0..game.decisions.len], game.decisions);
            decisions[game.decisions.len] = decision;
            game.decisions = decisions;
        },
        .decision_resolved => {
            if (game.decisions.len == 0) return error.DecisionStackEmpty;
            game.decisions = game.decisions[0 .. game.decisions.len - 1];
        },
        // These events change nothing yet.
        .unit_deployed, .model_moved, .dice_rolled, .wound_applied, .model_removed => {},
    }
}

/// What `player` may see. Today the identity seam: nothing is redacted (ADR-0012). The view
/// aliases the state's slices, so it is valid only until the state next changes.
pub fn view(state: *const State, player: ids.PlayerId) GameView {
    assert(player < ids.player_count);
    return state.public;
}

const test_setup: Setup = .{
    .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
    .units = &.{
        .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
        .{ .id = 2, .owner = 1, .profile = .marauder, .deployed = false, .models = &.{} },
    },
};

test "newGame starts round 1 with player 0 to activate" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const state = try newGame(arena.allocator(), test_setup, .current, 42);
    try std.testing.expectEqual(@as(u8, 1), state.public.round);
    try std.testing.expectEqual(@as(ids.PlayerId, 0), state.public.decisionTop().?.player());
}

test "step rejects the player who is not on top of the stack" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const state = try newGame(arena.allocator(), test_setup, .current, 42);
    var prng: std.Random.Xoshiro256 = .init(7);
    const command: Command = .{ .hold = .{ .unit = 1 } };
    const wrong = step(arena.allocator(), &state, 1, command, prng.random());
    try std.testing.expectEqual(Rejection.not_your_decision, wrong.rejected);
    const right = step(arena.allocator(), &state, 0, command, prng.random());
    try std.testing.expectEqual(Rejection.not_implemented, right.rejected);
}

test "apply pushes and resolves decisions" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try newGame(arena.allocator(), test_setup, .current, 42);
    const window: Decision = .{ .reaction_window = .{ .player = 1, .trigger_unit = 1 } };
    try apply(arena.allocator(), &state.public, .{ .decision_pushed = window });
    try std.testing.expectEqual(@as(ids.PlayerId, 1), state.public.decisionTop().?.player());
    try apply(arena.allocator(), &state.public, .decision_resolved);
    try std.testing.expectEqual(@as(usize, 1), state.public.decisions.len);
    const started: Event = .{ .phase_started = .{ .round = 2, .phase = .assault } };
    try apply(arena.allocator(), &state.public, started);
    try std.testing.expectEqual(@as(u8, 2), state.public.round);
}

test "apply rejects events the view cannot take" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try newGame(arena.allocator(), test_setup, .current, 42);
    const game = &state.public;
    const round_zero: Event = .{ .phase_started = .{ .round = 0, .phase = .movement } };
    try std.testing.expectError(error.RoundOutOfRange, apply(arena.allocator(), game, round_zero));
    const round_six: Event = .{ .phase_started = .{ .round = 6, .phase = .movement } };
    try std.testing.expectError(error.RoundOutOfRange, apply(arena.allocator(), game, round_six));

    try apply(arena.allocator(), game, .decision_resolved);
    const empty = apply(arena.allocator(), game, .decision_resolved);
    try std.testing.expectError(error.DecisionStackEmpty, empty);

    const push: Event = .{ .decision_pushed = .{ .activation = .{ .player = 0 } } };
    for (0..decision_stack_depth_max) |_| try apply(arena.allocator(), game, push);
    try std.testing.expectError(error.DecisionStackFull, apply(arena.allocator(), game, push));
    try std.testing.expectEqual(@as(usize, decision_stack_depth_max), game.decisions.len);
}

test "view aliases the state" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const state = try newGame(arena.allocator(), test_setup, .current, 42);
    const seen = view(&state, 1);
    try std.testing.expectEqual(state.public.units.ptr, seen.units.ptr);
    try std.testing.expectEqual(state.public.decisions.ptr, seen.decisions.ptr);
}
