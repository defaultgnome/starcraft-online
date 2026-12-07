//! Offering Reaction Windows and resolving the Reaction picked (rules 2.7.3).

const ids = @import("ids.zig");
const Command = @import("command.zig").Command;
const Exec = @import("exec.zig").Exec;
const Rejection = @import("rejection.zig").Rejection;
const Trigger = @import("trigger.zig").Trigger;

pub const OfferResolution = struct {
    trigger: Trigger,
};

/// Opens a Reaction Window for each player who has an eligible, affordable Reaction.
pub fn offer(exec: *Exec, trigger: Trigger) Exec.Error!void {
    _ = exec;
    _ = trigger;
}

pub fn handleReact(exec: *Exec, player: ids.PlayerId, react: Command.React) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    _ = react;
    return .not_implemented;
}

pub fn handleDecline(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    return .not_implemented;
}

pub fn @"resume"(exec: *Exec, resolution: *OfferResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}
