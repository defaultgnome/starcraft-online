//! What a player or a spectator (null) may not see of a view (ADR-0012). Under Closed Lists that
//! is the opponent's Units that have never been on the battlefield: those with no Models yet.
//! A Unit back in Reserves keeps its Models, so it stays seen. Once the game ends, all is seen.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const GameView = @import("game_view.zig").GameView;
const Unit = @import("unit.zig").Unit;

/// The result borrows `view`'s slices, except `units` under Closed Lists.
pub fn redact(arena: Allocator, view: GameView, player: ?ids.PlayerId) Allocator.Error!GameView {
    if (!hides(&view)) return view;
    var seen = view;
    for (&seen.players, 0..) |*owner, id| {
        const own = if (player) |viewer| viewer == id else false;
        owner.reserves_hidden = if (own) null else 0;
    }
    var units: std.ArrayList(Unit) = try .initCapacity(arena, view.units.len);
    for (view.units) |unit| {
        const hidden = &seen.players[unit.owner].reserves_hidden;
        if (hidden.* != null and unseen(&unit)) {
            hidden.* = hidden.*.? + 1;
        } else {
            units.appendAssumeCapacity(unit);
        }
    }
    seen.units = units.items;
    return seen;
}

/// Would sending `event` tell someone of a Unit they may not see? `view` is the one before it.
/// Events are not redacted, so the server must never emit such an event. `unit_deployed` is the
/// one that reveals.
pub fn namesHidden(view: *const GameView, event: Event) bool {
    if (!hides(view)) return false;
    return switch (event) {
        .decision_pushed => |decision| decisionNamesHidden(view, decision),
        .model_moved => |e| isHidden(view, e.unit),
        .wound_applied => |e| isHidden(view, e.unit),
        .model_removed => |e| isHidden(view, e.unit),
        .unit_activated, .activation_cleared, .charge_failed => |e| isHidden(view, e.unit),
        .unit_returned_to_reserves => |e| isHidden(view, e.unit),
        .activation_marked => |e| isHidden(view, e.unit),
        .leading_model_moved => |e| isHidden(view, e.unit),
        .coherency_set => |e| isHidden(view, e.unit),
        .disengaged => |e| isHidden(view, e.unit),
        .charge_declared => |e| isHidden(view, e.unit) or anyHidden(view, e.targets),
        .attack_declared => |e| isHidden(view, e.unit) or isHidden(view, e.target) or
            (e.spotter != null and isHidden(view, e.spotter.?.unit)),
        .damage_added => |e| isHidden(view, e.unit),
        .damage_removed => |e| isHidden(view, e.unit),
        .supply_reduced => |e| isHidden(view, e.unit),
        .status_changed => |e| isHidden(view, e.unit),
        .effect_added => |e| isHidden(view, e.unit) or isHidden(view, e.effect.from_unit),
        .effect_removed => |e| isHidden(view, e.unit),
        .ability_used => |e| abilityNamesHidden(view, e),
        .token_added => |token| isHidden(view, token.from_unit),
        .unit_deployed, .phase_started, .decision_resolved, .dice_rolled => false,
        .stage_changed, .colour_set, .card_drafted, .mission_set, .deployment_set => false,
        .first_player_set, .round_started, .player_passed, .terrain_removed => false,
        .attack_pools, .card_exhausted, .token_removed, .marker_changed => false,
        .victory_points_scored, .round_cleaned_up, .phase_cleaned_up, .game_ended => false,
    };
}

fn hides(view: *const GameView) bool {
    return view.roster == .closed and view.stage != .ended;
}

fn unseen(unit: *const Unit) bool {
    return !unit.deployed and unit.models.len == 0;
}

fn isHidden(view: *const GameView, id: ?ids.UnitId) bool {
    const unit = view.findUnit(id orelse return false) orelse return false;
    return unseen(unit);
}

fn anyHidden(view: *const GameView, units: []const ids.UnitId) bool {
    for (units) |id| {
        if (isHidden(view, id)) return true;
    }
    return false;
}

fn decisionNamesHidden(view: *const GameView, decision: Decision) bool {
    return switch (decision) {
        .activation, .choice, .draft_pick => false,
        .reaction_window => |window| isHidden(view, window.trigger_unit) or
            anyHidden(view, window.targets),
        .unit_turn => |turn| isHidden(view, turn.unit),
        .charge_move => |move| isHidden(view, move.unit),
        .casualties => |casualties| isHidden(view, casualties.unit),
    };
}

fn abilityNamesHidden(view: *const GameView, used: Event.AbilityUsed) bool {
    switch (used.owner) {
        .unit => |id| if (isHidden(view, id)) return true,
        .card => {},
    }
    for (used.targets) |target| {
        const named: ?ids.UnitId = switch (target) {
            .unit => |id| id,
            .model => |model| model.unit,
            .point, .marker => null,
        };
        if (isHidden(view, named)) return true;
    }
    return isHidden(view, used.unit);
}
