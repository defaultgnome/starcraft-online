//! "The first weapon used gains" (R-099): what a Batch spends as it is declared.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const loadout = @import("../rules/loadout.zig");
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;

pub const Spent = struct {
    attacker: ids.UnitId,
    /// What the attack keeps once the sources are spent.
    kept: characteristics.Kept,
    spends: []const Entry,

    const Entry = struct {
        spend: characteristics.Spend,
        target: ids.UnitId,
    };

    /// Read `kept` first: this takes the grants from the Unit.
    pub fn apply(spent: Spent, exec: *Exec) Exec.Error!void {
        for (spent.spends) |entry| {
            const source = entry.spend.source;
            const lasts = entry.spend.lasts orelse {
                try exec.emit(.{ .effect_removed = .{ .unit = spent.attacker, .source = source } });
                continue;
            };
            var record: effect.Effect = .{
                .source = source,
                .kind = .{ .ability_defined = .{ entry.target, 0 } },
                .expires = lasts,
            };
            // The attacker may itself carry this ability's Effect from another Unit (both sides'
            // Mark for Death). That one stays, and notes the Phase it was spent in.
            if (madeByAnother(exec, spent.attacker, source)) |held| {
                const phase = @as(u32, @backingInt(exec.view().phase)) + 1;
                record = held;
                record.kind = .{ .ability_defined = .{ entry.target, phase } };
            }
            const added: Event.EffectAdded = .{ .unit = spent.attacker, .effect = record };
            try exec.emit(.{ .effect_added = added });
        }
    }

    fn madeByAnother(exec: *Exec, id: ids.UnitId, source: data.AbilityId) ?effect.Effect {
        for (exec.view().findUnit(id).?.effects) |held| {
            if (held.source == source and held.from_unit != null) return held;
        }
        return null;
    }
};

/// What a Batch of `slot` against `targets` spends; taken before the Batch is declared.
pub fn of(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    attacker: ids.UnitId,
    slot: *const loadout.WeaponSlot,
    targets: []const ids.UnitId,
) Exec.Error!Spent {
    var keywords: std.ArrayList(effect.WeaponKeyword) = .empty;
    var changes: std.ArrayList(characteristics.OnceChange) = .empty;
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
    const kept: characteristics.Kept = .{ .keywords = keywords.items, .changes = changes.items };
    return .{ .attacker = attacker, .kept = kept, .spends = spends.items };
}
