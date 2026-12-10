//! Game tests: the Structure ability (D15), on the Summoned Unit cards that print it.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");
const movementTurn = terran_support.movementTurn;
const open_ground = terran_support.open_ground;
const seat = terran_support.seat;

test "D15 a Structure is never Activated" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const pylon = try s.put(0, .pylon, .{ .at = &.{at(1000, 1000)} });
    try s.activation(.movement, 0);
    const held = try s.command(0, .{ .hold = .{ .unit = pylon } });
    try expectEqual(.not_eligible_now, held.rejected);
}

test "D15 a Structure never Controls a Mission Marker, with or without Supply" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.apply(.{ .marker_changed = .{
        .marker = 0,
        .value = .{ .on_battlefield = true, .position = at(2000, 1500) },
    } });
    _ = try s.put(0, .pylon, .{ .at = &.{at(2000, 1700)} });
    const found = engine.rules.marker_control.markerControl(&s.reader(), 0);
    try expectEqual(null, found.controller);
    // The same Supply 0 on a Unit that is no Structure controls it (the Zero Supply Exception).
    _ = try s.put(0, .roachling, .{ .at = &.{at(2000, 1300)} });
    try expectEqual(0, engine.rules.marker_control.markerControl(&s.reader(), 0).controller.?);
}

fn missile(s: *GameScenario, from: engine.UnitId, target: engine.UnitId) !engine.StepResult {
    return s.use(.{
        .unit = from,
        .ability = .anti_armour_missile,
        .targets = &.{.{ .unit = target }},
        .payment = &.{0},
    });
}

test "D15 an ability cannot target a Structure" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 1000)} });
    const turret = try s.put(1, .auto_turret, .{ .at = &.{at(2000, 1000)} });
    const marauder = try s.put(1, .marauder, .{ .at = &.{at(2000, 1300)} });
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);
    try expectEqual(.target_illegal, (try missile(&s, raven, turret)).rejected);
    try expect(try missile(&s, raven, marauder) == .accepted);
}

test "Decoy: an ability cannot target it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 1000)} });
    const decoy = try s.put(1, .holo_decoy, .{ .at = &.{at(2000, 1000)} });
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);
    try expectEqual(.target_illegal, (try missile(&s, raven, decoy)).rejected);
}

test "Decoy: it never Controls a Mission Marker" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.apply(.{ .marker_changed = .{
        .marker = 0,
        .value = .{ .on_battlefield = true, .position = at(2000, 1500) },
    } });
    _ = try s.put(0, .holo_decoy, .{ .at = &.{at(2000, 1700)} });
    const found = engine.rules.marker_control.markerControl(&s.reader(), 0);
    try expectEqual(null, found.controller);
}
