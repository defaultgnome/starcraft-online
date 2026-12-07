//! Removing Models for a Unit's Total Damage (rules 8.7.4 step 5 and 8.7.5).
//! Not written yet: no Model is removed.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Rejection = @import("../rejection.zig").Rejection;

/// Which Models may be removed.
pub const Rule = union(enum) {
    /// Unengaged target: only Models Visible to one of these.
    visible_to: []const Event.ModelRef,
    /// Engaged target: the priority order of rules 8.7.5.
    engaged,
    /// HITS from abilities that need no Line of Sight.
    any,
};

pub const CasualtySpec = struct {
    unit: ids.UnitId,
    total_damage: u16,
    rule: Rule,
    /// CONCENTRATED FIRE.
    removable_max: ?u8,
    attacker: ?ids.UnitId,
};

pub const CasualtyResolution = struct {
    spec: CasualtySpec,
};

pub fn start(exec: *Exec, spec: CasualtySpec) Exec.Error!void {
    _ = exec;
    _ = spec;
}

pub fn handleRemove(
    exec: *Exec,
    player: ids.PlayerId,
    models: []const ids.ModelIndex,
) Exec.Error!?Rejection {
    _ = exec;
    _ = player;
    _ = models;
    return .not_implemented;
}

pub fn defaultRemoval(
    arena: Allocator,
    view: *const GameView,
    spec: CasualtySpec,
) Allocator.Error![]const ids.ModelIndex {
    _ = arena;
    _ = view;
    _ = spec;
    return &.{};
}

pub fn @"resume"(exec: *Exec, resolution: *CasualtyResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
}
