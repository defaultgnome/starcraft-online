//! Game tests: the abilities of `abilities/terran/siege_tank.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");
const begin = terran_support.begin;
const movementTurn = terran_support.movementTurn;
const open_ground = terran_support.open_ground;
const seat = terran_support.seat;
const stats = terran_support.stats;
const table = terran_support.table;

const gap = [_]engine.geometry.Terrain{ wall(0, 1500), wall(1750, 5400) };

const low_wall = [_]engine.geometry.Terrain{.{
    .footprint = &.{ at(1200, 500), at(1250, 500), at(1250, 1500), at(1200, 1500) },
    .size = 1,
    .kind = .wall,
}};

fn wall(comptime left: i32, comptime right: i32) engine.geometry.Terrain {
    return .{
        .footprint = &.{ at(left, 1000), at(right, 1000), at(right, 1100), at(left, 1100) },
        .size = 3,
        .kind = .wall,
    };
}

fn toughOf(s: *GameScenario, unit: engine.UnitId) u8 {
    var question: engine.rules.question.Question = .{ .target_keywords = .{
        .defender = unit,
        .attacker = null,
    } };
    engine.rules.ask.ask(&s.reader(), unit, &question);
    return question.target_keywords.tough;
}

test "Aftershock Rounds: in SIEGE MODE the Damage is the target's Size, at least 1" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const marauder = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    const burrowed = try s.put(1, .roach, .{ .at = &.{at(1800, 1500)} });
    try s.apply(.{ .status_changed = .{ .unit = burrowed, .status = .burrowed, .on = true } });
    try expectEqual(null, (try stats(&s, tank, .shock_cannon, marauder)).damage_fixed);
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    try expectEqual(2, (try stats(&s, tank, .shock_cannon, marauder)).damage_fixed);
    try expectEqual(1, (try stats(&s, tank, .shock_cannon, burrowed)).damage_fixed);
}

test "Point Blank: in SIEGE MODE no Engaged enemy may be targeted, others may" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1200, 1000)} });
    const reader = s.reader();
    const carried = reader.loadout(tank);
    const cannon = carried.slotOf(.shock_cannon).?;
    try expectEqual(null, try s.checkTarget(tank, 0, enemy, null));
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    const refused = try s.checkTarget(tank, cannon, enemy, null);
    try expectEqual(.target_illegal, refused.?);
}

test "Large: a Size 1 Impassable piece the Siege Tank crosses is removed" {
    var s = GameScenario.init(.{ .width = 5400, .height = 3600, .terrain = &low_wall });
    defer s.deinit();
    try begin(&s, 0);
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = tank, .stage = .before_action } });
    const over: engine.Command = .{ .move = .{ .unit = tank, .to = at(1500, 1000) } };
    try expect(try s.command(0, over) == .accepted);
    try expectEqual(0, s.view().present() & 1);
}

test "Large: the Siege Tank cannot pass a 2.5\" gap" {
    var s = GameScenario.init(.{ .width = 5400, .height = 3600, .terrain = &gap });
    defer s.deinit();
    try begin(&s, 0);
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1625, 800)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = tank, .stage = .before_action } });
    const through: engine.Command = .{ .move = .{ .unit = tank, .to = at(1625, 1300) } };
    try expectEqual(.path_blocked, (try s.command(0, through)).rejected);
}

test "the data's 150 mm Siege Tank deploys from its Entry Edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    try begin(&s, 0);
    const tank = try s.unit(0, .siege_tank, 1, &.{});
    const deploy: engine.Command = .{ .deploy = .{
        .unit = tank,
        .from = at(900, -295),
        .to = at(900, 295),
    } };
    try expect(try s.command(0, deploy) == .accepted);
    try expectEqual(295, s.unitOf(tank).models[0].base.circle.radius);
}

test "the data's 150 mm Siege Tank cannot end a Move over a Marine" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    try begin(&s, 0);
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(0, .marine, .{ .at = &.{at(1800, 1000)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = tank, .stage = .before_action } });
    // Radii of 295 and 63.
    const over: engine.Command = .{ .move = .{ .unit = tank, .to = at(1443, 1000) } };
    try expectEqual(.end_illegal, (try s.command(0, over)).rejected);
    const clear: engine.Command = .{ .move = .{ .unit = tank, .to = at(1440, 1000) } };
    try expect(try s.command(0, clear) == .accepted);
}

test "Mode Transformation: gains SIEGE MODE and Size 3, later loses it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.mode_transformation},
    });
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);

    try expect((try s.use(.{
        .unit = tank,
        .ability = .mode_transformation,
        .payment = &.{0},
    })) == .accepted);
    try expect(s.reader().hasStatus(tank, .siege_mode));
    try expectEqual(3, engine.rules.characteristics.size(&s.reader(), tank));

    try s.apply(.round_cleaned_up);
    try s.phase(2, .movement);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect((try s.use(.{
        .unit = tank,
        .ability = .mode_transformation,
        .payment = &.{0},
    })) == .accepted);
    try expect(!s.reader().hasStatus(tank, .siege_mode));
}

test "Heavy Plating: TOUGH (1), but not in SIEGE MODE" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    try expectEqual(1, toughOf(&s, tank));
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    try expectEqual(0, toughOf(&s, tank));
}
