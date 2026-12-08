//! Totals over a whole view: marker control, Supply and the State hash.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const scoring = @import("../flow/scoring.zig");
const supply = @import("../rules/supply.zig");
const view_hash = @import("../view_hash.zig");
const GameView = @import("../game_view.zig").GameView;
const scene = @import("scene.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");

pub const Control = scoring.Control;

pub const Error = scene.Error || error{ MarkerOutOfRange, PlayerOutOfRange };

/// `marker` is an index into the view's markers: 0 is Mission Marker 1.
/// The controller is the one if the Scoring Phase ended now.
pub fn markerControl(arena: Allocator, view: *const GameView, marker: u8) Error!Control {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    if (marker >= view.markers.len) return error.MarkerOutOfRange;
    if (!scene.onBattlefield(&view.map, view.markers[marker].position)) {
        return error.OutsideBattlefield;
    }
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const control = scoring.markerControl(&reader, marker);
    try scratch.check();
    return control;
}

/// Null is unlimited: the final Round, or a view with no Mission.
pub fn availableSupply(arena: Allocator, view: *const GameView, player: ids.PlayerId) Error!?i32 {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    if (player >= ids.player_count) return error.PlayerOutOfRange;
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const available = supply.availableSupply(&reader, player);
    try scratch.check();
    return available;
}

/// The State hash as 16 hex digits: a JavaScript number cannot hold it.
pub fn hashView(arena: Allocator, view: *const GameView) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{x:0>16}", .{view_hash.hashView(view.*)});
}
