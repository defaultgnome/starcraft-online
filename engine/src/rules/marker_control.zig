//! Who controls a Mission Marker (rules 8.9.1): pure rules on a Reader.

const std = @import("std");
const assert = std.debug.assert;
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const scene = @import("../query/scene.zig");
const supply = @import("supply.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Unit = @import("../unit.zig").Unit;

/// Rules 8.9.1: a Unit contests from this close to a Marker, in 1/100 inch.
pub const contest_distance_hundredths = 300;

/// A Mission Marker's controller and the Supply each player contests it with.
pub const Control = struct {
    controller: ?ids.PlayerId,
    supply: [ids.player_count]u16,
};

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

/// R-069: one Model meets every condition.
pub fn contestsMarker(
    reader: *const Reader,
    board: *const geometry.Board,
    unit: *const Unit,
    position: geometry.Point,
) bool {
    if (!unit.onBattlefield() or !unit.in_coherency or unit.statuses.burrowed) return false;
    if (scene.isFlying(reader.profile(unit.id))) return false;
    // D15: a Structure never Controls or Contests a Marker, and a Decoy never does.
    if (reader.isStructure(unit.id) or reader.printsAbility(unit.id, .decoy)) return false;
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
