//! Everything one player may see of a game (ADR-0012). The browser holds this and runs the same
//! `apply` and queries on it as the server.

const std = @import("std");
const data = @import("data");
const geometry = @import("geometry.zig");
const ids = @import("ids.zig");
const Battlefield = @import("battlefield.zig").Battlefield;
const Decision = @import("decision.zig").Decision;
const MissionMarker = @import("marker.zig").MissionMarker;
const Phase = @import("phase.zig").Phase;
const CardIndex = @import("player.zig").CardIndex;
const Player = @import("player.zig").Player;
const RoundEffect = @import("flow/phases.zig").RoundEffect;
const RulesVersion = @import("rules_version.zig").RulesVersion;
const Token = @import("token.zig").Token;
const Unit = @import("unit.zig").Unit;

const marker_count = data.DeploymentCard.mission_marker_count;

pub const GameView = struct {
    rules_version: RulesVersion,
    /// 1 to `round_count_max`.
    round: u8,
    phase: Phase,
    map: Battlefield,
    units: []const Unit,
    /// Bottom first: the last entry is the top, who acts next.
    decisions: []const Decision,
    stage: Stage = .playing,
    mission: ?data.MissionCardId = null,
    deployment: ?data.DeploymentCardId = null,
    roster: Roster = .open,
    players: [ids.player_count]Player = @splat(.{}),
    /// Holder of the First Player Marker.
    first_player: ids.PlayerId = 0,
    /// No one else may claim the marker this Phase.
    first_player_locked: bool = false,
    /// Whose Activation is running (2.5).
    active_player: ?ids.PlayerId = null,
    /// Terrain taken off the battlefield (Grass). A list, because a 64-bit mask is more than a
    /// JavaScript number holds.
    removed_terrain: []const ids.TerrainId = &.{},
    /// Index 0 is Mission Marker 1.
    markers: [marker_count]MissionMarker = @splat(.{}),
    tokens: []const Token = &.{},
    result: ?GameResult = null,
    /// The Unit that must activate next.
    next_activation: ?ids.UnitId = null,
    /// For each player, the Activations it takes in a row from its next turn (Executor's Will).
    /// Not `u8`: the generated TypeScript would take `[2]u8` for a string.
    activations_owed: [ids.player_count]u16 = @splat(0),
    /// No new Unit takes an id below this: the id of a removed Unit is never reused.
    unit_id_next: ids.UnitId = 0,
    /// No new token takes an id below this: the id of a removed token is never reused.
    token_id_next: u16 = 0,
    /// The Charge the top Decision's move belongs to, for its owner. Filled by `game.view` from
    /// the Resolution stack, never by an event, and not in the State hash: a browser that heard
    /// the declaration knows it already; one that reloaded mid-Charge reads it here.
    charge: ?ChargeDeclared = null,
    /// What each option of the top `effect_order` Choice resolves, in option order, for its
    /// chooser. Filled and left out of the State hash as `charge` is; a browser applying events
    /// takes it from the server's `events` message.
    effect_options: []const RoundEffect = &.{},
    /// What each option of the top generic Choice does, in option order, for its chooser.
    /// Filled and left out of the State hash as `effect_options` is.
    choice_options: []const ChoiceOption = &.{},

    pub const Stage = enum { draft, playing, ended };
    pub const Roster = enum { open, closed };

    /// The map's terrain still on the battlefield, one bit per piece.
    pub fn present(view: *const GameView) geometry.TerrainMask {
        const terrain_count = @min(view.map.terrain.len, geometry.limits.terrain_count_max);
        var mask = geometry.allPresent(terrain_count);
        for (view.removed_terrain) |id| {
            if (id >= terrain_count) continue;
            mask &= ~geometry.terrainBit(id);
        }
        return mask;
    }

    pub fn decisionTop(view: *const GameView) ?Decision {
        if (view.decisions.len == 0) return null;
        return view.decisions[view.decisions.len - 1];
    }

    pub fn findUnit(view: *const GameView, unit_id: ids.UnitId) ?*const Unit {
        for (view.units) |*unit| {
            if (unit.id == unit_id) return unit;
        }
        return null;
    }

    pub fn findToken(view: *const GameView, token_id: u16) ?*const Token {
        for (view.tokens) |*token| {
            if (token.id == token_id) return token;
        }
        return null;
    }
};

/// One option of a generic Choice an ability asks.
pub const ChoiceOption = union(enum) {
    /// Readies this Exhausted Tactical Card of the chooser's (R-122).
    ready_card: CardIndex,
    /// Leaves this Unit where it is.
    stay: ids.UnitId,
    /// Returns this Unit to Reserves.
    return_to_reserves: ids.UnitId,
};

pub const ChargeDeclared = struct {
    unit: ids.UnitId,
    /// The declared Leading Model.
    leader: ids.ModelIndex,
    /// The declared targets still on the battlefield, in declared order.
    targets: []const ids.UnitId,
};

pub const GameResult = struct {
    /// Null is a draw.
    winner: ?ids.PlayerId,
    reason: EndReason,
};

pub const EndReason = enum { concede, instant_win, final_score };

/// Hard limit: a game lasts up to 5 rounds (rules 8.1).
pub const round_count_max = 5;

test "the web fixture parses as a GameView" {
    const fixture = @embedFile("game_view_fixture");
    const parsed = try std.json.parseFromSlice(GameView, std.testing.allocator, fixture, .{});
    defer parsed.deinit();
    const view = parsed.value;

    try std.testing.expectEqual(@as(usize, 2), view.units.len);
    try std.testing.expect(view.map.terrain.len >= 2);
    try view.map.validate();
    try std.testing.expect(view.round >= 1);
    try std.testing.expect(view.round <= round_count_max);
    try std.testing.expect(view.decisionTop() != null);
}
