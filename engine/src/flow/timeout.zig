//! What the pending Decision resolves to by default (R-062, R-065): the `timeout` command. The
//! room never sends it, since a clock that runs out is a loss (ADR-0013).

const std = @import("std");
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const stepping = @import("../step.zig");
const activation = @import("activation.zig");
const activation_order = @import("activation_order.zig");
const eligibility = @import("../query/eligibility.zig");
const draft = @import("draft.zig");
const movement = @import("../actions/movement.zig");
const charge = @import("../actions/charge.zig");
const displacement = @import("../actions/displacement.zig");
const close_combat = @import("../actions/close_combat.zig");
const casualties = @import("../attack/casualties.zig");
const reactions = @import("../reactions.zig");
const input = @import("../abilities/input.zig");
const ActivationCommand = @import("activation_command.zig").ActivationCommand;
const Decision = @import("../decision.zig").Decision;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;

pub fn handleTimeout(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    return switch (exec.view().decisionTop().?) {
        .activation => onActivation(exec, player),
        .unit_turn => |turn| onUnitTurn(exec, turn),
        .reaction_window => reactions.handleDecline(exec, player),
        .choice => |choice| stepping.choose(exec, choice, choice.option_default),
        .draft_pick => draft.handlePick(exec, player, 0),
        .charge_move => charge.moveDefault(exec, player),
        .casualties => |asked| casualties.handleRemove(exec, player, asked.default),
        .ability_input => input.handleTimeout(exec),
        .displacement => displacement.handleTimeout(exec),
    };
}

/// R-062: Pass, or in the Combat Phase the eligible Unit with the lowest id attacks.
fn onActivation(exec: *Exec, player: ids.PlayerId) Exec.Error!?Rejection {
    const reader = exec.reader();
    if (eligibility.forcedNext(&reader)) |unit| return onForced(exec, player, unit);
    if (exec.view().phase == .combat) {
        if (eligibility.eligibleUnit(&reader, player)) |unit| {
            const attack = defaultAttack(exec, unit);
            const refused = try activation.handleActivationCommand(exec, player, attack);
            // The clock never sticks: an attack that cannot be made is forfeited.
            if (refused != null) try giveUp(exec, player, unit);
            return null;
        }
    }
    return activation_order.handlePass(exec, player);
}

/// The Unit forced to come next (R-114, R-115) is Activated and Holds, or in the Combat Phase
/// attacks. One in Reserves, which cannot Hold, is let go, and the player Passes.
fn onForced(exec: *Exec, player: ids.PlayerId, unit: ids.UnitId) Exec.Error!?Rejection {
    const view = exec.view();
    if (!view.findUnit(unit).?.onBattlefield()) {
        try activation_order.clearForced(exec);
        return activation_order.handlePass(exec, player);
    }
    const held: ActivationCommand = .{ .hold = .{ .unit = unit } };
    const command = if (view.phase == .combat) defaultAttack(exec, unit) else held;
    const refused = try activation.handleActivationCommand(exec, player, command);
    // The clock never sticks: an attack that cannot be made is forfeited.
    if (refused != null) try giveUp(exec, player, unit);
    return null;
}

/// The clock's own command for `unit` was refused. With a Unit Turn open (or an Activation
/// pending) the Activation is forfeited. Refused before any turn opened, nothing changed, so
/// the player Passes: the clock must always make progress.
fn giveUp(exec: *Exec, player: ids.PlayerId, unit: ids.UnitId) Exec.Error!void {
    if (exec.view().decisionTop().? != .activation) return activation.forfeit(exec, unit);
    try activation_order.clearForced(exec);
    try activation_order.pass(exec, player);
}

/// Before the Action: Hold, or in the Combat Phase the attack. Otherwise the turn just ends.
fn onUnitTurn(exec: *Exec, turn: Decision.UnitTurn) Exec.Error!?Rejection {
    const unit = exec.view().findUnit(turn.unit).?;
    if (turn.stage == .before_action and unit.onBattlefield()) {
        if (exec.view().phase == .combat) {
            const attack = defaultAttack(exec, turn.unit);
            const refused = try activation.handleActivationCommand(exec, turn.player, attack);
            if (refused != null) try activation.forfeit(exec, turn.unit);
            return null;
        } else {
            // As a command would, so that the Hold is an Action Triggers hear of (FAQ).
            const hold: ActivationCommand = .{ .hold = .{ .unit = turn.unit } };
            return activation.handleActivationCommand(exec, turn.player, hold);
        }
    }
    try activation.endActivation(exec, turn.unit);
    return null;
}

/// The first weapon the rules accept, at the Engaged enemy with the lowest id.
fn defaultAttack(exec: *Exec, id: ids.UnitId) ActivationCommand {
    return .{ .close_combat_attack = .{
        .unit = id,
        .target = engagedEnemy(exec, id),
        .weapon = close_combat.firstUsableWeapon(exec, id),
    } };
}

fn engagedEnemy(exec: *Exec, id: ids.UnitId) ids.UnitId {
    const reader = exec.reader();
    const board = reader.loadBoard();
    var found: [geometry.limits.unit_count_max]ids.UnitId = undefined;
    const enemies = geometry.engagement.engagedEnemyUnits(board, id, &found);
    // No enemy left to engage: the attack refuses itself, and the turn ends.
    if (enemies.len > 0) return std.mem.min(ids.UnitId, enemies);
    return id;
}
