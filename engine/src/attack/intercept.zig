//! Taking over a declared Ranged Attack (Hierarch's Stand): the Effects that do so without a new
//! Reaction, and the Units a Reaction could move it to.

const std = @import("std");
const abilities = @import("../abilities.zig");
const content = @import("../content.zig");
const ids = @import("../ids.zig");
const sequence = @import("sequence.zig");
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Trigger = @import("../trigger.zig").Trigger;
const Unit = @import("../unit.zig").Unit;

/// For the attack just put on the Resolution stack, before its `attack_declared` Reactions:
/// the first Unit whose Effect takes it, and could have been targeted, becomes its target.
/// Returns the target the attack now has.
pub fn declared(
    comptime lookup: abilities.Lookup,
    exec: *Exec,
    attack: Trigger.Attack,
) Exec.Error!ids.UnitId {
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    for (exec.view().units) |unit| {
        if (!unit.onBattlefield()) continue;
        for (unit.effects) |held| {
            const intercepts = lookup(held.source).intercept orelse continue;
            const modifiers = intercepts(&reader, unit.id, attack) orelse continue;
            if (try sequence.redirect(exec, unit.id) != null) continue;
            try sequence.addModifiers(exec, modifiers, unit.id);
            return unit.id;
        }
    }
    return attack.target;
}

/// The friends of `target` with an ability that redirects and that the waiting attack could be
/// aimed at: its Reaction is offered to these alone.
pub fn redirectable(
    comptime lookup: abilities.Lookup,
    exec: *Exec,
    target: ids.UnitId,
) Exec.Error![]const ids.UnitId {
    var found: std.ArrayList(ids.UnitId) = .empty;
    const owner = exec.view().findUnit(target).?.owner;
    for (exec.view().units) |*unit| {
        if (unit.owner != owner or unit.id == target or !unit.onBattlefield()) continue;
        if (!redirects(lookup, exec, unit)) continue;
        if (try sequence.redirectAim(lookup, exec, unit.id) != .aimed) continue;
        try found.append(exec.arena, unit.id);
    }
    return found.items;
}

fn redirects(comptime lookup: abilities.Lookup, exec: *const Exec, unit: *const Unit) bool {
    const profile = content.unitProfile(exec.view().rules_version, unit.profile);
    for (profile.abilities) |text| {
        if (lookup(text.id).redirects) return true;
    }
    return false;
}
