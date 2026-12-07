//! The Scoring & Cleanup Phase (rules 8.9) and the final score (8.10).

const std = @import("std");
const assert = std.debug.assert;
const content = @import("../content.zig");
const dice = @import("../dice.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const reactions = @import("../reactions.zig");
const scene = @import("../query/scene.zig");
const game_view = @import("../game_view.zig");
const phases = @import("phases.zig");
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Unit = @import("../unit.zig").Unit;
const GameView = game_view.GameView;

/// Rules 8.9.1: a Unit contests from this close to a Marker, in 1/100 inch.
const contest_distance = 300;
/// Rules 8.9.3: what the survivor of a wipeout gains.
const wipeout_victory_points = 10;

pub const ScoringResolution = struct {
    next: Next = .nothing,
    /// "End of the Round" effects still to resolve, in R-061's default order.
    effects: []const phases.RoundStartEffect = &.{},

    pub const Next = enum { nothing, effects, cleanup };
};

/// A Mission Marker's controller and the Supply each player contests it with.
pub const Control = struct {
    controller: ?ids.PlayerId,
    supply: [ids.player_count]u16,
};

/// Steps 1 to 3 at once; the rest follows whatever "End of the Round" effects ask.
pub fn run(exec: *Exec) Exec.Error!void {
    try determineControl(exec);
    try scoreVictoryPoints(exec);
    if (try endGameCheck(exec)) return;
    try resolveEffects(exec, try phases.roundEffects(exec, .round_ending));
}

pub fn @"resume"(exec: *Exec, resolution: *ScoringResolution) Exec.Error!void {
    switch (resolution.next) {
        .nothing => {},
        .effects => try resolveEffects(exec, resolution.effects),
        .cleanup => try cleanUp(exec),
    }
}

/// `step` sends it the marker claim and End of Round order Choices.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    const choice = exec.view().decisionTop().?.choice;
    assert(choice.player == player);
    if (choice.kind != .effect_order) return .not_implemented;
    if (option >= choice.option_count) return .wrong_decision;
    try exec.popDecision();
    const waiting = exec.popResolution().kind.scoring;
    try resolveOne(exec, waiting.effects, option);
    return null;
}

/// Who controls the Marker if the Scoring Phase ended now, and the Supply contesting it.
/// `marker` is an index into the view's markers, and the view must load as a board.
pub fn markerControl(reader: *const Reader, marker: u8) Control {
    const held = reader.view.markers[marker];
    var found: Control = .{ .controller = held.controller, .supply = @splat(0) };
    if (!held.on_battlefield) return found;
    const board = reader.loadBoard();
    var contests: [ids.player_count]bool = @splat(false);
    for (reader.view.units) |*unit| {
        // A view from JavaScript may name any owner.
        if (unit.owner >= ids.player_count) continue;
        if (!contestsMarker(reader, board, unit, held.position)) continue;
        contests[unit.owner] = true;
        found.supply[unit.owner] +|= reader.currentSupply(unit.id);
    }
    // 8.9.1: Supply 0 controls an uncontested Marker; a tie changes nothing.
    if (contests[0] != contests[1]) {
        found.controller = if (contests[0]) 0 else 1;
    } else if (found.supply[0] != found.supply[1]) {
        found.controller = if (found.supply[0] > found.supply[1]) 0 else 1;
    }
    return found;
}

/// R-071: ends the game if a player leads by the Mission's margin. Ask after every Victory
/// Point change.
pub fn checkInstantWin(exec: *Exec) Exec.Error!bool {
    const view = exec.view();
    const id = view.mission orelse return false;
    const card = content.missionCard(view.rules_version, id);
    const lead_min = card.instant_win_lead_vp orelse return false;
    const leader = leading(view) orelse return false;
    const lead = view.players[leader].victory_points - view.players[1 - leader].victory_points;
    if (lead < lead_min) return false;
    try exec.emit(.{ .game_ended = .{ .winner = leader, .reason = .instant_win } });
    return true;
}

/// R-069: one Model meets every condition.
fn contestsMarker(
    reader: *const Reader,
    board: *const geometry.Board,
    unit: *const Unit,
    position: geometry.Point,
) bool {
    if (!unit.onBattlefield() or !unit.in_coherency or unit.statuses.burrowed) return false;
    if (scene.isFlying(reader.profile(unit.id))) return false;
    const marker = geometry.line_of_sight.markerViewpoint(position);
    // R-070.
    const level = geometry.standing(board, marker.circle, false).elevation;
    for (board.bodies) |body| {
        if (body.unit != unit.id) continue;
        if (!geometry.circlesWithin(body.circle, marker.circle, contest_distance)) continue;
        if (geometry.standing(board, body.circle, false).elevation != level) continue;
        if (geometry.line_of_sight.visible(board, body.viewpoint(), marker)) return true;
    }
    return false;
}

fn determineControl(exec: *Exec) Exec.Error!void {
    for (0..exec.view().markers.len) |index| {
        const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
        const found = markerControl(&reader, @intCast(index));
        var marker = exec.view().markers[index];
        if (marker.controller == found.controller) continue;
        marker.controller = found.controller;
        try exec.emit(.{ .marker_changed = .{ .marker = @intCast(index), .value = marker } });
    }
}

/// Both players tally before either's Victory Points are added (8.9.2).
fn scoreVictoryPoints(exec: *Exec) Exec.Error!void {
    const view = exec.view();
    const reader: Reader = .{ .view = view, .arena = exec.arena };
    var destroyed: [ids.player_count]u16 = undefined;
    var scored: [ids.player_count]u16 = @splat(0);
    for (0..ids.player_count) |index| {
        const player: ids.PlayerId = @intCast(index);
        destroyed[index] = view.players[1 - player].supply_lost_round;
        if (isFinalRound(view)) destroyed[index] +|= reservesSupply(&reader, 1 - player);
        const id = view.mission orelse continue;
        scored[index] = missions.mission(id).score(&reader, player, view.round);
    }
    for (destroyed, scored, 0..) |from_supply, from_mission, index| {
        try award(exec, @intCast(index), from_supply, true);
        try award(exec, @intCast(index), from_mission, false);
    }
}

fn award(exec: *Exec, player: ids.PlayerId, amount: u16, from_supply: bool) Exec.Error!void {
    if (amount == 0) return;
    try exec.emit(.{ .victory_points_scored = .{
        .player = player,
        .amount = amount,
        .supply = from_supply,
    } });
}

/// 8.10: in the final Scoring Phase, Units still in Reserves are considered Destroyed. No event
/// names them: under Closed Lists the opponent has never seen them.
fn reservesSupply(reader: *const Reader, owner: ids.PlayerId) u16 {
    var total: u16 = 0;
    for (reader.view.units) |unit| {
        if (unit.owner != owner or unit.deployed or unit.destroyed) continue;
        total +|= reader.currentSupply(unit.id);
    }
    return total;
}

/// 8.9.3. True if the game is over.
fn endGameCheck(exec: *Exec) Exec.Error!bool {
    if (try checkInstantWin(exec)) return true;
    // R-079.
    const alive = [ids.player_count]bool{ hasForces(exec.view(), 0), hasForces(exec.view(), 1) };
    const wiped = !alive[0] or !alive[1];
    if (!wiped and !isFinalRound(exec.view())) return false;
    if (alive[0] != alive[1]) {
        const survivor: ids.PlayerId = if (alive[0]) 0 else 1;
        try award(exec, survivor, wipeout_victory_points, false);
    }
    // No Mission Card prints a tiebreaker, so equal totals are a draw.
    const winner = leading(exec.view());
    try exec.emit(.{ .game_ended = .{ .winner = winner, .reason = .final_score } });
    return true;
}

/// A Model on the battlefield, or a Unit in Reserves that is not yet considered Destroyed.
fn hasForces(view: *const GameView, player: ids.PlayerId) bool {
    for (view.units) |unit| {
        if (unit.owner != player or unit.destroyed) continue;
        if (unit.onBattlefield()) return true;
        if (!unit.deployed and !isFinalRound(view)) return true;
    }
    return false;
}

fn leading(view: *const GameView) ?ids.PlayerId {
    const first = view.players[0].victory_points;
    const second = view.players[1].victory_points;
    if (first == second) return null;
    return if (first > second) 0 else 1;
}

fn isFinalRound(view: *const GameView) bool {
    const id = view.mission orelse return view.round >= game_view.round_count_max;
    return view.round >= content.missionCard(view.rules_version, id).game_length_rounds;
}

/// A player with several effects left chooses which resolves next (R-061).
fn resolveEffects(exec: *Exec, effects: []const phases.RoundStartEffect) Exec.Error!void {
    if (effects.len == 0) {
        try exec.pushResolution(.{ .scoring = .{ .next = .cleanup } });
        return reactions.offer(exec, .{ .round_ending = .{ .round = exec.view().round } });
    }
    var count: u8 = 1;
    while (count < effects.len and effects[count].player == effects[0].player) count += 1;
    if (count == 1) return resolveOne(exec, effects, 0);
    try exec.pushResolution(.{ .scoring = .{ .next = .effects, .effects = effects } });
    try exec.pushDecision(.{ .choice = .{
        .player = effects[0].player,
        .option_count = count,
        .option_default = 0,
        .kind = .effect_order,
    } });
}

/// The rest waits beneath whatever this effect asks.
fn resolveOne(
    exec: *Exec,
    effects: []const phases.RoundStartEffect,
    index: usize,
) Exec.Error!void {
    const rest = try std.mem.concat(exec.arena, phases.RoundStartEffect, &.{
        effects[0..index],
        effects[index + 1 ..],
    });
    try exec.pushResolution(.{ .scoring = .{ .next = .effects, .effects = rest } });
    const round = exec.view().round;
    try phases.resolveEffect(exec, effects[index], .{ .round_ending = .{ .round = round } });
}

/// 8.9.5 and 8.9.6, then the next Round: fewer Victory Points takes the First Player Marker.
fn cleanUp(exec: *Exec) Exec.Error!void {
    try exec.emit(.round_cleaned_up);
    const first = if (leading(exec.view())) |leader|
        1 - leader
    else
        try dice.rollOff(exec, .roll_off);
    try exec.emit(.{ .first_player_set = .{ .player = first } });
    try phases.startRound(exec);
}

test "R-061 a player orders their own End of Round effects" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    };
    var state = try @import("../game.zig").newGame(arena.allocator(), setup, .current, 42);
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    try exec.popDecision();
    try exec.emit(.{ .phase_started = .{ .round = 1, .phase = .scoring } });
    const one: phases.RoundStartEffect =
        .{ .player = 0, .owner = .{ .card = 0 }, .ability = .stimpack };
    var two = one;
    two.ability = .medpack;
    try resolveEffects(&exec, &.{ one, two });
    const asked = state.public.decisionTop().?.choice;
    try std.testing.expectEqual(.effect_order, asked.kind);
    try std.testing.expectEqual(2, asked.option_count);
    try std.testing.expectEqual(.wrong_decision, (try handleChoose(&exec, 0, 2)).?);
    try std.testing.expectEqual(null, try handleChoose(&exec, 0, 1));
    const rest = state.resolving[0].kind.scoring.effects;
    try std.testing.expectEqual(1, rest.len);
    try std.testing.expectEqual(.stimpack, rest[0].ability);
}
