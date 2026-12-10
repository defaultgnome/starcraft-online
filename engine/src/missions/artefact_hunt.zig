//! Artefact Hunt: Units claim Mission Markers and escort them home. A carried Marker is off the
//! battlefield until its carrier must drop it.

const std = @import("std");
const assert = std.debug.assert;
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const supply = @import("../rules/supply.zig");
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const circleOf = @import("../abilities/reader.zig").circleOf;
const Unit = @import("../unit.zig").Unit;

/// "From the Start of the Second Round".
const claim_round_min = 2;

/// What the two Scales' cards print.
const Worth = struct { claimed_at_home: u16, unclaimed: u16 };

pub const mission = variant(.{ .claimed_at_home = 4, .unclaimed = 2 });
pub const skirmish = variant(.{ .claimed_at_home = 3, .unclaimed = 1 });

fn variant(comptime worth: Worth) missions.Mission {
    const scorer = struct {
        fn score(reader: *const Reader, player: ids.PlayerId, round: u8) missions.Points {
            _ = round;
            return finalPoints(reader.view, player, worth);
        }
    };
    return .{ .score = scorer.score, .claimable = claimable, .settle = dropOutmassed };
}

/// Nothing but destroyed Supply until the end of the last Round.
fn finalPoints(view: *const GameView, player: ids.PlayerId, worth: Worth) missions.Points {
    var points: missions.Points = .{};
    if (!supply.isFinalRound(view)) return points;
    for (view.units) |*unit| {
        const marker = unit.carrying_marker orelse continue;
        if (unit.owner != player) continue;
        if (atHome(view, unit)) points.markers[marker] +|= worth.claimed_at_home;
    }
    for (0..view.markers.len) |index| {
        if (missions.affinity(index) != view.players[player].colour) continue;
        if (!printed(view, index)) continue;
        if (!carriedBy(view, 1 - player, index)) points.markers[index] +|= worth.unclaimed;
    }
    return points;
}

/// Whether the Deployment Card has this Marker at all.
fn printed(view: *const GameView, marker: usize) bool {
    const id = view.deployment orelse return true;
    return content.deploymentCard(view.rules_version, id).mission_markers[marker] != null;
}

fn carriedBy(view: *const GameView, player: ids.PlayerId, marker: usize) bool {
    for (view.units) |unit| {
        const held = unit.carrying_marker orelse continue;
        if (unit.owner == player and held == marker) return true;
    }
    return false;
}

/// Every Base wholly within one of the owner's Zones of Influence.
fn atHome(view: *const GameView, unit: *const Unit) bool {
    if (!unit.onBattlefield()) return false;
    const card = content.deploymentCard(view.rules_version, view.deployment orelse return false);
    for (unit.models) |model| {
        const circle = circleOf(model);
        for (card.entry_edges) |edge| {
            if (edge.colour != view.players[unit.owner].colour) continue;
            const depth = card.zone_of_influence_depth_inches;
            const zone = geometry.measure.zoneOfInfluence(&view.map, edge, depth);
            if (holds(zone.box.min, zone.box.max, circle)) break;
        } else return false;
    }
    return true;
}

fn holds(min: geometry.Point, max: geometry.Point, circle: geometry.Circle) bool {
    const centre = circle.centre;
    const radius = circle.radius;
    return centre.x - radius >= min.x and centre.x + radius <= max.x and
        centre.y - radius >= min.y and centre.y + radius <= max.y;
}

/// R-096. FAQ: Flying and BURROWED Units claim too.
fn claimable(reader: *const Reader, claim: missions.Claim) bool {
    const view = reader.view;
    if (view.round < claim_round_min) return false;
    const unit = view.findUnit(claim.unit).?;
    if (!unit.onBattlefield() or unit.carrying_marker != null) return false;
    const marker = view.markers[claim.marker];
    if (!marker.on_battlefield or marker.controller != unit.owner) return false;
    if (missions.affinity(claim.marker) == view.players[unit.owner].colour) return false;
    const board = reader.loadBoard();
    if (outmassed(reader, board, unit)) return false;
    return missions.nearMarker(board, unit.id, marker.position);
}

/// Engaged with enemies of a greater combined Current Supply.
fn outmassed(reader: *const Reader, board: *const geometry.Board, unit: *const Unit) bool {
    var engaged_supply: u32 = 0;
    for (reader.view.units) |other| {
        if (other.owner == unit.owner) continue;
        if (!geometry.engagement.unitsEngaged(board, unit.id, other.id)) continue;
        engaged_supply += reader.currentSupply(other.id);
    }
    return engaged_supply > reader.currentSupply(unit.id);
}

/// R-097.
fn dropOutmassed(exec: *Exec) Exec.Error!void {
    // Events replace the slice, so this one stays as it was while it is walked.
    for (exec.view().units) |unit| {
        if (unit.carrying_marker == null or !unit.onBattlefield()) continue;
        const reader = exec.reader();
        if (!outmassed(&reader, reader.loadBoard(), &unit)) continue;
        try drop(exec, unit.id, unit.models[0].position);
    }
}

/// The Unit, if it carries a Marker, puts it down at `at` (R-095). To be called when a Unit's
/// Current Supply is reduced, when it is set down (PLACE, at a token), returned to Reserves or
/// Destroyed. `apply` also does it for a Unit returned to Reserves, if no caller did.
pub fn drop(exec: *Exec, unit: ids.UnitId, at: geometry.Point) Exec.Error!void {
    const index = exec.view().findUnit(unit).?.carrying_marker orelse return;
    assert(index < exec.view().markers.len);
    var marker = exec.view().markers[index];
    marker.on_battlefield = true;
    marker.position = at;
    try exec.emit(.{ .marker_changed = .{ .marker = index, .value = marker } });
    try exec.emit(.{ .marker_carried = .{ .unit = unit, .marker = null } });
}
