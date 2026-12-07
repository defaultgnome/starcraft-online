//! The Draft of Colour, Mission and Deployment before Round 1 (rules 9.2).

const ids = @import("../ids.zig");
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;
const Setup = @import("../setup.zig").Setup;

pub const DraftResolution = struct {};

pub fn start(exec: *Exec, cards: Setup.CardChoice) Exec.Error!void {
    _ = exec;
    _ = cards;
}

pub fn handlePick(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    _ = option;
    return .not_implemented;
}

/// Colour, who controls the Draft, and who takes the First Player Marker.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    _ = option;
    return .not_implemented;
}

pub fn @"resume"(exec: *Exec, resolution: *DraftResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}
