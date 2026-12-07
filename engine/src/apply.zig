//! What each event does to a view, on the server and in the browser. It validates instead of
//! asserting (the browser passes views and events from JavaScript), and never writes through a
//! slice of the view: a changed slice is a copy from `arena`, so old views stay as they were.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const ability_limits = @import("ability_limits.zig");
const content = @import("content.zig");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const effect = @import("effect.zig");
const game_view = @import("game_view.zig");
const token_file = @import("token.zig");
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const GameView = game_view.GameView;
const MissionMarker = @import("marker.zig").MissionMarker;
const Player = @import("player.zig").Player;
const CardState = @import("player.zig").CardState;
const Token = token_file.Token;
const Unit = @import("unit.zig").Unit;
const Model = @import("unit.zig").Model;

/// Hard limit for the rules: reactions and choices nest only a few deep. `apply` still checks
/// it, because in the browser its input comes from JavaScript.
pub const decision_stack_depth_max = 16;

/// Hard limit: every Unit has a Model on the board, so there are no more Units than Models.
const unit_count_max = geometry.limits.board_model_count_max;

/// Why `apply` refused an event. Only malformed input reaches these: a server applying its own
/// events asserts they never happen.
pub const ApplyError = Allocator.Error || error{
    RoundOutOfRange,
    DecisionStackFull,
    DecisionStackEmpty,
    UnitNotFound,
    TooManyUnits,
    ModelOutOfRange,
    PlayerOutOfRange,
    MarkerOutOfRange,
    CardOutOfRange,
    TerrainOutOfRange,
    TokenNotFound,
    TokensFull,
    EffectsFull,
    PathEmpty,
};

/// Applies one event. On an error the view means what it meant before.
pub fn apply(arena: Allocator, game: *GameView, event: Event) ApplyError!void {
    switch (event) {
        .phase_started => |e| try startPhase(game, e),
        .decision_pushed => |e| try pushDecision(arena, game, e),
        .decision_resolved => try popDecision(game),
        .unit_deployed => |e| try deployUnit(arena, game, e),
        .model_moved => |e| try moveModel(arena, game, e.unit, e.model, e.to),
        .model_removed => |e| try removeModel(arena, game, e),
        .stage_changed => |e| game.stage = e,
        .colour_set => |e| (try playerOf(game, e.player)).colour = e.colour,
        .mission_set => |e| game.mission = e,
        .deployment_set => |e| setDeployment(game, e),
        .first_player_set => |e| try setFirstPlayer(game, e),
        .round_started => |e| try startRound(arena, game, e.round),
        .unit_activated => |e| try activateUnit(game, e.unit),
        .activation_marked => |e| (try unitOf(arena, game, e.unit)).activated_in = e.phase,
        .activation_cleared => |e| (try unitOf(arena, game, e.unit)).activated_in = null,
        .player_passed => |e| try pass(arena, game, e.player),
        .leading_model_moved => |e| try moveLeadingModel(arena, game, e),
        .terrain_removed => |e| try removeTerrain(arena, game, e.terrain),
        .coherency_set => |e| (try unitOf(arena, game, e.unit)).in_coherency = e.in_coherency,
        .disengaged => |e| (try unitOf(arena, game, e.unit)).disengage_penalty = e.penalty,
        .damage_added => |e| (try unitOf(arena, game, e.unit)).damage +|= e.amount,
        .damage_removed => |e| (try unitOf(arena, game, e.unit)).damage -|= e.amount,
        .supply_reduced => |e| (try playerOf(game, e.owner)).supply_lost_round +|= e.amount,
        .unit_returned_to_reserves => |e| (try unitOf(arena, game, e.unit)).deployed = false,
        .status_changed => |e| setStatus(try unitOf(arena, game, e.unit), e.status, e.on),
        .effect_added => |e| try addEffect(arena, game, e),
        .effect_removed => |e| try removeEffect(arena, game, e),
        .ability_used => |e| try recordUse(arena, game, e),
        .card_exhausted => |e| (try cardOf(arena, game, e.player, e.card)).exhausted = true,
        .token_added => |e| try addToken(arena, game, e),
        .token_removed => |e| try removeToken(arena, game, e.id),
        .marker_changed => |e| try setMarker(game, e.marker, e.value),
        .victory_points_scored => |e| try score(game, e),
        .round_cleaned_up => try cleanUpRound(arena, game),
        .phase_cleaned_up => try cleanUpPhase(arena, game),
        .game_ended => |e| try endGame(game, e),
        // For the log and the animation only; `wound_applied` is never emitted.
        .dice_rolled, .wound_applied, .card_drafted, .charge_declared => {},
        .charge_failed, .attack_declared, .attack_pools => {},
    }
}

fn startPhase(game: *GameView, started: Event.PhaseStarted) ApplyError!void {
    try checkRound(started.round);
    game.round = started.round;
    game.phase = started.phase;
}

fn checkRound(round: u8) ApplyError!void {
    if (round < 1) return error.RoundOutOfRange;
    if (round > game_view.round_count_max) return error.RoundOutOfRange;
}

fn pushDecision(arena: Allocator, game: *GameView, decision: Decision) ApplyError!void {
    if (game.decisions.len >= decision_stack_depth_max) return error.DecisionStackFull;
    game.decisions = try appended(Decision, arena, game.decisions, decision);
    // An activation decision is the bottom of a Phase: no Activation is running.
    if (decision == .activation) game.active_player = null;
}

fn popDecision(game: *GameView) ApplyError!void {
    if (game.decisions.len == 0) return error.DecisionStackEmpty;
    game.decisions = game.decisions[0 .. game.decisions.len - 1];
}

/// Replaces the Unit, or adds it where its id sorts: a redacted view lacks it until now.
fn deployUnit(arena: Allocator, game: *GameView, deployed: Unit) ApplyError!void {
    if (deployed.owner >= ids.player_count) return error.PlayerOutOfRange;
    if (game.findUnit(deployed.id) != null) {
        (try unitOf(arena, game, deployed.id)).* = deployed;
        return;
    }
    if (game.units.len >= unit_count_max) return error.TooManyUnits;
    var at: usize = 0;
    while (at < game.units.len and game.units[at].id < deployed.id) at += 1;
    const units = try arena.alloc(Unit, game.units.len + 1);
    @memcpy(units[0..at], game.units[0..at]);
    units[at] = deployed;
    @memcpy(units[at + 1 ..], game.units[at..]);
    game.units = units;
    const owner = &game.players[deployed.owner];
    if (owner.reserves_hidden) |hidden| owner.reserves_hidden = hidden -| 1;
}

fn moveModel(
    arena: Allocator,
    game: *GameView,
    unit_id: ids.UnitId,
    index: ids.ModelIndex,
    to: geometry.Point,
) ApplyError!void {
    const unit = try unitOf(arena, game, unit_id);
    if (index >= unit.models.len) return error.ModelOutOfRange;
    const models = try arena.dupe(Model, unit.models);
    models[index].position = to;
    unit.models = models;
}

fn moveLeadingModel(
    arena: Allocator,
    game: *GameView,
    moved: Event.LeadingModelMoved,
) ApplyError!void {
    if (moved.path.len == 0) return error.PathEmpty;
    const to = moved.path[moved.path.len - 1];
    try moveModel(arena, game, moved.unit, moved.model, to);
    (try unitOf(arena, game, moved.unit)).statuses.stationary = false;
}

fn removeModel(arena: Allocator, game: *GameView, removed: Event.ModelRef) ApplyError!void {
    const unit = try unitOf(arena, game, removed.unit);
    if (removed.model >= unit.models.len) return error.ModelOutOfRange;
    unit.models = try without(Model, arena, unit.models, removed.model);
    if (unit.models.len == 0) unit.destroyed = true;
}

/// Places the Mission Markers the card prints, on the side the Mission starts them.
fn setDeployment(game: *GameView, id: data.DeploymentCardId) void {
    game.deployment = id;
    const activated = if (game.mission) |mission|
        content.missionCard(game.rules_version, mission).mission_markers_start == .activated
    else
        true;
    const printed = content.deploymentCard(game.rules_version, id).mission_markers;
    for (&game.markers, printed) |*marker, position| {
        marker.* = .{
            .position = .{
                .x = @as(i32, position.x_inches) * 100,
                .y = @as(i32, position.y_inches) * 100,
            },
            .activated = activated,
        };
    }
}

fn setFirstPlayer(game: *GameView, set: Event.FirstPlayerSet) ApplyError!void {
    if (set.player >= ids.player_count) return error.PlayerOutOfRange;
    game.first_player = set.player;
    game.first_player_locked = set.locked;
}

fn startRound(arena: Allocator, game: *GameView, round: u8) ApplyError!void {
    try checkRound(round);
    const units = try arena.dupe(Unit, game.units);
    for (units) |*unit| {
        if (!unit.deployed or unit.destroyed) continue;
        unit.statuses.stationary = true;
        if (unit.statuses.burrowed) unit.statuses.hidden = true;
    }
    game.units = units;
    game.round = round;
    for (&game.players) |*player| {
        player.passed = false;
        player.reaction_used = false;
    }
    for (&game.markers) |*marker| marker.controller_round_start = marker.controller;
}

fn activateUnit(game: *GameView, unit_id: ids.UnitId) ApplyError!void {
    const unit = game.findUnit(unit_id) orelse return error.UnitNotFound;
    if (unit.owner >= ids.player_count) return error.PlayerOutOfRange;
    game.active_player = unit.owner;
    for (&game.players) |*player| player.reaction_used = false;
}

/// Rules 8.4.2: passing marks every deployed Unit that has not activated this Phase.
fn pass(arena: Allocator, game: *GameView, player_id: ids.PlayerId) ApplyError!void {
    const player = try playerOf(game, player_id);
    const units = try arena.dupe(Unit, game.units);
    for (units) |*unit| {
        if (unit.owner != player_id or !unit.deployed or unit.destroyed) continue;
        unit.activated_in = game.phase;
    }
    game.units = units;
    player.passed = true;
}

fn removeTerrain(arena: Allocator, game: *GameView, id: ids.TerrainId) ApplyError!void {
    if (id >= game.map.terrain.len) return error.TerrainOutOfRange;
    if (id >= geometry.limits.terrain_count_max) return error.TerrainOutOfRange;
    if (std.mem.findScalar(ids.TerrainId, game.removed_terrain, id) != null) return;
    game.removed_terrain = try appended(ids.TerrainId, arena, game.removed_terrain, id);
}

fn setStatus(unit: *Unit, status: effect.StatusKind, on: bool) void {
    switch (status) {
        inline else => |kind| @field(unit.statuses, @tagName(kind)) = on,
    }
}

fn addEffect(arena: Allocator, game: *GameView, added: Event.EffectAdded) ApplyError!void {
    const unit = try unitOf(arena, game, added.unit);
    if (effectIndex(unit.effects, added.effect.source)) |index| {
        const effects = try arena.dupe(effect.Effect, unit.effects);
        effects[index] = added.effect;
        unit.effects = effects;
        return;
    }
    if (unit.effects.len >= effect.effects_per_unit_max) return error.EffectsFull;
    unit.effects = try appended(effect.Effect, arena, unit.effects, added.effect);
}

fn removeEffect(arena: Allocator, game: *GameView, removed: Event.EffectRemoved) ApplyError!void {
    const unit = try unitOf(arena, game, removed.unit);
    const index = effectIndex(unit.effects, removed.source) orelse return;
    unit.effects = try without(effect.Effect, arena, unit.effects, index);
}

fn effectIndex(effects: []const effect.Effect, source: data.AbilityId) ?usize {
    for (effects, 0..) |held, index| {
        if (held.source == source) return index;
    }
    return null;
}

/// A card's once-per-Round use is its exhaustion; only "Once per Game" is recorded on it.
fn recordUse(arena: Allocator, game: *GameView, used: Event.AbilityUsed) ApplyError!void {
    const player = try playerOf(game, used.player);
    const limits = ability_limits.of(game.rules_version, used.ability);
    switch (used.owner) {
        .card => |index| {
            const card = try cardOf(arena, game, used.player, index);
            if (limits.once_per_game) card.used_game = true;
        },
        .unit => |unit_id| {
            const unit = try unitOf(arena, game, unit_id);
            const list = if (limits.once_per_game) &unit.used_game else &unit.used_round;
            if (std.mem.findScalar(data.AbilityId, list.*, used.ability) == null) {
                list.* = try appended(data.AbilityId, arena, list.*, used.ability);
            }
        },
    }
    if (limits.reaction) player.reaction_used = true;
}

fn addToken(arena: Allocator, game: *GameView, token: Token) ApplyError!void {
    if (token.owner >= ids.player_count) return error.PlayerOutOfRange;
    if (game.tokens.len >= token_file.tokens_max) return error.TokensFull;
    game.tokens = try appended(Token, arena, game.tokens, token);
}

fn removeToken(arena: Allocator, game: *GameView, id: u16) ApplyError!void {
    for (game.tokens, 0..) |token, index| {
        if (token.id != id) continue;
        game.tokens = try without(Token, arena, game.tokens, index);
        return;
    }
    return error.TokenNotFound;
}

fn setMarker(game: *GameView, index: u8, value: MissionMarker) ApplyError!void {
    if (index >= game.markers.len) return error.MarkerOutOfRange;
    for ([_]?ids.PlayerId{ value.controller, value.controller_round_start }) |controller| {
        if ((controller orelse continue) >= ids.player_count) return error.PlayerOutOfRange;
    }
    game.markers[index] = value;
}

fn score(game: *GameView, scored: Event.VictoryPointsScored) ApplyError!void {
    const player = try playerOf(game, scored.player);
    player.victory_points +|= scored.amount;
    if (scored.supply) player.victory_points_supply +|= scored.amount;
}

/// Rules 8.9.5 and 10.1: what lasts to the end of the Round ends.
fn cleanUpRound(arena: Allocator, game: *GameView) ApplyError!void {
    const units = try arena.dupe(Unit, game.units);
    for (units) |*unit| {
        unit.effects = try lasting(arena, unit.effects, &.{.stay_in_play});
        unit.activated_in = null;
        unit.used_round = &.{};
        unit.disengage_penalty = false;
    }
    var players = game.players;
    for (&players) |*player| {
        const cards = try arena.dupe(CardState, player.cards);
        for (cards) |*card| card.exhausted = false;
        player.cards = cards;
        player.supply_lost_round = 0;
    }
    var tokens: std.ArrayList(Token) = .empty;
    for (game.tokens) |token| {
        if (token.stay_in_play) try tokens.append(arena, token);
    }
    game.units = units;
    game.players = players;
    game.tokens = tokens.items;
}

fn cleanUpPhase(arena: Allocator, game: *GameView) ApplyError!void {
    const units = try arena.dupe(Unit, game.units);
    for (units) |*unit| {
        // No Activation outlasts its Phase.
        unit.effects = try lasting(arena, unit.effects, &.{ .end_of_round, .stay_in_play });
    }
    game.units = units;
    for (&game.players) |*player| {
        player.passed = false;
        player.reaction_used = false;
    }
    game.first_player_locked = false;
    game.active_player = null;
}

fn lasting(
    arena: Allocator,
    effects: []const effect.Effect,
    kept: []const effect.Effect.Expiry,
) ApplyError![]const effect.Effect {
    var out: std.ArrayList(effect.Effect) = .empty;
    for (effects) |held| {
        if (std.mem.findScalar(effect.Effect.Expiry, kept, held.expires) == null) continue;
        try out.append(arena, held);
    }
    return out.items;
}

fn endGame(game: *GameView, result: game_view.GameResult) ApplyError!void {
    if (result.winner) |winner| {
        if (winner >= ids.player_count) return error.PlayerOutOfRange;
    }
    game.result = result;
    game.stage = .ended;
}

/// The Unit in a fresh copy of `units`, free to change.
fn unitOf(arena: Allocator, game: *GameView, id: ids.UnitId) ApplyError!*Unit {
    for (game.units, 0..) |unit, index| {
        if (unit.id != id) continue;
        const units = try arena.dupe(Unit, game.units);
        game.units = units;
        return &units[index];
    }
    return error.UnitNotFound;
}

fn playerOf(game: *GameView, id: ids.PlayerId) ApplyError!*Player {
    if (id >= ids.player_count) return error.PlayerOutOfRange;
    return &game.players[id];
}

/// The card in a fresh copy of the player's cards, free to change.
fn cardOf(
    arena: Allocator,
    game: *GameView,
    player_id: ids.PlayerId,
    index: u16,
) ApplyError!*CardState {
    const player = try playerOf(game, player_id);
    if (index >= player.cards.len) return error.CardOutOfRange;
    const cards = try arena.dupe(CardState, player.cards);
    player.cards = cards;
    return &cards[index];
}

fn appended(comptime T: type, arena: Allocator, slice: []const T, item: T) ApplyError![]const T {
    const out = try arena.alloc(T, slice.len + 1);
    @memcpy(out[0..slice.len], slice);
    out[slice.len] = item;
    return out;
}

fn without(comptime T: type, arena: Allocator, slice: []const T, at: usize) ApplyError![]const T {
    const out = try arena.alloc(T, slice.len - 1);
    @memcpy(out[0..at], slice[0..at]);
    @memcpy(out[at..], slice[at + 1 ..]);
    return out;
}

test {
    _ = @import("apply_test.zig");
}
