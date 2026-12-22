//! HITS queued by abilities: one Resolution holds all that wait, and starts an attack for one
//! at a time, in the order they were queued.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const ids = @import("../ids.zig");
const lists = @import("../lists.zig");
const sequence = @import("../attack/sequence.zig");
const Exec = @import("../exec.zig").Exec;
const stack = @import("../decision_stack.zig");

const log = std.log.scoped(.abilities);

/// Soft limit: HITS waiting in one queue, which holds what one run of an ability queued. The most
/// a card gives is Corrosive Bile: one for each Unit for each token, and a Ravager Unit sets one
/// token for each of its two Models. So this is every Unit two lists can field, twice over.
/// Summoned Units come on top of the lists: with enough of them, the HITS past it are dropped and
/// reported once.
pub const hits_queued_max = 2 * ids.player_count * lists.list_units_max;

pub const Entry = struct {
    /// The Unit they come from; null when no Unit is behind them.
    source: ?ids.UnitId,
    /// The ability that queued them.
    ability: data.AbilityId,
    target: ids.UnitId,
    count: u8,
    damage: u8,
    /// `count` Damage outside an attack, with no Armour Roll (R-108).
    direct: bool = false,
    armour_debuff: u8 = 0,
    /// Lost by the target once the Damage has landed on it, if any did.
    strips: ?@import("../effect.zig").StatusKind = null,
};

pub const HitsResolution = struct {
    /// In the order they were queued; in the Exec's arena.
    entries: []const Entry,
    /// The limit is reported once for a queue.
    full_reported: bool = false,
};

/// Appends to the queue of the ability running, else starts one at `floor`: the Resolution
/// stack's length when the ability (or Reaction, or trigger) started running. What lies below
/// was there before it and resumes after its HITS; whatever it opened above `floor` (a Choice,
/// a Reaction Window) resumes before them.
pub fn queue(exec: *Exec, floor: usize, entry: Entry) Exec.Error!void {
    const held = exec.state.resolving;
    assert(floor <= held.len);
    if (floor < held.len and held[floor].kind == .hits) return append(exec, floor, entry);
    const entries = try exec.arena.dupe(Entry, &.{entry});
    try stack.waitAt(exec, floor, .{ .hits = .{ .entries = entries } });
}

/// Starts the first HITS whose target is still there; the rest wait beneath its attack.
pub fn @"resume"(exec: *Exec, resolution: *HitsResolution) Exec.Error!void {
    for (resolution.entries, 1..) |entry, taken| {
        if (!exec.view().findUnit(entry.target).?.onBattlefield()) continue;
        if (taken < resolution.entries.len) {
            var rest = resolution.*;
            rest.entries = resolution.entries[taken..];
            try stack.wait(exec, .{ .hits = rest });
        }
        return sequence.start(exec, .{
            .attacker = entry.source,
            .weapon = null,
            .target = entry.target,
            .phase = .assault,
            .acting_models = &.{},
            .long_range_models = 0,
            .hits = .{
                .count = entry.count,
                .damage = entry.damage,
                .ability = entry.ability,
                .saves = !entry.direct,
                .armour_debuff = entry.armour_debuff,
                .strips = entry.strips,
            },
            .casualty_rule = .any,
        });
    }
}

fn append(exec: *Exec, index: usize, entry: Entry) Exec.Error!void {
    const resolving = try stack.writable(exec);
    const waiting = &resolving[index].kind.hits;
    assert(waiting.entries.len <= hits_queued_max);
    if (waiting.entries.len < hits_queued_max) {
        waiting.entries = try std.mem.concat(exec.arena, Entry, &.{ waiting.entries, &.{entry} });
    } else if (!waiting.full_reported) {
        log.warn("{d} HITS already wait; any more are dropped", .{hits_queued_max});
        waiting.full_reported = true;
    }
}
