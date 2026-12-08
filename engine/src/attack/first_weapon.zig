//! "The first weapon used gains" (R-099): what a Batch spends as it is declared.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const questions = @import("../rules/question.zig");
const effect = @import("../effect.zig");
const expiry = @import("../abilities/expiry.zig");
const ids = @import("../ids.zig");
const loadout = @import("../rules/loadout.zig");
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;

/// The second number of a record sharing an Effect that another Unit made.
const shared_record = std.math.maxInt(u32);

pub const Spent = struct {
    attacker: ids.UnitId,
    /// What the attack keeps once the sources are spent.
    kept: questions.Kept,
    spends: []const Entry,

    const Entry = struct {
        spend: questions.Spend,
        target: ids.UnitId,
    };

    /// `apply`, leaving out the sources spent since the attacker had the Effects `before`.
    pub fn applyUnspent(
        spent: Spent,
        exec: *Exec,
        before: []const effect.Effect,
    ) Exec.Error!void {
        for (spent.spends, 0..) |entry, index| {
            const source = entry.spend.source;
            const held = exec.view().findUnit(spent.attacker).?.effects;
            if (countOf(held, source) != countOf(before, source)) continue;
            var one = spent;
            one.spends = spent.spends[index..][0..1];
            try one.apply(exec);
        }
    }

    fn countOf(effects: []const effect.Effect, source: data.AbilityId) usize {
        var count: usize = 0;
        for (effects) |held| count += @intFromBool(held.source == source);
        return count;
    }

    /// Read `kept` first: this takes the grants from the Unit.
    pub fn apply(spent: Spent, exec: *Exec) Exec.Error!void {
        for (spent.spends) |entry| {
            const source = entry.spend.source;
            // Through `expiry`, so that a Status the source granted never outlives it.
            const lasts = entry.spend.lasts orelse {
                try expiry.removeEffect(exec, spent.attacker, source);
                continue;
            };
            const record = recorded(effectOf(exec, spent.attacker, source), entry, lasts);
            try expiry.addEffect(exec, spent.attacker, record);
        }
    }

    fn effectOf(exec: *Exec, id: ids.UnitId, source: data.AbilityId) ?effect.Effect {
        for (exec.view().findUnit(id).?.effects) |held| {
            if (held.source == source) return held;
        }
        return null;
    }

    /// The attacker's Effect once `entry` is spent. The attacker may already carry that
    /// ability's Effect from another Unit (both sides' Mark for Death): that one stays and
    /// holds the record until the Activation ends.
    fn recorded(held: ?effect.Effect, entry: Entry, lasts: effect.Effect.Expiry) effect.Effect {
        if (held) |other| {
            if (other.from_unit != null) {
                assert(lasts == .end_of_activation);
                assert(other.kind == .ability_defined);
                var shared = other;
                shared.kind = .{ .ability_defined = .{ entry.target, shared_record } };
                return shared;
            }
        }
        return .{
            .source = entry.spend.source,
            .kind = .{ .ability_defined = .{ entry.target, 0 } },
            .expires = lasts,
        };
    }
};

/// Whether the attacker's own Effect of a source says its first weapon is spent.
pub fn isSpent(held: effect.Effect) bool {
    if (held.from_unit == null) return true;
    return held.kind == .ability_defined and held.kind.ability_defined[1] == shared_record;
}

/// A shared record as it was before it was spent; null where `held` holds none.
pub fn unspent(held: effect.Effect) ?effect.Effect {
    if (held.from_unit == null or !isSpent(held)) return null;
    var restored = held;
    restored.kind = .{ .ability_defined = .{ 0, 0 } };
    return restored;
}

/// What a Batch of `slot` against `targets` spends; taken before the Batch is declared.
pub fn of(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    targets: []const ids.UnitId,
) Exec.Error!Spent {
    var keywords: std.ArrayList(effect.WeaponKeyword) = .empty;
    var changes: std.ArrayList(questions.OnceChange) = .empty;
    var spends: std.ArrayList(Spent.Entry) = .empty;
    for (targets) |target| {
        const stats = try characteristics.weaponWith(lookup, reader, attacker, slot, target);
        try keywords.appendSlice(reader.arena, stats.once_keywords);
        try changes.appendSlice(reader.arena, stats.once_changes);
        next: for (stats.spends) |spend| {
            for (spends.items) |held| {
                if (held.spend.source == spend.source) continue :next;
            }
            try spends.append(reader.arena, .{ .spend = spend, .target = target });
        }
    }
    const kept: questions.Kept = .{ .keywords = keywords.items, .changes = changes.items };
    return .{ .attacker = attacker, .kept = kept, .spends = spends.items };
}
