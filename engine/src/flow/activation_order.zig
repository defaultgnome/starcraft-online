//! Who activates next: a Pass, an extra turn, a Unit forced to come next. It emits the events and
//! knows nothing of the Unit Turn. Not `abilities/activation_order.zig`, the abilities that
//! change this order.

const std = @import("std");
const ids = @import("../ids.zig");
const notify = @import("../abilities/notify.zig");
const summon = @import("../abilities/summon.zig");
const eligibility = @import("../query/eligibility.zig");
const stack = @import("../decision_stack.zig");
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;

pub fn handlePass(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const view = exec.view();
    if (view.decisionTop().? != .activation) return .pass_not_allowed;
    // R-114, R-115: the Unit forced to come next must.
    const reader = exec.reader();
    if (eligibility.forcedNext(&reader) != null) return .pass_not_allowed;
    // 8.8: an Engaged Unit must fight.
    const must_fight = view.phase == .combat and eligibility.eligibleUnit(&reader, player) != null;
    if (must_fight) return .pass_not_allowed;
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
    try stack.dismiss(exec);
    try stack.ask(exec, .{ .activation = .{ .player = 1 - player } }, .nothing);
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

/// The owner of the Unit that must be Activated after `ended`, if one must: one an ability named
/// while it may still be (R-115), whoever's it is, else a Summoned Unit of its parent's (R-114).
/// An ability's choice comes first (R-159).
pub fn forceNext(exec: *Exec, ended: ids.UnitId) Exec.Error!?ids.PlayerId {
    const view = exec.view();
    const reader = exec.reader();
    if (view.next_activation) |named| {
        if (eligibility.mayActivateNow(&reader, named)) return view.findUnit(named).?.owner;
        try exec.emit(.{ .next_activation_set = .{ .unit = null } });
    }
    const summoned = summonedAfter(&reader, ended) orelse return null;
    try exec.emit(.{ .next_activation_set = .{ .unit = summoned } });
    return view.findUnit(summoned).?.owner;
}

/// A Summoned Unit still to activate whose parent is `ended`, or the parent of `ended`: several
/// summoned by one parent follow it one after another.
fn summonedAfter(reader: *const Reader, ended: ids.UnitId) ?ids.UnitId {
    const view = reader.view;
    // A removed Unit (a Scarab that struck) has nothing to force.
    const gone = view.findUnit(ended) orelse return null;
    const parent = summon.parentOf(gone) orelse ended;
    const found = view.findUnit(parent) orelse return null;
    if (!found.onBattlefield()) return null;
    for (view.units) |unit| {
        if (summon.parentOf(&unit) != parent) continue;
        if (eligibility.mayActivateNow(reader, unit.id)) return unit.id;
    }
    return null;
}

/// Who activates after a Unit of `player`'s: the owner of the Unit forced to come next (R-162),
/// else the player while it is owed Activations in a row (Executor's Will, R-164), else the
/// opponent unless that has passed.
pub fn nextPlayer(
    exec: *Exec,
    player: ids.PlayerId,
    forced: ?ids.PlayerId,
) Exec.Error!ids.PlayerId {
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

test "nextPlayer: the forced Unit's owner, a run owed, else the opponent unless it passed" {
    const game = @import("../game.zig");
    const Case = struct {
        owed: u16,
        opponent_passed: bool = false,
        forced: ?ids.PlayerId = null,
        next: ids.PlayerId,
        owed_after: u16,
    };
    const cases = [_]Case{
        .{ .owed = 0, .next = 1, .owed_after = 0 },
        .{ .owed = 0, .opponent_passed = true, .next = 0, .owed_after = 0 },
        .{ .owed = 2, .next = 0, .owed_after = 1 },
        .{ .owed = 1, .next = 1, .owed_after = 0 },
        .{ .owed = 0, .forced = 1, .next = 1, .owed_after = 0 },
        .{ .owed = 2, .forced = 1, .next = 1, .owed_after = 1 },
    };
    for (cases) |case| {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const setup: @import("../setup.zig").Setup = .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{},
        };
        var state = try game.handBuiltGame(arena.allocator(), setup, .current, 42);
        var exec = Exec.init(arena.allocator(), &state);
        state.public.activations_owed[0] = case.owed;
        state.public.players[1].passed = case.opponent_passed;
        try std.testing.expectEqual(case.next, try nextPlayer(&exec, 0, case.forced));
        try std.testing.expectEqual(case.owed_after, state.public.activations_owed[0]);
    }
}
