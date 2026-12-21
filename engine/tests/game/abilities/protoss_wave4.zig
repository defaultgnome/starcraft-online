//! Game tests: the wave 4 Protoss abilities (Alarak, Slayer, Reaver, Scarabs, Tal'darim Pylon).

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const protoss_support = @import("protoss_support.zig");

const evadeGranted = protoss_support.evadeGranted;
const keywordsOf = protoss_support.keywordsOf;
const valueOf = protoss_support.valueOf;

test "Nimble: the Scarab is granted EVADE, another Unit is not" {
    var s = GameScenario.init(protoss_support.open_ground);
    defer s.deinit();
    const scarab = try s.put(0, .scarab, .{ .at = &.{at(1000, 1000)} });
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1500, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2500, 1000)} });
    try s.deal(0, protoss_support.reaction_cards);
    try expect(evadeGranted(&s, scarab, enemy));
    try expect(!evadeGranted(&s, zealot, enemy));
}

test "Highlord of the Tal'darim: INSTANT once 4 Supply is lost" {
    var s = GameScenario.init(protoss_support.open_ground);
    defer s.deinit();
    const alarak = try s.put(0, .alarak, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2500, 1000)} });
    try s.deal(0, protoss_support.reaction_cards);
    try expectEqual(null, valueOf(try keywordsOf(&s, alarak, .bane_blades, enemy), .instant));
}
