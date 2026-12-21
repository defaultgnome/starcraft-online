//! The Ranged Attack Action, one Batch per command (rules 8.7.3). The Unit Turn stays
//! `in_action` between Batches.

const abilities = @import("../abilities.zig");
const data = @import("data");
const ids = @import("../ids.zig");
const first_weapon = @import("../attack/first_weapon.zig");
const grants = @import("../attack/targeting_grants.zig");
const intercept = @import("../attack/intercept.zig");
const activation = @import("../flow/activation.zig");
const notify = @import("../abilities/notify.zig");
const reactions = @import("../reactions.zig");
const stack = @import("../decision_stack.zig");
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

pub fn batch(
    exec: *Exec,
    attack: Command.Attack,
) Exec.Error!?Rejection {
    const reader = exec.reader();
    const result = try targeting.aimUsing(&reader, attack);
    const aim = switch (result) {
        .refused => |why| return why,
        .aimed => |aim| aim,
    };
    const carried = reader.loadout(attack.unit);
    const slot = &carried.weapons[attack.weapon];
    if (targeting.isFlamer(slot)) return .template_not_supported;
    const weapon = slot.weapon.id;
    var spec = specOf(attack, weapon, aim);
    if (targeting.isBlast(slot)) {
        const wanted = attack.target_model;
        const slid = attack.template_at;
        spec = switch (try targeting.blastSpec(&reader, spec, aim, wanted, slid, true)) {
            .refused => |why| return why,
            .spec => |blast| blast,
        };
    }
    if (attack.flamers.len > 0) {
        if (targeting.isBlast(slot)) return .target_illegal;
        spec = switch (try flamed(&reader, attack, aim, spec)) {
            .refused => |why| return why,
            .spec => |flaming| flaming,
        };
    }
    const spent = try first_weapon.of(&reader, attack.unit, slot, &.{attack.target});
    spec.keywords = spent.kept.keywords;
    spec.changes = spent.kept.changes;
    spec.effects_before = reader.unit(attack.unit).effects;
    try exec.emit(.{ .attack_declared = .{
        .unit = attack.unit,
        .weapon = attack.weapon,
        .target = attack.target,
        .spotter = attack.spotter,
    } });
    try stack.wait(exec, .{ .ranged_attack = .{ .unit = attack.unit } });
    try sequence.start(exec, spec);
    try spent.apply(exec);
    // R-129.
    if (aim.granted_by) |ability| {
        if (try grants.use(exec, ability, attack, weapon)) |why| return why;
    }
    if (!try sequence.isInstant(&reader, spec)) {
        var declared: Trigger.Attack = .{
            .unit = attack.unit,
            .weapon = weapon,
            .target = attack.target,
        };
        declared.target = try intercept.declared(exec, declared);
        declared.redirectable = try intercept.redirectable(exec, declared.target);
        // Passives that answer the declaration (Point Defense Laser), before the Reactions.
        try notify.notify(exec, .{ .attack_declared = declared });
        try reactions.offer(exec, .{ .attack_declared = declared });
    }
    try offerSpillover(exec, spec);
    return null;
}

fn flamed(
    reader: *const Reader,
    attack: Command.Attack,
    aim: targeting.Aim,
    spec: sequence.AttackSpec,
) Exec.Error!targeting.BlastSpec {
    const wanted = attack.target_model;
    const far = aim.long_range_models;
    const rule = aim.casualtyRule();
    const acting = aim.acting_models;
    return targeting.flamerSpec(reader, spec, attack.flamers, wanted, far, acting, rule, true);
}

/// R-135: `attack_declared` for each Unit under a Blast Template besides the target, in pool
/// order, INSTANT judged against each.
fn offerSpillover(exec: *Exec, spec: sequence.AttackSpec) Exec.Error!void {
    const reader = exec.reader();
    var against = spec;
    for (spec.pools_for) |pool| {
        against.target = pool.target;
        if (try sequence.isInstant(&reader, against)) continue;
        try reactions.offer(exec, .{ .attack_declared = .{
            .unit = spec.attacker.?,
            .weapon = spec.weapon.?,
            .target = pool.target,
        } });
    }
}

/// The Batch as the attack sequence takes it.
pub fn specOf(
    attack: Command.Attack,
    weapon: data.WeaponId,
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
    // Something else may have ended the Activation, or the attack came from no Activation
    // (Overwatch).
    if (top != .unit_turn or top.unit_turn.unit != resolution.unit) return;
    if (try hasTarget(exec, resolution.unit)) return;
    try activation.finishAction(exec);
}

fn hasTarget(exec: *Exec, id: ids.UnitId) Exec.Error!bool {
    if (!exec.view().findUnit(id).?.onBattlefield()) return false;
    const reader = exec.reader();
    const count = reader.loadout(id).count;
    for (0..count) |weapon| {
        const found = try targeting.validTargets(&reader, id, @intCast(weapon));
        if (found.len > 0) return true;
    }
    return false;
}
