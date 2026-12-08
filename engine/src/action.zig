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

test "actionsInPhase" {
    try std.testing.expectEqual(@as(usize, 4), actionsInPhase(.movement).len);
    try std.testing.expectEqual(@as(usize, 0), actionsInPhase(.scoring).len);
}
