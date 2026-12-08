//! Taking a Status away from a Unit that stays in the game. The one way to do it, so that
//! Reactions always hear of HIDDEN being lost. A Destroyed Unit's Statuses just end
//! (`attack/casualties.zig`).

const abilities = @import("abilities.zig");
const characteristics = @import("rules/characteristics.zig");
const ids = @import("ids.zig");
const reactions = @import("reactions.zig");
const Exec = @import("exec.zig").Exec;
const Reader = @import("abilities/reader.zig").Reader;
const StatusKind = @import("effect.zig").StatusKind;

/// R-109: every HIDDEN Unit on the battlefield that a "while within" source reaches loses
/// HIDDEN. BURROWED stays.
pub fn revealDetected(lookup: *const abilities.Lookup, exec: *Exec) Exec.Error!void {
    // Events replace the slice, so this one stays as it was while it is walked.
    for (exec.view().units) |unit| {
        if (!unit.onBattlefield() or !unit.statuses.hidden) continue;
        const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
        var question: characteristics.Question = .{ .detection = .{ .unit = unit.id } };
        characteristics.askFrom(lookup, &reader, unit.id, &question);
        if (question.detection.detected) try remove(exec, unit.id, .hidden);
    }
}

/// Losing BURROWED also loses HIDDEN (Part 11).
pub fn remove(exec: *Exec, unit: ids.UnitId, status: StatusKind) Exec.Error!void {
    if (!try clear(exec, unit, status)) return;
    switch (status) {
        .burrowed => if (!try clear(exec, unit, .hidden)) return,
        .hidden => {},
        .siege_mode, .stationary, .shielded, .infestation => return,
    }
    try reactions.offer(exec, .{ .hidden_lost = .{ .unit = unit } });
}

/// Whether the Unit had it.
fn clear(exec: *Exec, unit: ids.UnitId, status: StatusKind) Exec.Error!bool {
    const held = exec.view().findUnit(unit).?.statuses;
    const on = switch (status) {
        inline else => |kind| @field(held, @tagName(kind)),
    };
    if (!on) return false;
    try exec.emit(.{ .status_changed = .{ .unit = unit, .status = status, .on = false } });
    return true;
}
