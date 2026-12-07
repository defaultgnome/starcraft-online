//! Effects that take over a declared Ranged Attack without a new Reaction (Hierarch's Stand).

const abilities = @import("../abilities.zig");
const ids = @import("../ids.zig");
const sequence = @import("sequence.zig");
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Trigger = @import("../trigger.zig").Trigger;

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
            try sequence.addModifiers(exec, modifiers);
            return unit.id;
        }
    }
    return attack.target;
}
