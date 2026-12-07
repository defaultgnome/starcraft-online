//! HITS queued by abilities: one Resolution holds all that wait, and starts an attack for one
//! at a time, in the order they were queued.

const std = @import("std");
const assert = std.debug.assert;
const ids = @import("../ids.zig");
const lists = @import("../lists.zig");
const sequence = @import("../attack/sequence.zig");
const Exec = @import("../exec.zig").Exec;
const Resolution = @import("../resolution.zig").Resolution;

const log = std.log.scoped(.abilities);

/// Soft limit: HITS waiting in one queue. An ability hits a Unit once, and this is every Unit
/// two lists can field.
pub const hits_queued_max = ids.player_count * lists.list_units_max;

pub const Entry = struct {
    /// The Unit they come from; null when no Unit is behind them.
    source: ?ids.UnitId,
    target: ids.UnitId,
    count: u8,
    damage: u8,
};

pub const HitsResolution = struct {
    /// In the order they were queued; in the Exec's arena.
    entries: []const Entry,
    /// The limit is reported once for a queue.
    full_reported: bool = false,
};

/// Appends to the queue waiting here, else starts one. Whatever already waits on a Decision
/// (a Choice, a Reaction Window) was opened by the ability still running: the queue goes
/// beneath it.
pub fn queue(exec: *Exec, entry: Entry) Exec.Error!void {
    const held = exec.state.resolving;
    const depth = exec.view().decisions.len;
    var index = held.len;
    var waits_on_depth: u8 = @intCast(depth + 1);
    while (index > 0) : (index -= 1) {
        const below = held[index - 1];
        if (below.kind == .hits) return append(exec, index - 1, entry);
        if (below.waits_on_depth > depth) break;
        waits_on_depth = below.waits_on_depth;
    }
    const entries = try exec.arena.dupe(Entry, &.{entry});
    try exec.pushResolution(.{ .hits = .{ .entries = entries } });
    const grown = try exec.arena.dupe(Resolution, exec.state.resolving);
    grown[grown.len - 1].waits_on_depth = waits_on_depth;
    std.mem.rotate(Resolution, grown[index..], grown.len - 1 - index);
    exec.state.resolving = grown;
}

/// Starts the first HITS whose target is still there; the rest wait beneath its attack.
pub fn @"resume"(exec: *Exec, resolution: *HitsResolution) Exec.Error!void {
    for (resolution.entries, 1..) |entry, taken| {
        if (!exec.view().findUnit(entry.target).?.onBattlefield()) continue;
        if (taken < resolution.entries.len) {
            var rest = resolution.*;
            rest.entries = resolution.entries[taken..];
            try exec.pushResolution(.{ .hits = rest });
        }
        return sequence.start(exec, .{
            .attacker = entry.source,
            .weapon = 0,
            .target = entry.target,
            .phase = .assault,
            .acting_models = &.{},
            .long_range_models = 0,
            .hits = .{ .count = entry.count, .damage = entry.damage },
            .casualty_rule = .any,
        });
    }
}

fn append(exec: *Exec, index: usize, entry: Entry) Exec.Error!void {
    const resolving = try exec.arena.dupe(Resolution, exec.state.resolving);
    const waiting = &resolving[index].kind.hits;
    assert(waiting.entries.len <= hits_queued_max);
    if (waiting.entries.len < hits_queued_max) {
        waiting.entries = try std.mem.concat(exec.arena, Entry, &.{ waiting.entries, &.{entry} });
    } else if (!waiting.full_reported) {
        log.warn("{d} HITS already wait; any more are dropped", .{hits_queued_max});
        waiting.full_reported = true;
    }
    exec.state.resolving = resolving;
}
