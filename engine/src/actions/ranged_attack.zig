//! The Ranged Attack Action, one Batch per command (rules 8.7.3). The Unit Turn stays
//! `in_action` between Batches.

const ids = @import("../ids.zig");
const activation = @import("../flow/activation.zig");
const reactions = @import("../reactions.zig");
const sequence = @import("../attack/sequence.zig");
const targeting = @import("../attack/targeting.zig");
const Command = @import("../command.zig").Command;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;

/// Waits for a Batch to resolve.
pub const RangedAttackResolution = struct {
    unit: ids.UnitId,
};

pub fn batch(exec: *Exec, attack: Command.Attack) Exec.Error!?Rejection {
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    const result = try targeting.aim(
        &reader,
        attack.unit,
        attack.weapon,
        attack.target,
        attack.spotter,
    );
    const aim = switch (result) {
        .refused => |why| return why,
        .aimed => |aim| aim,
    };
    const carried = targeting.loadoutOf(&reader, attack.unit);
    if (targeting.isTemplate(&carried.weapons[attack.weapon])) return .template_not_supported;
    const weapon = carried.weapons[attack.weapon].weapon.name;
    const spec = specOf(attack, weapon, aim);
    try exec.emit(.{ .attack_declared = .{
        .unit = attack.unit,
        .weapon = attack.weapon,
        .target = attack.target,
        .spotter = attack.spotter,
    } });
    try exec.pushResolution(.{ .ranged_attack = .{ .unit = attack.unit } });
    try sequence.start(exec, spec);
    if (!try sequence.isInstant(&reader, spec)) {
        try reactions.offer(exec, .{ .attack_declared = .{
            .unit = attack.unit,
            .weapon = weapon,
            .target = attack.target,
        } });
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
        // The attack sequence widens this to every Model of the attacker (FAQ).
        .casualty_rule = .{ .visible_to = aim.acting_models },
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
