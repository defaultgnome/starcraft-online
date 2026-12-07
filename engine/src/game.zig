//! The engine API (ARCHITECTURE §6.4). No I/O, no clock, no global RNG: the caller provides
//! memory and the seed.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const Command = @import("command.zig").Command;
const Decision = @import("decision.zig").Decision;
const GameView = @import("game_view.zig").GameView;
const applying = @import("apply.zig");
const stepping = @import("step.zig");
const redaction = @import("view_redaction.zig");
const RulesVersion = @import("rules_version.zig").RulesVersion;
const Setup = @import("setup.zig").Setup;
const State = @import("state.zig").State;

pub const apply = applying.apply;
pub const ApplyError = applying.ApplyError;
pub const decision_stack_depth_max = applying.decision_stack_depth_max;

pub const StepResult = stepping.StepResult;
pub const step = stepping.step;

/// The state borrows `setup`'s slices, so `setup` must outlive it. Memory the game grows into
/// comes from `arena`. `setup.units` are in Reserves with no Models, in ascending id order: a
/// redacted view puts a Unit it learns of back at its id (ADR-0012).
pub fn newGame(arena: Allocator, setup: Setup, rules_version: RulesVersion, seed: u64) !State {
    assert(@backingInt(rules_version) >= @backingInt(RulesVersion.oldest_supported));
    assert(@backingInt(rules_version) <= @backingInt(RulesVersion.current));
    for (setup.units, 0..) |unit, index| {
        assert(unit.owner < ids.player_count);
        assert(!unit.deployed);
        assert(!unit.destroyed);
        assert(unit.models.len == 0);
        if (index > 0) assert(setup.units[index - 1].id < unit.id);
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
            .roster = setup.roster,
        },
    };
}

/// What `player`, or a spectator (null), may see (ADR-0012). The view aliases the state's
/// slices, so it is valid only until the state next changes.
pub fn view(arena: Allocator, state: *const State, player: ?ids.PlayerId) Allocator.Error!GameView {
    if (player) |id| assert(id < ids.player_count);
    return redaction.redact(arena, state.public, player);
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
    var state = try newGame(arena.allocator(), test_setup, .current, 42);
    const command: Command = .{ .hold = .{ .unit = 1 } };
    const wrong = try step(arena.allocator(), &state, 1, command);
    try std.testing.expectEqual(.not_your_decision, wrong.rejected);
    const right = try step(arena.allocator(), &state, 0, command);
    try std.testing.expectEqual(.unit_in_reserves, right.rejected);
}

test "an Open Lists view aliases the state" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const state = try newGame(arena.allocator(), test_setup, .current, 42);
    const seen = try view(arena.allocator(), &state, 1);
    try std.testing.expectEqual(state.public.units.ptr, seen.units.ptr);
    try std.testing.expectEqual(state.public.decisions.ptr, seen.decisions.ptr);
}
