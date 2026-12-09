//! Game tests: the abilities of `abilities/protoss/sentry.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const protoss_support = @import("protoss_support.zig");
const Shot = protoss_support.Shot;
const aimed = protoss_support.aimed;
const open_ground = protoss_support.open_ground;
const templar_caste = protoss_support.templar_caste;
const token_radius = protoss_support.token_radius;
const tokensOf = protoss_support.tokensOf;

/// The Attack Dice one Marine's rifle would roll against `target`.
fn rangedDice(s: *GameScenario, attacker: engine.UnitId, target: engine.UnitId) !u16 {
    for (try s.validTargets(attacker, 0)) |option| {
        if (option.unit == target) return option.dice;
    }
    return error.NotATarget;
}

test "Force Field: one token Within 8\" in an unoccupied space" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const sentry = try s.put(0, .sentry, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1500, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const base = GameScenario.Use{ .unit = sentry, .ability = .force_field, .payment = &.{0} };
    const occupied = try aimed(&s, base, &.{at(1500, 1000)});
    try expectEqual(.end_illegal, (try s.use(occupied)).rejected);
    const far = try aimed(&s, base, &.{at(2200, 1000)});
    try expectEqual(.target_out_of_range, (try s.use(far)).rejected);
    try expect((try s.use(try aimed(&s, base, &.{at(1000, 1500)}))) == .accepted);
    try expectEqual(1, tokensOf(&s).len);
    try expectEqual(.force_field, tokensOf(&s)[0].kind);
}

test "Solid-Field Projectors: sets a Force Field token" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const upgrades: []const data.UpgradeId = &.{.solid_field_projectors};
    const sentry = try s.put(0, .sentry, .{ .at = &.{at(1000, 1000)}, .upgrades = upgrades });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const used = try aimed(&s, .{
        .unit = sentry,
        .ability = .solid_field_projectors,
        .payment = &.{0},
    }, &.{at(1000, 1500)});
    try expect((try s.use(used)) == .accepted);
    try expectEqual(.force_field, tokensOf(&s)[0].kind);
}

test "Guardian Shield: one die fewer against a Friendly Unit Within 4\"" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sentry = try s.put(0, .sentry, .{ .at = &.{at(1000, 1000)} });
    const near = try s.put(0, .zealot, .{ .at = &.{at(1400, 1000)} });
    const far = try s.put(0, .zealot, .{ .at = &.{at(2400, 1000)} });
    const marine = try s.put(1, .marine, .{ .at = &.{at(1800, 1500)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const dice = try rangedDice(&s, marine, near);
    try expect((try s.use(.{
        .unit = sentry,
        .ability = .guardian_shield,
        .payment = &.{0},
    })) == .accepted);
    try expectEqual(dice - 1, try rangedDice(&s, marine, near));
    try expectEqual(dice - 1, try rangedDice(&s, marine, sentry));
    try expectEqual(dice, try rangedDice(&s, marine, far));
}

test "Force Field at the data's sizes: the token keeps clear of the Sentry's Base" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.dataBaseSizes();
    const sentry = try s.put(0, .sentry, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const base = GameScenario.Use{ .unit = sentry, .ability = .force_field, .payment = &.{0} };
    // Radii of 98 (50 mm) and 157 (80 mm).
    const on_sentry = try aimed(&s, base, &.{at(1000, 1250)});
    try expectEqual(.end_illegal, (try s.use(on_sentry)).rejected);
    try expect((try s.use(try aimed(&s, base, &.{at(1000, 1260)}))) == .accepted);
    try expectEqual(157, tokensOf(&s)[0].circle.radius);
}

test "Hallucination: a friend Within 4 inches of the Sentry may Evade" {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    defer shot.deinit();
    const sentry = try shot.s.put(0, .sentry, .{
        .at = &.{at(1000, 1300)},
        .upgrades = &.{.hallucination},
    });
    try shot.fire(0);
    try expect((try shot.react(sentry, .hallucination)) == .accepted);
    try shot.declineAll();
    try expect(shot.rolled(.evade) > 0);
}

test "Hallucination is not offered for a friend farther than 4 inches" {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    defer shot.deinit();
    _ = try shot.s.put(0, .sentry, .{ .at = &.{at(1000, 1600)}, .upgrades = &.{.hallucination} });
    try shot.fire(0);
    try expect(!try shot.offered(.hallucination));
}
