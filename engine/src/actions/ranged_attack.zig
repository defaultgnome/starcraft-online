//! The Ranged Attack Action, one Batch per command (rules 8.7.3). The Unit Turn stays
//! `in_action` between Batches.

const abilities = @import("../abilities.zig");
const ids = @import("../ids.zig");
const first_weapon = @import("../attack/first_weapon.zig");
const grants = @import("../attack/targeting_grants.zig");
const intercept = @import("../attack/intercept.zig");
const activation = @import("../flow/activation.zig");
const reactions = @import("../reactions.zig");
const sequence = @import("../attack/sequence.zig");
const targeting = @import("../attack/targeting.zig");
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Trigger = @import("../trigger.zig").Trigger;

/// Waits for a Batch to resolve.
pub const RangedAttackResolution = struct {
    unit: ids.UnitId,
};

pub fn batch(exec: *Exec, attack: Command.Attack) Exec.Error!?Rejection {
    return batchWith(abilities.ability, exec, attack);
}

/// `batch` with the abilities' code from `lookup`, so tests can supply their own.
pub fn batchWith(
    comptime lookup: abilities.Lookup,
    exec: *Exec,
    attack: Command.Attack,
) Exec.Error!?Rejection {
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    const result = try targeting.aimUsing(lookup, &reader, attack);
    const aim = switch (result) {
        .refused => |why| return why,
        .aimed => |aim| aim,
    };
    const carried = targeting.loadoutOf(&reader, attack.unit);
    if (targeting.isTemplate(&carried.weapons[attack.weapon])) return .template_not_supported;
    const weapon = carried.weapons[attack.weapon].weapon.name;
    var spec = specOf(attack, weapon, aim);
    const slot = &carried.weapons[attack.weapon];
    const spent = try first_weapon.of(lookup, &reader, attack.unit, slot, &.{attack.target});
    spec.keywords = spent.kept.keywords;
    spec.changes = spent.kept.changes;
    spec.effects_before = reader.unit(attack.unit).effects;
    try exec.emit(.{ .attack_declared = .{
        .unit = attack.unit,
        .weapon = attack.weapon,
        .target = attack.target,
        .spotter = attack.spotter,
    } });
    try exec.pushResolution(.{ .ranged_attack = .{ .unit = attack.unit } });
    try sequence.start(exec, spec);
    try spent.apply(exec);
    // R-129.
    if (aim.granted_by) |ability| {
        if (try grants.use(lookup, exec, ability, attack, weapon)) |why| return why;
    }
    if (!try sequence.isInstant(&reader, spec)) {
        var declared: Trigger.Attack = .{
            .unit = attack.unit,
            .weapon = weapon,
            .target = attack.target,
        };
        declared.target = try intercept.declared(lookup, exec, declared);
        // The new target may be one the weapon is INSTANT against.
        if (try sequence.waitingIsInstant(exec)) return null;
        declared.redirectable = try intercept.redirectable(lookup, exec, declared.target);
        try reactions.offer(exec, .{ .attack_declared = declared });
    }
    return null;
}

/// The Batch as the attack sequence takes it.
pub fn specOf(
    attack: Command.Attack,
    weapon: []const u8,
    aim: targeting.Aim,
) sequence.AttackSpec {
    return .{
        .attacker = attack.unit,
        .weapon = weapon,
        .target = attack.target,
        .phase = .assault,
        .acting_models = aim.acting_models,
        .long_range_models = aim.long_range_models,
        .casualty_rule = aim.casualtyRule(),
    };
}

/// R-060: with nothing left to fire at, the Action is over.
pub fn @"resume"(exec: *Exec, resolution: *RangedAttackResolution) Exec.Error!void {
    const top = exec.view().decisionTop() orelse return;
    // Something else may have ended the Activation.
    if (top != .unit_turn or top.unit_turn.unit != resolution.unit) return;
    if (try hasTarget(exec, resolution.unit)) return;
    try activation.finishAction(exec);
}

fn hasTarget(exec: *Exec, id: ids.UnitId) Exec.Error!bool {
    if (!exec.view().findUnit(id).?.onBattlefield()) return false;
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    const count = targeting.loadoutOf(&reader, id).count;
    for (0..count) |weapon| {
        const found = try targeting.validTargets(exec.arena, exec.view(), id, @intCast(weapon));
        if (found.len > 0) return true;
    }
    return false;
}
