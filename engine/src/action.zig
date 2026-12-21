//! The actions an activated unit can take, by phase (rules 8.2).

const std = @import("std");
const Phase = @import("phase.zig").Phase;

pub const ActionKind = enum {
    deploy,
    move,
    disengage,
    hold,
    run,
    ranged_attack,
    charge,
    close_ranks,
    close_combat_attack,
    /// Mission actions: offered by the Mission, not by the Phase alone.
    sabotage,
    gather,
    /// An ability used "instead of performing an action" (R-101).
    ability,
};

pub fn actionsInPhase(phase: Phase) []const ActionKind {
    return switch (phase) {
        .movement => &.{ .deploy, .move, .disengage, .hold },
        .assault => &.{ .run, .hold, .ranged_attack, .charge },
        // Close Ranks is part of the Close Combat Attack.
        .combat => &.{.close_combat_attack},
        .scoring => &.{},
    };
}

/// The Actions of the Phase a Unit may take, a Mission's aside: in the Movement Phase a Unit in
/// Reserves only Deploys and no other Unit does, and a Disengage takes Ranged Attack and Charge
/// for the Round (rules 8.5.4). The command refuses any other; `legalActions` also leaves out what
/// this Unit cannot do now, and in the Combat Phase adds `close_ranks`, which is no Command of its
/// own: it goes with the Close Combat Attack.
pub fn unitActionsInPhase(
    phase: Phase,
    deployed: bool,
    disengage_penalty: bool,
) []const ActionKind {
    return switch (phase) {
        .movement => if (deployed) &.{ .move, .disengage, .hold } else &.{.deploy},
        .assault => if (disengage_penalty) &.{ .run, .hold } else actionsInPhase(.assault),
        .combat, .scoring => actionsInPhase(phase),
    };
}

test "actionsInPhase" {
    try std.testing.expectEqual(@as(usize, 4), actionsInPhase(.movement).len);
    try std.testing.expectEqual(@as(usize, 0), actionsInPhase(.scoring).len);
}
