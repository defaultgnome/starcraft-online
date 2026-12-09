//! Game tests: the abilities of `abilities/zerg/bile_launcher.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Question = engine.rules.question.Question;
const zerg_support = @import("zerg_support.zig");
const beginBileTurn = zerg_support.beginBileTurn;
const bile_cards = zerg_support.bile_cards;
const open_ground = zerg_support.open_ground;
const setToken = zerg_support.setToken;
const token_radius = zerg_support.token_radius;

fn expectTumorAlone(s: *GameScenario) !void {
    try expectEqual(1, s.view().tokens.len);
    const tumor = s.view().tokens[0];
    try expectEqual(.creep_tumor, tumor.kind);
    try expect(tumor.stay_in_play and tumor.displacement);
    // Nothing of the Bile Bomb goes with it.
    try expectEqual(null, tumor.from_unit);
    try expectEqual(null, tumor.ability);
}

test "Biological Structure: immune to IMPACT" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const launcher = try s.put(1, .bile_launcher, .{ .at = &.{at(1500, 1000)} });
    const reader = s.reader();
    var question: Question = .{ .impact = .{ .attacker = roach, .target = launcher } };
    engine.rules.ask.ask(&reader, launcher, &question);
    try expect(question.impact.immune);
}

test "Bombard: a Bile Bomb removed with its Launcher leaves a Creep Tumor" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const launcher = try s.put(0, .bile_launcher, .{ .at = &.{at(500, 1000)} });
    _ = try setToken(&s, .bile_bomb, .bombard, 0, launcher, at(2500, 1200));
    try s.deal(0, bile_cards);
    try s.destroy(launcher, &.{0}, false);
    try expectTumorAlone(&s);
}

test "Bombard: a Bile Bomb removed at the end of the Round leaves a Creep Tumor" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const launcher = try s.put(0, .bile_launcher, .{ .at = &.{at(500, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    _ = try setToken(&s, .bile_bomb, .bombard, 0, launcher, at(2500, 1200));
    try beginBileTurn(&s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    try expectEqual(2, s.view().round);
    try expectTumorAlone(&s);
}

test "R-143 Bombard: Bile Bomb reaches past its Range to the token, which is then removed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const launcher = try s.put(0, .bile_launcher, .{ .at = &.{at(500, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(2500, 1000)} });
    try beginBileTurn(&s, .assault, 0);
    const shot: engine.Command = .{ .ranged_attack = .{
        .unit = launcher,
        .target = far,
        .weapon = 0,
    } };
    try expectEqual(.target_out_of_range, (try s.command(0, shot)).rejected);
    _ = try setToken(&s, .bile_bomb, .bombard, 0, launcher, at(2500, 1200));
    try expect((try s.command(0, shot)) == .accepted);
    try expectTumorAlone(&s);
    try expectEqual(null, s.reader().findEffect(launcher, .bombard));
}
