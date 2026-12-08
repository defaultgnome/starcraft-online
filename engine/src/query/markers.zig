//! Who controls a Mission Marker in a view.

const std = @import("std");
const Allocator = std.mem.Allocator;
const marker_control = @import("../rules/marker_control.zig");
const GameView = @import("../game_view.zig").GameView;
const scene = @import("scene.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");

pub const Control = marker_control.Control;

pub const Error = scene.Error || error{MarkerOutOfRange};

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
    const control = marker_control.markerControl(&reader, marker);
    try scratch.check();
    return control;
}
