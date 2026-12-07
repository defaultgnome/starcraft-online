//! "The first weapon used gains" (R-099): what a Batch spends as it is declared.

const std = @import("std");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const loadout = @import("../rules/loadout.zig");
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;

pub const Spent = struct {
    attacker: ids.UnitId,
    /// What the attack keeps once the sources are spent.
    keywords: []const effect.WeaponKeyword,
    spends: []const Entry,

    const Entry = struct {
        spend: characteristics.Spend,
        target: ids.UnitId,
    };

    /// Read `keywords` first: this takes the grants from the Unit.
    pub fn apply(spent: Spent, exec: *Exec) Exec.Error!void {
        for (spent.spends) |entry| {
            const source = entry.spend.source;
            const lasts = entry.spend.lasts orelse {
                try exec.emit(.{ .effect_removed = .{ .unit = spent.attacker, .source = source } });
                continue;
            };
            try exec.emit(.{ .effect_added = .{ .unit = spent.attacker, .effect = .{
                .source = source,
                .kind = .{ .ability_defined = .{ entry.target, 0 } },
                .expires = lasts,
            } } });
        }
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
    var spends: std.ArrayList(Spent.Entry) = .empty;
    for (targets) |target| {
        const stats = try characteristics.weaponWith(lookup, reader, attacker, slot, target);
        try keywords.appendSlice(reader.arena, stats.once_keywords);
        next: for (stats.spends) |spend| {
            for (spends.items) |held| {
                if (held.spend.source == spend.source) continue :next;
            }
            try spends.append(reader.arena, .{ .spend = spend, .target = target });
        }
    }
    return .{ .attacker = attacker, .keywords = keywords.items, .spends = spends.items };
}
