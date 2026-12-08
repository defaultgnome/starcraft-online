//! Totals over a whole view: marker control, Supply and the State hash.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const scoring = @import("../flow/scoring.zig");
const supply = @import("../rules/supply.zig");
const view_hash = @import("../view_hash.zig");
const GameView = @import("../game_view.zig").GameView;
const scene = @import("scene.zig");

pub const Control = scoring.Control;

pub const Error = scene.Error || error{ MarkerOutOfRange, PlayerOutOfRange };

/// `marker` is an index into the view's markers: 0 is Mission Marker 1.
/// The controller is the one if the Scoring Phase ended now.
pub fn markerControl(arena: Allocator, view: *const GameView, marker: u8) Error!Control {
    _ = try scene.load(arena, view);
    if (marker >= view.markers.len) return error.MarkerOutOfRange;
    if (!scene.onBattlefield(&view.map, view.markers[marker].position)) {
        return error.OutsideBattlefield;
    }
    return scoring.markerControl(&.{ .view = view, .arena = arena }, marker);
}

/// Null is unlimited: the final Round, or a view with no Mission.
pub fn availableSupply(arena: Allocator, view: *const GameView, player: ids.PlayerId) Error!?i32 {
    _ = try scene.load(arena, view);
    if (player >= ids.player_count) return error.PlayerOutOfRange;
    return supply.availableSupply(&.{ .view = view, .arena = arena }, player);
}

/// The State hash as 16 hex digits: a JavaScript number cannot hold it.
pub fn hashView(arena: Allocator, view: *const GameView) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{x:0>16}", .{view_hash.hashView(view.*)});
}
