//! The engine API (ARCHITECTURE §6.4). No I/O, no clock, no global RNG: the caller provides
//! memory and the seed.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const Command = @import("command.zig").Command;
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const game_view = @import("game_view.zig");
const GameView = game_view.GameView;
const applying = @import("apply.zig");
const stepping = @import("step.zig");
const redaction = @import("view_redaction.zig");
const setup_check = @import("setup_check.zig");
const draft = @import("flow/draft.zig");
const lists = @import("lists.zig");
const card_rules = @import("abilities/cards.zig");
const CardState = @import("player.zig").CardState;
const Exec = @import("exec.zig").Exec;
const RoundEffect = @import("flow/phases.zig").RoundEffect;
const RulesVersion = @import("rules_version.zig").RulesVersion;
const Setup = @import("setup.zig").Setup;
const State = @import("state.zig").State;

pub const apply = applying.apply;
pub const ApplyError = applying.ApplyError;
pub const decision_stack_depth_max = applying.decision_stack_depth_max;

pub const StepResult = stepping.StepResult;
pub const step = stepping.step;

pub const NewGameError = setup_check.SetupError;

pub const NewGame = struct {
    state: State,
    /// What happened on the way to the first Decision (the Roll-Off, agreed cards), to show and
    /// to store. `state` already holds their effect: do not apply them to it again.
    events: []const Event,
};

/// A game at its first Decision: the Draft, or with agreed cards the First Player Marker. The
/// state borrows `setup`'s slices,
/// so `setup` must outlive it. Memory the game grows into comes from `arena`. `setup.units` are
/// in Reserves with no Models, in ascending id order: a redacted view puts a Unit it learns of
/// back at its id (ADR-0012).
pub fn newGame(
    arena: Allocator,
    setup: Setup,
    rules_version: RulesVersion,
    seed: u64,
) NewGameError!NewGame {
    try setup_check.check(arena, &setup, rules_version);
    var state = reservesState(setup, rules_version, seed);
    state.public.stage = .draft;
    for (&state.public.players, setup.players) |*player, brought| {
        player.faction_card = brought.list.faction_card;
        player.cards = try cardsOf(arena, brought.list);
    }
    // The Draft reads no Boards, so the Scratch sharing the State arena builds none in it.
    var exec = Exec.init(arena, &state);
    try draft.start(&exec, setup.cards);
    return .{ .state = state, .events = exec.events.items };
}

/// For tests of single rules: nothing is checked or drafted, and player 0 is to activate in
/// Round 1.
pub fn handBuiltGame(
    arena: Allocator,
    setup: Setup,
    rules_version: RulesVersion,
    seed: u64,
) Allocator.Error!State {
    var state = reservesState(setup, rules_version, seed);
    state.public.decisions = try arena.dupe(Decision, &.{.{ .activation = .{ .player = 0 } }});
    return state;
}

/// What `player`, or a spectator (null), may see (ADR-0012). The view aliases the state's
/// slices, so it is valid only until the state next changes.
pub fn view(arena: Allocator, state: *const State, player: ?ids.PlayerId) Allocator.Error!GameView {
    if (player) |id| assert(id < ids.player_count);
    var seen = try redaction.redact(arena, state.public, player);
    seen.charge = try chargeOf(arena, state, player);
    seen.effect_options = effectOptionsOf(state, player);
    seen.choice_options = try choiceOptionsOf(arena, state, player);
    return seen;
}

/// The Charge whose move waits on top of the Decision stack, for the player who must make it.
fn chargeOf(
    arena: Allocator,
    state: *const State,
    player: ?ids.PlayerId,
) Allocator.Error!?game_view.ChargeDeclared {
    const viewer = player orelse return null;
    const top = state.public.decisionTop() orelse return null;
    if (top != .charge_move or top.charge_move.player != viewer) return null;
    for (state.resolving) |resolution| {
        if (resolution.kind != .charge) continue;
        const charge = resolution.kind.charge;
        if (charge.unit != top.charge_move.unit) continue;
        var targets: std.ArrayList(ids.UnitId) = .empty;
        for (charge.declared) |target| {
            const unit = state.public.findUnit(target) orelse continue;
            if (unit.onBattlefield()) try targets.append(arena, target);
        }
        const models = state.public.findUnit(charge.unit).?.models.len;
        const leader = if (charge.leader < models) charge.leader else 0;
        return .{ .unit = charge.unit, .leader = leader, .targets = targets.items };
    }
    return null;
}

/// The effects the top `effect_order` Choice picks among, for the player who must pick.
fn effectOptionsOf(state: *const State, player: ?ids.PlayerId) []const RoundEffect {
    const viewer = player orelse return &.{};
    const top = state.public.decisionTop() orelse return &.{};
    if (top != .choice or top.choice.player != viewer) return &.{};
    if (top.choice.kind != .effect_order) return &.{};
    // Unanswered, so its Resolution is the one on top.
    const effects = switch (state.resolving[state.resolving.len - 1].kind) {
        .round_start => |start| start.effects,
        .scoring => |scoring| scoring.effects,
        else => unreachable,
    };
    return effects[0..top.choice.option_count];
}

/// What each option of the top generic Choice does, for the player who must pick.
fn choiceOptionsOf(
    arena: Allocator,
    state: *const State,
    player: ?ids.PlayerId,
) Allocator.Error![]const game_view.ChoiceOption {
    const viewer = player orelse return &.{};
    const top = state.public.decisionTop() orelse return &.{};
    if (top != .choice or top.choice.player != viewer) return &.{};
    if (top.choice.kind != .generic) return &.{};
    // Unanswered, so its Resolution is the one on top.
    const waiting = switch (state.resolving[state.resolving.len - 1].kind) {
        .ability => |ability| ability,
        else => return &.{},
    };
    if (waiting.names == .unnamed) return &.{};
    const options = try arena.alloc(game_view.ChoiceOption, top.choice.option_count);
    switch (waiting.names) {
        .unnamed => unreachable,
        .ready_card => for (options, 0..) |*option, nth| {
            const card = card_rules.nthNonUnique(&state.public, viewer, @intCast(nth)).?;
            option.* = .{ .ready_card = card };
        },
        .stay_or_return => {
            assert(options.len == 2);
            const unit = waiting.trigger.?.move_ended.unit;
            options[0] = .{ .stay = unit };
            options[1] = .{ .return_to_reserves = unit };
        },
    }
    return options;
}

/// Round 1 with every Unit in Reserves and no Decision yet.
fn reservesState(setup: Setup, rules_version: RulesVersion, seed: u64) State {
    assert(@backingInt(rules_version) >= @backingInt(RulesVersion.oldest_supported));
    assert(@backingInt(rules_version) <= @backingInt(RulesVersion.current));
    for (setup.units, 0..) |unit, index| {
        assert(unit.owner < ids.player_count);
        assert(!unit.deployed);
        assert(!unit.destroyed);
        assert(unit.models.len == 0);
        if (index > 0) assert(setup.units[index - 1].id < unit.id);
    }
    return .{
        .seed = seed,
        .prng = .init(seed),
        .public = .{
            .rules_version = rules_version,
            .round = 1,
            .phase = .movement,
            .map = setup.map,
            .units = setup.units,
            .decisions = &.{},
            .roster = setup.roster,
        },
    };
}

/// The Faction Card, then the Tactical Cards in list order, then the Creep Card, then the Virus
/// Card. `setup_check` has refused a list without a Faction Card (`faction_card_missing`).
fn cardsOf(arena: Allocator, list: lists.List) Allocator.Error![]const CardState {
    var cards: std.ArrayList(CardState) = .empty;
    try cards.append(arena, .{ .card = .{ .faction = list.faction_card.? } });
    for (list.tactical_cards) |id| try cards.append(arena, .{ .card = .{ .tactical = id } });
    if (list.creep_card) |id| try cards.append(arena, .{ .card = .{ .creep = id } });
    if (list.virus_card) |id| try cards.append(arena, .{ .card = .{ .virus = id } });
    return cards.items;
}

const test_setup: Setup = .{
    .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
    .units = &.{
        .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
        .{ .id = 2, .owner = 1, .profile = .marauder, .deployed = false, .models = &.{} },
    },
};

test "a hand-built game starts round 1 with player 0 to activate" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const state = try handBuiltGame(arena.allocator(), test_setup, .current, 42);
    try std.testing.expectEqual(@as(u8, 1), state.public.round);
    try std.testing.expectEqual(@as(ids.PlayerId, 0), state.public.decisionTop().?.player());
}

test "step rejects the player who is not on top of the stack" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    var state = try handBuiltGame(arena.allocator(), test_setup, .current, 42);
    const command: Command = .{ .hold = .{ .unit = 1 } };
    const wrong = try step(arena.allocator(), &scratch, &state, 1, command);
    try std.testing.expectEqual(.not_your_decision, wrong.rejected);
    const right = try step(arena.allocator(), &scratch, &state, 0, command);
    try std.testing.expectEqual(.unit_in_reserves, right.rejected);
}

test "an Open Lists view aliases the state" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const state = try handBuiltGame(arena.allocator(), test_setup, .current, 42);
    const seen = try view(arena.allocator(), &state, 1);
    try std.testing.expectEqual(state.public.units.ptr, seen.units.ptr);
    try std.testing.expectEqual(state.public.decisions.ptr, seen.decisions.ptr);
}
