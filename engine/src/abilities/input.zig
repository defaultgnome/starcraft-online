//! The `ability_input` Decision: an ability waiting for targets or a position. The ability's
//! `resume_input` gets the answer; the clock declines.

const std = @import("std");
const assert = std.debug.assert;
const abilities = @import("../abilities.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const command = @import("../command.zig");
const ctx_file = @import("ctx.zig");
const use_file = @import("use.zig");
const Command = command.Command;
const Ctx = ctx_file.Ctx;
const Decision = @import("../decision.zig").Decision;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;

const Lookup = abilities.Lookup;

/// What an ability asks for.
pub const Input = struct {
    player: ids.PlayerId,
    kind: Decision.InputKind,
    /// Which of the ability's own steps the answer continues.
    stage: u8 = 0,
};

/// Only while an ability is being used, resumed or run by a trigger, as `Ctx.choose`.
pub fn ask(ctx: *Ctx, asked: Input) Exec.Error!void {
    assert(asked.player < ids.player_count);
    const use = ctx.use.?;
    try ctx.exec.pushResolution(.{ .ability = .{
        .player = use.player,
        .owner = use.owner,
        .ability = use.ability,
        .acting_unit = use.acting_unit,
        .targets = use.targets,
        .trigger = use.trigger,
        .option = use.option,
        .path = use.path,
        .paid = use.paid,
        .stage = asked.stage,
        .resolving_floor = @intCast(ctx.resolving_floor),
    } });
    try ctx.exec.pushDecision(.{ .ability_input = .{
        .player = asked.player,
        .owner = use.owner,
        .ability = use.ability,
        .kind = asked.kind,
    } });
}

pub fn handleInput(
    exec: *Exec,
    player: ids.PlayerId,
    answer: Command.AbilityInput,
) Exec.Error!?Rejection {
    return inputWith(abilities.ability, exec, player, answer);
}

/// `handleInput` with the abilities' code from `lookup`, so tests can supply their own. The
/// targets must name what there is; the ability's own code judges the rest.
pub fn inputWith(
    comptime lookup: Lookup,
    exec: *Exec,
    player: ids.PlayerId,
    answer: Command.AbilityInput,
) Exec.Error!?Rejection {
    const top = exec.view().decisionTop() orelse return .no_decision_pending;
    if (top != .ability_input or top.ability_input.player != player) return .wrong_decision;
    const resolving = exec.state.resolving;
    if (resolving.len == 0 or resolving[resolving.len - 1].kind != .ability) return .wrong_decision;
    if (!answer.decline) {
        if (use_file.targetsRefusal(exec.view(), player, answer.targets)) |why| return why;
        if (wanted(top.ability_input.kind, answer)) |why| return why;
    }
    return resumeWith(lookup, exec, try owned(exec, answer));
}

pub fn handleTimeout(exec: *Exec) Exec.Error!?Rejection {
    return timeoutWith(abilities.ability, exec);
}

/// The clock declines. A decline is never refused: the clock never sticks.
pub fn timeoutWith(comptime lookup: Lookup, exec: *Exec) Exec.Error!?Rejection {
    const refused = try resumeWith(lookup, exec, .{ .decline = true });
    assert(refused == null);
    return null;
}

/// Whether the answer has what the Decision asks for.
fn wanted(kind: Decision.InputKind, answer: Command.AbilityInput) ?Rejection {
    return switch (kind) {
        .generic => null,
        .targets => if (answer.targets.len == 0) .target_illegal else null,
        .path => if (answer.path == null) .end_illegal else null,
    };
}

fn resumeWith(
    comptime lookup: Lookup,
    exec: *Exec,
    answer: Command.AbilityInput,
) Exec.Error!?Rejection {
    try exec.popDecision();
    const waiting = exec.popResolution().kind.ability;
    var ctx: Ctx = .{
        .exec = exec,
        .reader = .{ .view = exec.view(), .arena = exec.arena },
        .player = waiting.player,
        .ability = waiting.ability,
        .use = .{
            .player = waiting.player,
            .owner = waiting.owner,
            .ability = waiting.ability,
            .acting_unit = waiting.acting_unit,
            .targets = waiting.targets,
            .trigger = waiting.trigger,
            .option = waiting.option,
            .path = waiting.path,
            .paid = waiting.paid,
        },
        .resolving_floor = waiting.resolving_floor,
    };
    try lookup(waiting.ability).resume_input.?(&ctx, waiting, answer);
    return ctx.rejected;
}

/// The command's slices live only for this step.
fn owned(exec: *Exec, answer: Command.AbilityInput) Exec.Error!Command.AbilityInput {
    var kept = answer;
    kept.targets = try exec.arena.dupe(command.Target, answer.targets);
    if (kept.path) |*path| {
        path.waypoints = try exec.arena.dupe(geometry.Point, path.waypoints);
        path.followers = try exec.arena.dupe(geometry.Point, path.followers);
    }
    return kept;
}
