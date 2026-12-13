//! What a player or a spectator (null) may not see of a view (ADR-0012). Under Closed Lists a
//! Unit that has never been on the battlefield is hidden from everyone but its owner. A Unit back
//! in Reserves keeps its Models, a destroyed one stays known, and one revealed in Reserves (it
//! used an ability there) is known from then. Once the game ends, nothing is hidden.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const Trigger = @import("trigger.zig").Trigger;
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
        // Null for the viewer's own side.
        const hidden_count = &seen.players[unit.owner].reserves_hidden;
        if (hidden_count.* != null and isHidden(&unit)) {
            hidden_count.* = hidden_count.*.? + 1;
        } else {
            units.appendAssumeCapacity(unit);
        }
    }
    seen.units = units.items;
    return seen;
}

/// Whether the opponent may not see `unit` under Closed Lists, while the game runs.
pub fn isHidden(unit: *const Unit) bool {
    return !unit.deployed and !unit.destroyed and unit.models.len == 0 and !unit.revealed;
}

/// Would sending `event` tell someone of a Unit hidden from them? `view` is the one before it.
/// Events are not redacted, so the server must never emit such an event. `unit_deployed` and
/// `unit_revealed` are the ones that reveal.
pub fn namesHidden(view: *const GameView, event: Event) bool {
    if (!hides(view)) return false;
    return switch (event) {
        .decision_pushed => |decision| decisionNamesHidden(view, decision),
        .model_moved => |moved| isHiddenId(view, moved.unit),
        .wound_applied => |wound| isHiddenId(view, wound.unit),
        .model_removed => |removed| isHiddenId(view, removed.unit),
        .unit_activated, .activation_cleared, .charge_failed => |ref| isHiddenId(view, ref.unit),
        .unit_returned_to_reserves => |ref| isHiddenId(view, ref.unit),
        .activation_marked => |marked| isHiddenId(view, marked.unit),
        .leading_model_moved => |moved| isHiddenId(view, moved.unit),
        .coherency_set => |set| isHiddenId(view, set.unit),
        .disengaged => |disengaged| isHiddenId(view, disengaged.unit),
        .charge_declared => |charge| isHiddenId(view, charge.unit) or
            anyHidden(view, charge.targets),
        .attack_declared => |attack| attackNamesHidden(view, attack),
        .damage_added => |damage| isHiddenId(view, damage.unit),
        .damage_removed => |damage| isHiddenId(view, damage.unit),
        .damage_dealt => |damage| isHiddenId(view, damage.unit),
        .supply_reduced => |reduced| isHiddenId(view, reduced.unit),
        .marker_carried => |held| isHiddenId(view, held.unit),
        .status_changed => |changed| isHiddenId(view, changed.unit),
        .effect_added => |added| isHiddenId(view, added.unit) or
            isHiddenId(view, added.effect.from_unit),
        .effect_removed => |removed| isHiddenId(view, removed.unit),
        .ability_used => |used| abilityNamesHidden(view, used),
        .token_added => |token| isHiddenId(view, token.from_unit),
        .unit_deployed, .unit_revealed, .phase_started, .decision_resolved, .dice_rolled => false,
        .stage_changed, .colour_set, .card_drafted, .mission_set, .deployment_set => false,
        .first_player_set, .round_started, .player_passed, .terrain_removed => false,
        .attack_pools, .card_exhausted, .token_removed, .marker_changed => false,
        .victory_points_scored, .round_cleaned_up, .phase_cleaned_up, .game_ended => false,
        .activation_started => false,
        .model_returned => |returned| isHiddenId(view, returned.unit),
        .unit_removed => |ref| isHiddenId(view, ref.unit),
        .next_activation_set => |set| isHiddenId(view, set.unit),
        .weapons_fired_cut => |cut| isHiddenId(view, cut.unit),
        .activations_owed_set => false,
        .card_readied, .token_moved, .edge_denied => false,
    };
}

fn hides(view: *const GameView) bool {
    return view.roster == .closed and view.stage != .ended;
}

fn isHiddenId(view: *const GameView, id: ?ids.UnitId) bool {
    const unit = view.findUnit(id orelse return false) orelse return false;
    return isHidden(unit);
}

fn anyHidden(view: *const GameView, units: []const ids.UnitId) bool {
    for (units) |id| {
        if (isHiddenId(view, id)) return true;
    }
    return false;
}

fn attackNamesHidden(view: *const GameView, attack: Event.AttackDeclared) bool {
    if (attack.spotter) |spotter| {
        if (isHiddenId(view, spotter.unit)) return true;
    }
    return isHiddenId(view, attack.unit) or isHiddenId(view, attack.target);
}

fn decisionNamesHidden(view: *const GameView, decision: Decision) bool {
    return switch (decision) {
        .activation, .draft_pick => false,
        .choice => |choice| isHiddenId(view, choice.unit),
        .reaction_window => |window| triggerNamesHidden(view, window.trigger),
        .unit_turn => |turn| isHiddenId(view, turn.unit),
        .charge_move => |move| isHiddenId(view, move.unit),
        .displacement => |moved| isHiddenId(view, moved.unit),
        .casualties => |casualties| isHiddenId(view, casualties.unit),
        .ability_input => |input| switch (input.owner) {
            .unit => |id| isHiddenId(view, id),
            .card => false,
        },
    };
}

fn triggerNamesHidden(view: *const GameView, trigger: Trigger) bool {
    const named = trigger.named();
    for (named.single) |id| {
        if (isHiddenId(view, id)) return true;
    }
    return anyHidden(view, named.listed);
}

fn abilityNamesHidden(view: *const GameView, used: Event.AbilityUsed) bool {
    switch (used.owner) {
        .unit => |id| if (isHiddenId(view, id)) return true,
        .card => {},
    }
    for (used.targets) |target| {
        const named: ?ids.UnitId = switch (target) {
            .unit => |id| id,
            .model => |model| model.unit,
            .point, .marker, .card, .token, .edge => null,
        };
        if (isHiddenId(view, named)) return true;
    }
    return isHiddenId(view, used.unit);
}
