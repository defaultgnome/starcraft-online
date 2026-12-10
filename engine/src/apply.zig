//! What each event does to a view, on the server and in the browser. It validates instead of
//! asserting (the browser passes views and events from JavaScript), and never writes through a
//! slice of the view: a changed slice is a copy from `arena`, so old views stay as they were.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const ability_limits = @import("ability_limits.zig");
const content = @import("content.zig");
const loadout = @import("rules/loadout.zig");
const scene = @import("query/scene.zig");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const effect = @import("effect.zig");
const game_view = @import("game_view.zig");
const token_file = @import("token.zig");
const marker_file = @import("marker.zig");
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const GameView = game_view.GameView;
const MissionMarker = marker_file.MissionMarker;
const player_file = @import("player.zig");
const Player = player_file.Player;
const EdgeRef = player_file.EdgeRef;
const CardState = @import("player.zig").CardState;
const Token = token_file.Token;
const Unit = @import("unit.zig").Unit;
const Model = @import("unit.zig").Model;

/// Hard limit for the rules: reactions and choices nest only a few deep. `apply` still checks
/// it, because in the browser its input comes from JavaScript.
pub const decision_stack_depth_max = 16;

/// Hard limit: every Unit has a Model on the board, so there are no more Units than Models.
const unit_count_max = geometry.limits.unit_count_max;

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
    TooManyModels,
    OutsideBattlefield,
    InvalidBase,
    InvalidToken,
    DuplicateToken,
    TokenIdReused,
    UnknownWeapon,
    UnitDestroyed,
    InvalidEdge,
    EdgesFull,
    UnitIdReused,
    UnitNotOnBattlefield,
};

/// Applies one event. On an error the view means what it meant before.
pub fn apply(arena: Allocator, game: *GameView, event: Event) ApplyError!void {
    switch (event) {
        .phase_started => |started| try startPhase(game, started),
        .decision_pushed => |decision| try pushDecision(arena, game, decision),
        .decision_resolved => try popDecision(game),
        .unit_deployed => |unit| try deployUnit(arena, game, deployedNow(unit, game.round)),
        .unit_revealed => |unit| try deployUnit(arena, game, unit),
        .model_returned => |returned| try returnModel(arena, game, returned),
        .unit_removed => |removed| try removeUnit(arena, game, removed.unit),
        .model_moved => |moved| _ = try moveModel(arena, game, moved.unit, moved.model, moved.to),
        .model_removed => |removed| try removeModel(arena, game, removed),
        .stage_changed => |stage| game.stage = stage,
        .colour_set => |set| (try playerOf(game, set.player)).colour = set.colour,
        .mission_set => |mission| game.mission = mission,
        .deployment_set => |deployment| setDeployment(game, deployment),
        .first_player_set => |set| try setFirstPlayer(game, set),
        .round_started => |started| try startRound(arena, game, started.round),
        .unit_activated => |activated| try activateUnit(game, activated.unit),
        .activation_started => |started| try startActivation(game, started.player),
        .activation_marked => |marked| try markActivation(arena, game, marked),
        .activation_cleared => |cleared| {
            (try unitOf(arena, game, cleared.unit)).activated_in = null;
        },
        .player_passed => |passed| try pass(arena, game, passed.player),
        .leading_model_moved => |moved| try moveLeadingModel(arena, game, moved),
        .terrain_removed => |removed| try removeTerrain(arena, game, removed.terrain),
        .coherency_set => |set| (try unitOf(arena, game, set.unit)).in_coherency = set.in_coherency,
        .disengaged => |disengaged| {
            (try unitOf(arena, game, disengaged.unit)).disengage_penalty = disengaged.penalty;
        },
        .damage_added => |added| (try unitOf(arena, game, added.unit)).damage +|= added.amount,
        .damage_removed => |removed| {
            (try unitOf(arena, game, removed.unit)).damage -|= removed.amount;
        },
        .supply_reduced => |reduced| {
            (try playerOf(game, reduced.owner)).supply_lost_round +|= reduced.amount;
        },
        .unit_returned_to_reserves => |returned| {
            try returnToReserves(arena, game, returned.unit);
        },
        .status_changed => |changed| {
            setStatus(try unitOf(arena, game, changed.unit), changed.status, changed.on);
        },
        .effect_added => |added| try addEffect(arena, game, added),
        .effect_removed => |removed| try removeEffect(arena, game, removed),
        .ability_used => |used| try recordUse(arena, game, used),
        .card_exhausted => |held| try setExhausted(arena, game, held.player, held.card, true),
        .token_added => |token| try addToken(arena, game, token),
        .token_removed => |removed| try removeToken(arena, game, removed.id),
        .token_moved => |moved| try moveToken(arena, game, moved),
        .card_readied => |held| try setExhausted(arena, game, held.player, held.card, false),
        .edge_denied => |denied| try denyEdge(arena, game, denied),
        .next_activation_set => |set| try setNextActivation(game, set.unit),
        .activations_owed_set => |owed| {
            if (owed.player >= ids.player_count) return error.PlayerOutOfRange;
            game.activations_owed[owed.player] = owed.count;
        },
        .weapons_fired_cut => |cut| try cutWeapons(arena, game, cut),
        .marker_changed => |changed| try setMarker(game, changed.marker, changed.value),
        .marker_carried => |held| try carryMarker(arena, game, held),
        .victory_points_scored => |scored| try score(arena, game, scored),
        .round_cleaned_up => try cleanUpRound(arena, game),
        .phase_cleaned_up => try cleanUpPhase(arena, game),
        .game_ended => |result| try endGame(game, result),
        // For the log and the animation only; `wound_applied` is never emitted.
        .dice_rolled, .wound_applied, .card_drafted, .charge_declared => {},
        .charge_failed, .attack_pools => {},
        .attack_declared => |declared| try recordWeapon(arena, game, declared),
    }
}

fn deployedNow(unit: Unit, round: u8) Unit {
    var deployed = unit;
    deployed.deployed_round = round;
    return deployed;
}

fn markActivation(
    arena: Allocator,
    game: *GameView,
    marked: Event.ActivationMarked,
) ApplyError!void {
    const unit = try unitOf(arena, game, marked.unit);
    unit.activated_in = marked.phase;
    unit.weapons_fired = &.{};
}

fn setExhausted(
    arena: Allocator,
    game: *GameView,
    player: ids.PlayerId,
    card: u16,
    exhausted: bool,
) ApplyError!void {
    (try cardOf(arena, game, player, card)).exhausted = exhausted;
}

fn setNextActivation(game: *GameView, next: ?ids.UnitId) ApplyError!void {
    if (next) |id| _ = try existing(game, id);
    game.next_activation = next;
}

fn cutWeapons(arena: Allocator, game: *GameView, cut: Event.WeaponsFiredCut) ApplyError!void {
    const unit = try unitOf(arena, game, cut.unit);
    if (cut.count > unit.weapons_fired.len) return error.UnknownWeapon;
    unit.weapons_fired = unit.weapons_fired[0..cut.count];
}

/// An id, not a slot: an upgrade lost with its Model moves later slots down.
fn recordWeapon(arena: Allocator, game: *GameView, declared: anytype) ApplyError!void {
    const unit = try unitOf(arena, game, declared.unit);
    const carried = loadout.ofUnit(game.rules_version, unit);
    if (declared.weapon >= carried.count) return error.UnknownWeapon;
    const id = carried.weapons[declared.weapon].weapon.id;
    if (std.mem.findScalar(data.WeaponId, unit.weapons_fired, id) != null) return;
    const added: []const data.WeaponId = &.{id};
    unit.weapons_fired = try std.mem.concat(arena, data.WeaponId, &.{ unit.weapons_fired, added });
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
    try checkDecision(game, decision);
    game.decisions = try appended(Decision, arena, game.decisions, decision);
    // An activation decision is the bottom of a Phase: no Activation is running.
    if (decision == .activation) game.active_player = null;
}

/// Everyone and everything a decision names is in the view.
fn checkDecision(game: *const GameView, decision: Decision) ApplyError!void {
    if (decision.player() >= ids.player_count) return error.PlayerOutOfRange;
    switch (decision) {
        .activation, .choice, .draft_pick => {},
        .reaction_window => |window| {
            const named = window.trigger.named();
            for (named.single) |unit| {
                if (unit) |id| _ = try existing(game, id);
            }
            for (named.listed) |id| _ = try existing(game, id);
        },
        .unit_turn => |turn| _ = try existing(game, turn.unit),
        .displacement => |moved| _ = try existing(game, moved.unit),
        .charge_move => |move| _ = try existing(game, move.unit),
        .ability_input => |input| switch (input.owner) {
            .unit => |id| _ = try existing(game, id),
            .card => |index| {
                const cards = game.players[input.player].cards;
                if (index >= cards.len) return error.CardOutOfRange;
            },
        },
        .casualties => |casualties| {
            const unit = try existing(game, casualties.unit);
            for (casualties.default) |model| {
                if (model >= unit.models.len) return error.ModelOutOfRange;
            }
        },
    }
}

fn existing(game: *const GameView, id: ids.UnitId) ApplyError!*const Unit {
    return game.findUnit(id) orelse error.UnitNotFound;
}

fn popDecision(game: *GameView) ApplyError!void {
    if (game.decisions.len == 0) return error.DecisionStackEmpty;
    // `charge` belongs to the Charge move on top: once made, a snapshot's copy is stale.
    if (game.decisions[game.decisions.len - 1] == .charge_move) game.charge = null;
    game.decisions = game.decisions[0 .. game.decisions.len - 1];
}

/// Replaces the Unit, or adds it where its id sorts: a redacted view lacks it until now.
fn deployUnit(arena: Allocator, game: *GameView, deployed: Unit) ApplyError!void {
    if (deployed.owner >= ids.player_count) return error.PlayerOutOfRange;
    try checkModels(game, deployed);
    if (game.findUnit(deployed.id) != null) {
        (try unitOf(arena, game, deployed.id)).* = deployed;
        return;
    }
    if (game.units.len >= unit_count_max) return error.TooManyUnits;
    // A Summoned or MORPHED Unit is new to the game.
    const summoned = deployed.summoned_by != null or deployed.morphed;
    if (summoned and deployed.id < game.unit_id_next) return error.UnitIdReused;
    var at: usize = 0;
    while (at < game.units.len and game.units[at].id < deployed.id) at += 1;
    const units = try arena.alloc(Unit, game.units.len + 1);
    @memcpy(units[0..at], game.units[0..at]);
    units[at] = deployed;
    @memcpy(units[at + 1 ..], game.units[at..]);
    game.units = units;
    // A Summoned Unit was never in Reserves, and its id is new to every viewer.
    if (summoned) return retireId(game, deployed.id);
    const owner = &game.players[deployed.owner];
    if (owner.reserves_hidden) |hidden| owner.reserves_hidden = hidden -| 1;
}

fn retireId(game: *GameView, id: ids.UnitId) void {
    game.unit_id_next = @max(game.unit_id_next, id +| 1);
}

/// What the geometry only asserts about a Unit's Models.
fn checkModels(game: *const GameView, deployed: Unit) ApplyError!void {
    if (deployed.models.len > geometry.limits.unit_model_count_max) return error.TooManyModels;
    var on_board: usize = deployed.models.len;
    for (game.units) |unit| {
        if (unit.id != deployed.id and unit.deployed) on_board += unit.models.len;
    }
    if (on_board > geometry.limits.board_model_count_max) return error.TooManyModels;
    for (deployed.models) |model| {
        const radius = model.base.circle.radius;
        if (radius < 1 or radius > geometry.limits.base_radius_max) return error.InvalidBase;
        // A Unit's Models share one card, and so one Base.
        if (radius != deployed.models[0].base.circle.radius) return error.InvalidBase;
        try checkOnBattlefield(game, model.position);
    }
}

fn checkOnBattlefield(game: *const GameView, point: geometry.Point) ApplyError!void {
    if (!scene.onBattlefield(&game.map, point)) return error.OutsideBattlefield;
}

/// Returns the changed Unit, so a caller changes more of it without another allocation.
fn moveModel(
    arena: Allocator,
    game: *GameView,
    unit_id: ids.UnitId,
    index: ids.ModelIndex,
    to: geometry.Point,
) ApplyError!*Unit {
    const unit = try unitOf(arena, game, unit_id);
    if (index >= unit.models.len) return error.ModelOutOfRange;
    try checkOnBattlefield(game, to);
    const models = try arena.dupe(Model, unit.models);
    models[index].position = to;
    unit.models = models;
    return unit;
}

fn moveLeadingModel(
    arena: Allocator,
    game: *GameView,
    moved: Event.LeadingModelMoved,
) ApplyError!void {
    if (moved.path.len == 0) return error.PathEmpty;
    const to = moved.path[moved.path.len - 1];
    const unit = try moveModel(arena, game, moved.unit, moved.model, to);
    unit.statuses.stationary = false;
}

/// The Models carrying Specialist weapons are the last ones (R-045), so the returned Model goes
/// in before them and takes none of their weapons.
fn returnModel(arena: Allocator, game: *GameView, returned: Event.ModelReturned) ApplyError!void {
    const unit = try existing(game, returned.unit);
    if (unit.destroyed) return error.UnitDestroyed;
    if (!unit.onBattlefield()) return error.UnitNotOnBattlefield;
    const model_count = std.math.cast(u8, unit.models.len) orelse return error.TooManyModels;
    const profile = content.unitProfile(game.rules_version, unit.profile);
    // Composition Options are ascending, for a Unit that names none.
    const largest = profile.composition[profile.composition.len - 1].models;
    const starting = unit.model_count_starting;
    if (model_count >= if (starting > 0) starting else largest) return error.TooManyModels;
    var at: u8 = model_count;
    while (at > 0) : (at -= 1) {
        if (loadout.specialistOf(profile, unit.upgrades, model_count, at - 1) == null) break;
    }
    const models = try arena.alloc(Model, unit.models.len + 1);
    @memcpy(models[0..at], unit.models[0..at]);
    models[at] = returned.model;
    @memcpy(models[at + 1 ..], unit.models[at..]);
    var changed = unit.*;
    changed.models = models;
    try checkModels(game, changed);
    (try unitOf(arena, game, returned.unit)).* = changed;
}

/// A carried Mission Marker stays on the battlefield (R-095).
fn removeUnit(arena: Allocator, game: *GameView, id: ids.UnitId) ApplyError!void {
    try returnToReserves(arena, game, id);
    for (game.units, 0..) |unit, index| {
        if (unit.id != id) continue;
        game.units = try without(Unit, arena, game.units, index);
        break;
    }
    if (game.next_activation == id) game.next_activation = null;
    retireId(game, id);
}

fn denyEdge(arena: Allocator, game: *GameView, denied: Event.EdgeDenied) ApplyError!void {
    const player = try playerOf(game, denied.player);
    if (player.edges_denied.len >= player_file.edges_denied_max) return error.EdgesFull;
    const edge: EdgeRef = .{ .side = denied.side, .from = denied.from, .to = denied.to };
    if (!edge.fits(&game.map)) return error.InvalidEdge;
    player.edges_denied = try appended(EdgeRef, arena, player.edges_denied, edge);
}

fn removeModel(arena: Allocator, game: *GameView, removed: Event.ModelRef) ApplyError!void {
    const unit = try unitOf(arena, game, removed.unit);
    if (removed.model >= unit.models.len) return error.ModelOutOfRange;
    try loseSpecialist(arena, game, unit, removed.model);
    unit.models = try without(Model, arena, unit.models, removed.model);
    if (removed.model == 0) unit.first_model_removed = true;
    if (unit.models.len == 0) unit.destroyed = true;
}

/// FAQ: a Specialist's weapon never passes to another Model. The last Models carry them (R-045),
/// so dropping the upgrade with its carrier keeps the others where they are.
fn loseSpecialist(
    arena: Allocator,
    game: *const GameView,
    unit: *Unit,
    model: ids.ModelIndex,
) ApplyError!void {
    const profile = content.unitProfile(game.rules_version, unit.profile);
    const model_count = std.math.cast(u8, unit.models.len) orelse return;
    const carried = std.math.cast(u8, model) orelse return;
    const lost = loadout.specialistOf(profile, unit.upgrades, model_count, carried) orelse return;
    const index = std.mem.findScalar(data.UpgradeId, unit.upgrades, lost).?;
    unit.upgrades = try without(data.UpgradeId, arena, unit.upgrades, index);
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
        // A Skirmish card has no Markers 3 and 4.
        marker.* = if (position) |printed_at| .{
            .position = marker_file.printedPosition(printed_at),
            .activated = activated,
        } else .{ .on_battlefield = false, .activated = false };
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
        if (unit.statuses.burrowed) setStatus(unit, .hidden, true);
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
    try startActivation(game, unit.owner);
}

fn startActivation(game: *GameView, player_id: ids.PlayerId) ApplyError!void {
    if (player_id >= ids.player_count) return error.PlayerOutOfRange;
    game.active_player = player_id;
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

/// A gain of a Status the Unit already has records that it holds it besides any grant.
fn setStatus(unit: *Unit, status: effect.StatusKind, on: bool) void {
    switch (status) {
        inline else => |kind| {
            const name = @tagName(kind);
            @field(unit.statuses_own, name) = on and @field(unit.statuses, name);
            @field(unit.statuses, name) = on;
        },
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

/// A card keeps only its "Once per Game" use: once per Round is its exhaustion.
fn recordUse(arena: Allocator, game: *GameView, used: Event.AbilityUsed) ApplyError!void {
    const player = try playerOf(game, used.player);
    const limits = ability_limits.of(game.rules_version, used.ability);
    switch (used.owner) {
        .card => |index| {
            // Both are found before either changes, so an error leaves the view as it was.
            const acting = if (used.unit) |id| try unitOf(arena, game, id) else null;
            const card = try cardOf(arena, game, used.player, index);
            // Rules 10.2: once per Round for the acting Unit, whichever copy of the card.
            if (acting) |unit| try recordOnce(arena, &unit.used_round, used.ability);
            if (limits.once_per_game) card.used_game = true;
        },
        .unit => |unit_id| {
            const unit = try unitOf(arena, game, unit_id);
            const list = if (limits.once_per_game) &unit.used_game else &unit.used_round;
            try recordOnce(arena, list, used.ability);
        },
    }
    if (limits.reaction) player.reaction_used = true;
}

fn recordOnce(
    arena: Allocator,
    list: *[]const data.AbilityId,
    ability: data.AbilityId,
) ApplyError!void {
    if (std.mem.findScalar(data.AbilityId, list.*, ability) != null) return;
    list.* = try appended(data.AbilityId, arena, list.*, ability);
}

fn addToken(arena: Allocator, game: *GameView, token: Token) ApplyError!void {
    if (token.owner >= ids.player_count) return error.PlayerOutOfRange;
    if (game.tokens.len >= token_file.tokens_max) return error.TokensFull;
    for (game.tokens) |held| {
        if (held.id == token.id) return error.DuplicateToken;
    }
    if (token.id < game.token_id_next) return error.TokenIdReused;
    try checkTokenCircle(game, token.circle);
    game.tokens = try appended(Token, arena, game.tokens, token);
    game.token_id_next = @max(game.token_id_next, token.id +| 1);
}

fn checkTokenCircle(game: *const GameView, circle: geometry.Circle) ApplyError!void {
    const radius = circle.radius;
    if (radius < 1 or radius > geometry.limits.token_radius_max) return error.InvalidToken;
    try checkOnBattlefield(game, circle.centre);
}

fn moveToken(arena: Allocator, game: *GameView, moved: Event.TokenMoved) ApplyError!void {
    for (game.tokens, 0..) |token, index| {
        if (token.id != moved.id) continue;
        try checkTokenCircle(game, moved.circle);
        const tokens = try arena.dupe(Token, game.tokens);
        tokens[index].circle = moved.circle;
        game.tokens = tokens;
        return;
    }
    return error.TokenNotFound;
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
    try checkOnBattlefield(game, value.position);
    game.markers[index] = value;
}

/// A carried Mission Marker never leaves the battlefield with its Unit (R-095).
fn returnToReserves(arena: Allocator, game: *GameView, id: ids.UnitId) ApplyError!void {
    const unit = try unitOf(arena, game, id);
    // Checked before anything changes: a refused event leaves the Unit as it was.
    if (unit.carrying_marker) |index| {
        if (index >= game.markers.len) return error.MarkerOutOfRange;
    }
    unit.deployed = false;
    const index = unit.carrying_marker orelse return;
    const marker = &game.markers[index];
    marker.on_battlefield = true;
    if (unit.models.len > 0) marker.position = unit.models[0].position;
    unit.carrying_marker = null;
}

fn carryMarker(arena: Allocator, game: *GameView, held: Event.MarkerCarried) ApplyError!void {
    if (held.marker) |index| {
        if (index >= game.markers.len) return error.MarkerOutOfRange;
    }
    (try unitOf(arena, game, held.unit)).carrying_marker = held.marker;
}

fn score(arena: Allocator, game: *GameView, scored: Event.VictoryPointsScored) ApplyError!void {
    const player = try playerOf(game, scored.player);
    player.victory_points +|= scored.amount;
    if (scored.supply) player.victory_points_supply +|= scored.amount;
    player.score_log = try appended(player_file.ScoreEntry, arena, player.score_log, .{
        .round = game.round,
        .amount = scored.amount,
        .supply = scored.supply,
        .marker = scored.marker,
    });
}

/// Rules 8.9.5 and 10.1: what lasts to the end of the Round ends.
fn cleanUpRound(arena: Allocator, game: *GameView) ApplyError!void {
    const units = try arena.dupe(Unit, game.units);
    for (units) |*unit| {
        unit.effects = try lasting(arena, unit.effects, effect.Effect.kept_by_round_cleanup);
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
        player.edges_denied = &.{};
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
        unit.effects = try lasting(arena, unit.effects, effect.Effect.kept_by_phase_cleanup);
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
    // Nothing is hidden once the game is over.
    for (&game.players) |*player| player.reserves_hidden = null;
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
