//! The Draft of Colour, Mission and Deployment before Round 1 (rules 9.2).
//! Not written yet: nothing is drafted and every pick is refused.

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

/// `step` sends it the Colour, Draft control and First Player Marker Choices.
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
