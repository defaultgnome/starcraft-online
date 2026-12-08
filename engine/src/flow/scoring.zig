//! The Scoring & Cleanup Phase (rules 8.9) and the final score (8.10).

const std = @import("std");
const assert = std.debug.assert;
const content = @import("../content.zig");
const dice = @import("../dice.zig");
const expiry = @import("../abilities/expiry.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const activation = @import("activation.zig");
const missions = @import("../missions.zig");
const reactions = @import("../reactions.zig");
const scene = @import("../query/scene.zig");
const supply = @import("../rules/supply.zig");
const tokens = @import("../abilities/tokens.zig");
const game_view = @import("../game_view.zig");
const phases = @import("phases.zig");
const Effect = @import("../effect.zig").Effect;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Unit = @import("../unit.zig").Unit;
const GameView = game_view.GameView;

/// Rules 8.9.1: a Unit contests from this close to a Marker, in 1/100 inch.
const contest_distance_hundredths = 300;
/// Rules 8.9.3: what the survivor of a wipeout gains.
const wipeout_victory_points = 10;
const claim_option = 0;

pub const ScoringResolution = struct {
    next: Next = .nothing,
    /// "End of the Round" effects still to resolve, in R-061's default order.
    effects: []const phases.RoundEffect = &.{},
    /// Claims not yet answered, the one being asked first.
    claims: []const missions.Claim = &.{},

    pub const Next = enum { nothing, effects, cleanup };
};

/// A Mission Marker's controller and the Supply each player contests it with.
pub const Control = struct {
    controller: ?ids.PlayerId,
    supply: [ids.player_count]u16,
};

/// Control, then the Mission's claims; steps 2 and 3 follow the last answer.
pub fn run(exec: *Exec) Exec.Error!void {
    try missions.settle(exec);
    try determineControl(exec);
    try askClaims(exec, try listClaims(exec));
}

fn scoreAndFinish(exec: *Exec) Exec.Error!void {
    try scoreVictoryPoints(exec);
    if (try endGameCheck(exec)) return;
    try phases.resolveEffects(exec, try phases.roundEffects(exec, .round_ending), .end);
}

pub fn @"resume"(exec: *Exec, resolution: *ScoringResolution) Exec.Error!void {
    switch (resolution.next) {
        .nothing => {},
        .effects => try phases.resolveEffects(exec, resolution.effects, .end),
        .cleanup => try cleanUpSettled(exec),
    }
}

/// The "End of the Round" effects are done: their Reaction Window, then cleanup.
pub fn closeEffects(exec: *Exec) Exec.Error!void {
    try exec.pushResolution(.{ .scoring = .{ .next = .cleanup } });
    try reactions.offer(exec, .{ .round_ending = .{ .round = exec.view().round } });
}

/// Cleanup drops Effects without events, so the Status grants it would drop end first, taking
/// their Statuses, once the round_ending window is answered. Cleanup waits for what that sets
/// off (a `hidden_lost` window), then asks again.
fn cleanUpSettled(exec: *Exec) Exec.Error!void {
    try exec.pushResolution(.{ .scoring = .{ .next = .cleanup } });
    const kept = Effect.kept_by_round_cleanup;
    if (try expiry.endGrantsBeforeCleanup(exec, kept)) return;
    _ = exec.popResolution();
    try cleanUp(exec);
}

/// `step` sends it the marker claim and End of Round order Choices.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    const choice = exec.view().decisionTop().?.choice;
    assert(choice.player == player);
    if (option >= choice.option_count) return .wrong_decision;
    try exec.popDecision();
    const waiting = exec.popResolution().kind.scoring;
    if (choice.kind == .effect_order) {
        try phases.resolveOne(exec, waiting.effects, option, .end);
        return null;
    }
    assert(choice.kind == .claim_marker);
    if (option == claim_option) try claim(exec, waiting.claims[0]);
    try askClaims(exec, waiting.claims[1..]);
    return null;
}

/// The First Player's Units first, then by Unit and Marker (R-073).
fn listClaims(exec: *Exec) Exec.Error![]const missions.Claim {
    const view = exec.view();
    const found = missions.current(view) orelse return &.{};
    const claimable = found.claimable orelse return &.{};
    const reader: Reader = .{ .view = view, .arena = exec.arena };
    var claims: std.ArrayList(missions.Claim) = .empty;
    for ([_]ids.PlayerId{ view.first_player, 1 - view.first_player }) |player| {
        for (view.units) |unit| {
            if (unit.owner != player) continue;
            for (0..view.markers.len) |index| {
                const wanted: missions.Claim = .{ .unit = unit.id, .marker = @intCast(index) };
                if (claimable(&reader, wanted)) try claims.append(exec.arena, wanted);
            }
        }
    }
    return claims.items;
}

/// Asks about the first claim still possible; with none, scoring goes on.
fn askClaims(exec: *Exec, claims: []const missions.Claim) Exec.Error!void {
    for (claims, 0..) |wanted, index| {
        const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
        // An earlier claim may have taken the Marker, or given this Unit one.
        if (!missions.current(exec.view()).?.claimable.?(&reader, wanted)) continue;
        try exec.pushResolution(.{ .scoring = .{ .claims = claims[index..] } });
        return exec.pushDecision(.{ .choice = .{
            .player = reader.owner(wanted.unit),
            .option_count = 2,
            .option_default = claim_option,
            .kind = .claim_marker,
            .unit = wanted.unit,
            .marker = wanted.marker,
        } });
    }
    try scoreAndFinish(exec);
}

fn claim(exec: *Exec, wanted: missions.Claim) Exec.Error!void {
    var marker = exec.view().markers[wanted.marker];
    marker.on_battlefield = false;
    try exec.emit(.{ .marker_changed = .{ .marker = wanted.marker, .value = marker } });
    try exec.emit(.{ .marker_carried = .{ .unit = wanted.unit, .marker = wanted.marker } });
}

/// Who controls the Marker if the Scoring Phase ended now, and the Supply contesting it.
/// `marker` is an index into the view's markers, and the view must load as a board.
pub fn markerControl(reader: *const Reader, marker: u8) Control {
    assert(marker < reader.view.markers.len);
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
        found.supply[unit.owner] +|= supply.objectiveSupply(reader, unit.id, 0);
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
pub fn contestsMarker(
    reader: *const Reader,
    board: *const geometry.Board,
    unit: *const Unit,
    position: geometry.Point,
) bool {
    if (!unit.onBattlefield() or !unit.in_coherency or unit.statuses.burrowed) return false;
    if (scene.isFlying(reader.profile(unit.id))) return false;
    const marker = geometry.line_of_sight.markerViewpoint(position);
    // R-070.
    const level = geometry.standing(board, marker.standingCircle(), false).elevation;
    for (board.bodies) |body| {
        if (body.unit != unit.id) continue;
        const reach = contest_distance_hundredths;
        if (!geometry.circlesWithin(body.circle, marker.circle, reach)) continue;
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
        if (supply.isFinalRound(view)) destroyed[index] +|= reservesSupply(&reader, 1 - player);
        const id = view.mission orelse continue;
        scored[index] = missions.mission(id).score(&reader, player, view.round);
    }
    for (destroyed, scored, 0..) |from_supply, from_mission, index| {
        try award(exec, @intCast(index), from_supply, true);
        try award(exec, @intCast(index), from_mission, false);
    }
    const found = missions.current(exec.view()) orelse return;
    if (found.after_scoring) |hook| try hook(exec);
}

fn award(exec: *Exec, player: ids.PlayerId, amount: u16, from_supply: bool) Exec.Error!void {
    if (amount == 0) return;
    try exec.emit(.{ .victory_points_scored = .{
        .player = player,
        .amount = amount,
        .supply = from_supply,
    } });
}

/// R-088, 8.10: in the final Scoring Phase, Units still in Reserves are Destroyed. No event
/// names them: under Closed Lists the opponent has never seen them. Summoned Units are not used
/// for the Final Score (9.1.9).
fn reservesSupply(reader: *const Reader, owner: ids.PlayerId) u16 {
    var total: u16 = 0;
    for (reader.view.units) |unit| {
        if (unit.owner != owner or unit.deployed or unit.destroyed) continue;
        if (unit.summoned_by != null) continue;
        total +|= reader.currentSupply(unit.id);
    }
    return total;
}

/// 8.9.3. True if the game is over.
fn endGameCheck(exec: *Exec) Exec.Error!bool {
    if (try checkInstantWin(exec)) return true;
    // R-079; R-088: nobody gets the bonus if both are wiped out.
    const alive = [ids.player_count]bool{ hasForces(exec.view(), 0), hasForces(exec.view(), 1) };
    const wiped = !alive[0] or !alive[1];
    if (!wiped and !supply.isFinalRound(exec.view())) return false;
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
        // R-137: a Summoned Unit in Reserves is not Destroyed by the final Round either.
        if (!unit.deployed and (unit.summoned_by != null or !supply.isFinalRound(view))) {
            return true;
        }
    }
    return false;
}

fn leading(view: *const GameView) ?ids.PlayerId {
    const first = view.players[0].victory_points;
    const second = view.players[1].victory_points;
    if (first == second) return null;
    return if (first > second) 0 else 1;
}

/// 8.9.5 and 8.9.6, then the next Round: fewer Victory Points takes the First Player Marker.
fn cleanUp(exec: *Exec) Exec.Error!void {
    // Cleanup drops tokens without events; a Bile Bomb leaves its Creep Tumor first.
    for (exec.view().tokens) |token| {
        if (token.kind == .bile_bomb and !token.stay_in_play) try tokens.remove(exec, token);
    }
    try activation.clearForced(exec);
    try exec.emit(.round_cleaned_up);
    try missions.beforeInitiative(exec, exec.view().round + 1);
    const first = if (leading(exec.view())) |leader|
        1 - leader
    else
        try dice.rollOff(exec, .roll_off);
    try exec.emit(.{ .first_player_set = .{ .player = first } });
    try phases.startRound(exec);
}

test "an End of the Round Status grant lasts through the round_ending window, then ends" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{
            .{ .id = 1, .owner = 0, .profile = .stalker, .deployed = false, .models = &.{} },
            .{ .id = 2, .owner = 1, .profile = .marine, .deployed = false, .models = &.{} },
        },
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    try exec.popDecision();
    try exec.emit(.{ .phase_started = .{ .round = 1, .phase = .scoring } });
    try exec.emit(.{ .effect_added = .{ .unit = 1, .effect = .{
        .source = .path_of_shadows,
        .kind = .{ .status_grant = .hidden },
    } } });
    try exec.emit(.{ .status_changed = .{ .unit = 1, .status = .hidden, .on = true } });
    try closeEffects(&exec);
    // Whatever reacts to the Round ending still sees the Stalker HIDDEN.
    try std.testing.expect(state.public.findUnit(1).?.statuses.hidden);
    for (0..4) |_| {
        if (state.resolving.len == 0) break;
        var waiting = exec.popResolution().kind.scoring;
        try @"resume"(&exec, &waiting);
    }
    try std.testing.expectEqual(2, state.public.round);
    try std.testing.expect(!state.public.findUnit(1).?.statuses.hidden);
    try std.testing.expectEqual(0, state.public.findUnit(1).?.effects.len);
}

// The effects are listed by hand: no ability acts at the End of the Round yet.
test "R-061 a player orders their own End of Round effects" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    try exec.popDecision();
    try exec.emit(.{ .phase_started = .{ .round = 1, .phase = .scoring } });
    const one: phases.RoundEffect =
        .{ .player = 0, .owner = .{ .card = 0 }, .ability = .stimpack };
    var two = one;
    two.ability = .medpack;
    try phases.resolveEffects(&exec, &.{ one, two }, .end);
    const asked = state.public.decisionTop().?.choice;
    try std.testing.expectEqual(.effect_order, asked.kind);
    try std.testing.expectEqual(2, asked.option_count);
    try std.testing.expectEqual(.wrong_decision, (try handleChoose(&exec, 0, 2)).?);
    try std.testing.expectEqual(null, try handleChoose(&exec, 0, 1));
    const rest = state.resolving[0].kind.scoring.effects;
    try std.testing.expectEqual(1, rest.len);
    try std.testing.expectEqual(.stimpack, rest[0].ability);
}
