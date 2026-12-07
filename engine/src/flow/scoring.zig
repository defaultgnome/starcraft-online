//! The Scoring & Cleanup Phase (rules 8.9).

const ids = @import("../ids.zig");
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Rejection = @import("../rejection.zig").Rejection;

pub const ScoringResolution = struct {};

/// Who would control a Mission Marker now, and the Supply each player contests it with.
pub const Control = struct {
    controller: ?ids.PlayerId,
    supply: [ids.player_count]u16,
};

pub fn run(exec: *Exec) Exec.Error!void {
    _ = exec;
}

pub fn @"resume"(exec: *Exec, resolution: *ScoringResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}

/// Claiming a Mission Marker, and the order of End of Round effects.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    _ = option;
    return .not_implemented;
}

pub fn markerControl(view: *const GameView, marker: u8) Control {
    return .{ .controller = view.markers[marker].controller, .supply = @splat(0) };
}
