//! Game tests: the abilities of `abilities/terran/goliath.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");
const beginBoostTurn = terran_support.beginBoostTurn;
const open_ground = terran_support.open_ground;
const stats = terran_support.stats;

test "Target Lock: friendly Goliaths' Autocannons gain Surge Light, Armoured, D3+1" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 1000)} });
    const other = try s.put(0, .goliath, .{ .at = &.{at(1000, 1600)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    const bystander = try s.put(1, .zergling, .{ .at = &.{at(1800, 1600)} });
    try beginBoostTurn(&s, goliath, .movement, null);
    try expect(try s.use(.{
        .unit = goliath,
        .ability = .target_lock,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    }) == .accepted);
    for ([_]engine.UnitId{ goliath, other }) |friend| {
        const locked = try stats(&s, friend, .autocannon, enemy);
        try expectEqual(.d3_plus_1, locked.surge_dice.?);
        for ([_]data.CombatTag{ .light, .armoured }) |tag| {
            try expect(std.mem.findScalar(data.CombatTag, locked.surge_tags, tag) != null);
        }
    }
    try expect((try stats(&s, goliath, .autocannon, bystander)).surge_dice != .d3_plus_1);
    const missiles = try stats(&s, goliath, .hellfire_missiles, enemy);
    try expectEqual(.d3, missiles.surge_dice.?);
}
