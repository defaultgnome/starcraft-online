//! Using an Active Ability: its limits and cost, then its own check and resolution.

const ids = @import("../ids.zig");
const ctx = @import("ctx.zig");
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

pub fn handleUse(exec: *Exec, used: Command.UseAbility) Exec.Error!?Rejection {
    _ = exec;
    _ = used;
    return .not_implemented;
}

/// A Choice an ability asked for.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    _ = option;
    return .not_implemented;
}

pub fn @"resume"(exec: *Exec, resolution: *ctx.AbilityResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}
