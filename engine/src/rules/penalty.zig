//! The Disengage penalty (rules 8.5.4): no Ranged Attack and no Charge this Round.

const std = @import("std");
const questions = @import("question.zig");
const asking = @import("ask.zig");
const ids = @import("../ids.zig");
const Reader = @import("../abilities/reader.zig").Reader;

/// `legalActions` asks with a Reader that cannot allocate, so no answer to
/// `Question.disengage_penalty` may use the arena or need the Board.
pub fn disengagePenalty(reader: *const Reader, unit: ids.UnitId) bool {
    const held = reader.unit(unit);
    if (!held.disengage_penalty) return false;
    // A view from JavaScript may name any owner, whose cards are not there to ask.
    if (held.owner >= ids.player_count) return true;
    var question: questions.Question = .{ .disengage_penalty = .{ .unit = unit } };
    asking.ask(reader, unit, &question);
    return !question.disengage_penalty.ignored;
}

test "a Unit has the Disengage penalty its Disengage left it" {
    var units = [_]@import("../unit.zig").Unit{.{
        .id = 1,
        .owner = 0,
        .profile = .marine,
        .deployed = true,
        .models = &.{},
    }};
    const view: @import("../game_view.zig").GameView = .{
        .rules_version = .current,
        .round = 1,
        .phase = .assault,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &units,
        .decisions = &.{},
    };
    const reader: Reader = .{ .view = &view, .arena = std.testing.allocator };
    try std.testing.expect(!disengagePenalty(&reader, 1));
    units[0].disengage_penalty = true;
    try std.testing.expect(disengagePenalty(&reader, 1));
}
