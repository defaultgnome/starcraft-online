//! Effects ending. A `status_grant` Effect takes its Status with it unless another grant on the
//! Unit still holds it; `until_action` Effects end when their Unit next declares an action
//! (R-100).

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const ids = @import("../ids.zig");
const statuses = @import("../statuses.zig");
const Effect = @import("../effect.zig").Effect;
const Exec = @import("../exec.zig").Exec;
const StatusKind = @import("../effect.zig").StatusKind;
const effects_per_unit_max = @import("../effect.zig").effects_per_unit_max;

/// Removes the Unit's Effect of `source`, if it has one.
pub fn removeEffect(exec: *Exec, unit: ids.UnitId, source: data.AbilityId) Exec.Error!void {
    const removed = find(exec, unit, source) orelse return;
    try exec.emit(.{ .effect_removed = .{ .unit = unit, .source = source } });
    const status = switch (removed.kind) {
        .status_grant => |kind| kind,
        else => return,
    };
    if (granted(exec, unit, status)) return;
    try statuses.remove(exec, unit, status);
}

/// R-100: the Unit is declaring an action.
pub fn endUntilAction(exec: *Exec, unit: ids.UnitId) Exec.Error!void {
    try endWhere(exec, unit, .until_action);
}

/// Which Effects that end with the Activation: Status grants may open a `hidden_lost` window,
/// so they end once the next turn is up, the rest before the Activation Marker.
pub const ActivationPart = enum { plain, grants };

/// The Effects of `part` that end with the Activation, on any Unit.
pub fn endActivation(exec: *Exec, part: ActivationPart) Exec.Error!void {
    // Events replace the slices, so these stay as they were while they are walked.
    for (exec.view().units) |unit| {
        for (unit.effects) |held| {
            if (held.expires != .end_of_activation) continue;
            const grant = held.kind == .status_grant;
            if (grant != (part == .grants)) continue;
            try removeEffect(exec, unit.id, held.source);
        }
    }
}

/// The Status grants a cleanup is about to drop: cleanup drops Effects without events, so these
/// end first, taking their Statuses. `kept` are the expiries the cleanup keeps.
pub fn endGrants(exec: *Exec, kept: []const Effect.Expiry) Exec.Error!void {
    for (exec.view().units) |unit| {
        for (unit.effects) |held| {
            if (held.kind != .status_grant) continue;
            if (std.mem.findScalar(Effect.Expiry, kept, held.expires) != null) continue;
            try removeEffect(exec, unit.id, held.source);
        }
    }
}

fn endWhere(exec: *Exec, unit: ids.UnitId, expiry: Effect.Expiry) Exec.Error!void {
    const effects = exec.view().findUnit(unit).?.effects;
    assert(effects.len <= effects_per_unit_max);
    for (effects) |held| {
        if (held.expires != expiry) continue;
        try removeEffect(exec, unit, held.source);
    }
}

fn find(exec: *const Exec, unit: ids.UnitId, source: data.AbilityId) ?Effect {
    for (exec.view().findUnit(unit).?.effects) |held| {
        if (held.source == source) return held;
    }
    return null;
}

/// Whether an Effect still on the Unit grants `status`.
fn granted(exec: *const Exec, unit: ids.UnitId, status: StatusKind) bool {
    for (exec.view().findUnit(unit).?.effects) |held| {
        switch (held.kind) {
            .status_grant => |kind| if (kind == status) return true,
            else => {},
        }
    }
    return false;
}
