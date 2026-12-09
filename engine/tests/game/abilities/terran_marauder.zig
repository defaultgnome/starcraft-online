//! Game tests: the abilities of `abilities/terran/marauder.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const characteristics = engine.rules.characteristics;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");
const accept = terran_support.accept;
const attackWith = terran_support.attackWith;
const begin = terran_support.begin;
const beginBoostTurn = terran_support.beginBoostTurn;
const beginHeroTurn = terran_support.beginHeroTurn;
const keyword = terran_support.keyword;
const open_ground = terran_support.open_ground;
const precision = terran_support.precision;
const proxy = terran_support.proxy;
const radius = terran_support.radius;
const seat = terran_support.seat;
const stats = terran_support.stats;
const table = terran_support.table;

const armed_forces: engine.CardState = .{ .card = .{ .faction = .terran_armed_forces } };

test "Stimpack: NON-LETHAL DAMAGE (2), BUFF Speed (3), PRECISION (3) on rifle and Strike" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    const printed = characteristics.speed(&s.reader(), marine).?;
    try beginBoostTurn(&s, marine, .movement, null);
    try expect(try s.use(.{ .unit = marine, .ability = .stimpack, .payment = &.{0} }) == .accepted);
    try expectEqual(2, s.unitOf(marine).damage);
    try expectEqual(printed + 3, characteristics.speed(&s.reader(), marine).?);
    try expectEqual(3, precision(try stats(&s, marine, .c_14_rifle, enemy)));
    try expectEqual(3, precision(try stats(&s, marine, .strike, enemy)));
}

test "Stimpack on a Marauder: PRECISION (2) on the Quad K12 and Strike" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marauder = try s.put(0, .marauder, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    try beginBoostTurn(&s, marauder, .movement, null);
    try expect(try s.use(.{
        .unit = marauder,
        .ability = .stimpack,
        .payment = &.{0},
    }) == .accepted);
    try expectEqual(2, precision(try stats(&s, marauder, .quad_k12, enemy)));
    try expectEqual(2, precision(try stats(&s, marauder, .strike, enemy)));
    // An enemy's weapon gains nothing from shooting a stimmed Unit.
    try expectEqual(0, precision(try stats(&s, enemy, .claws, marauder)));
}

test "Commando Stimpack: BUFF Speed (3) and PRECISION (2), and no Damage" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marauder = try s.put(0, .spec_ops_marauder, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    const printed = characteristics.speed(&s.reader(), marauder).?;
    try beginBoostTurn(&s, marauder, .movement, null);
    try expect(try s.use(.{
        .unit = marauder,
        .ability = .commando_stimpack,
        .payment = &.{0},
    }) == .accepted);
    try expectEqual(0, s.unitOf(marauder).damage);
    try expectEqual(printed + 3, characteristics.speed(&s.reader(), marauder).?);
    try expectEqual(2, precision(try stats(&s, marauder, .quad_k12, enemy)));
    try expectEqual(2, precision(try stats(&s, marauder, .strike, enemy)));
}

test "Magrail Munitions: only the first Attack of the game with the Quad K12 gains PIERCE" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marauder = try s.put(0, .spec_ops_marauder, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .siege_tank, .{ .at = &.{at(1700, 1000)} });
    const pierce = keyword(try stats(&s, marauder, .quad_k12, enemy), .pierce).?.pierce;
    try expectEqual(.armoured, pierce.tag);
    try expectEqual(3, pierce.damage);
    try beginBoostTurn(&s, marauder, .assault, null);
    try attackWith(&s, marauder, .quad_k12, enemy);
    const after = keyword(try stats(&s, marauder, .quad_k12, enemy), .pierce);
    try expect(after == null or after.?.pierce.damage != 3);
    // It lasts the whole game.
    try s.apply(.round_cleaned_up);
    const later = keyword(try stats(&s, marauder, .quad_k12, enemy), .pierce);
    try expect(later == null or later.?.pierce.damage != 3);
}

test "Spec Ops Armour: HIDDEN until the Unit performs another action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marauder = try s.put(0, .spec_ops_marauder, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .zergling, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{proxy});
    try beginHeroTurn(&s, marauder, .movement);
    var used = GameScenario.Use{ .unit = marauder, .ability = .spec_ops_armour };
    used.payment = &.{0};
    try accept(&s, used);
    try expect(s.unitOf(marauder).statuses.hidden);
    try expect(try s.command(0, .{ .hold = .{ .unit = marauder } }) == .accepted);
    try expect(!s.unitOf(marauder).statuses.hidden);
}

test "Raiders Roll: Stimpack in Reserves for 1 CP less, then the Deploy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    const marine = try s.unit(0, .marine, 1, &.{});
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    const refused = try s.use(.{ .unit = marine, .ability = .stimpack });
    try expectEqual(.unit_in_reserves, refused.rejected);
    // No card pays: 1 CP less 1.
    try expect(try s.use(.{ .unit = raiders, .ability = .stimpack }) == .accepted);
    try expectEqual(2, s.unitOf(raiders).damage);
    const deploy: engine.Command = .{ .deploy = .{
        .unit = raiders,
        .from = at(900, -radius),
        .to = at(900, 700 - radius),
    } };
    try expect(try s.command(0, deploy) == .accepted);
}

test "Raiders Roll: on the battlefield Stimpack costs its CP" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    try s.deal(0, &.{armed_forces});
    const raiders = try s.put(0, .raynors_raider, .{ .at = &.{at(900, 900)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = raiders, .stage = .before_action } });
    const unpaid = try s.use(.{ .unit = raiders, .ability = .stimpack });
    try expectEqual(.cost_unpaid, unpaid.rejected);
}

test "Marauders deploy with the Follower set clear of the data's 50 mm Base" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    try begin(&s, 0);
    const marauders = try s.unit(0, .marauder, 2, &.{});
    const deploy: engine.Command = .{ .deploy = .{
        .unit = marauders,
        .from = at(900, -98),
        .to = at(900, 300),
    } };
    try expect(try s.command(0, deploy) == .accepted);
    const models = s.unitOf(marauders).models;
    const apart = engine.geometry.circlesOverlap(
        .{ .centre = models[0].position, .radius = models[0].base.circle.radius },
        .{ .centre = models[1].position, .radius = models[1].base.circle.radius },
    );
    try expect(!apart);
}

test "Suppression Shells: DEBUFF Speed (3) on an Enemy charging a friend within 8 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const charger = try s.put(0, .marauder, .{ .at = &.{at(3000, 1000)} });
    const charged = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    const marauders = try s.put(1, .spec_ops_marauder, .{ .at = &.{at(1500, 1000)} });
    try seat(&s, 1, .factory);
    try s.phase(1, .assault);
    try s.apply(.{ .unit_activated = .{ .unit = charger } });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = charger, .stage = .in_action } });
    try s.offer(.{
        .charge_declared = .{ .unit = charger, .targets = &.{charged} },
    });
    const before = engine.rules.characteristics.speed(&s.reader(), charger).?;

    const answered = try s.command(1, .{ .react = .{
        .unit = marauders,
        .ability = .suppression_shells,
        .payment = &.{0},
    } });
    try expect(answered == .accepted);
    try expectEqual(before - 3, engine.rules.characteristics.speed(&s.reader(), charger).?);
}

test "Veteran of Tarsonis: Armour is 1 better within 3 inches of a Mission Marker" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const near = try s.put(0, .marauder, .{
        .at = &.{at(1300, 1000)},
        .upgrades = &.{.veteran_of_tarsonis},
    });
    const far = try s.put(0, .marauder, .{
        .at = &.{at(2400, 1000)},
        .upgrades = &.{.veteran_of_tarsonis},
    });
    const without = engine.rules.characteristics.armour(&s.reader(), near);
    s.marker(0, .{ .position = at(1000, 1000) });
    try expectEqual(without - 1, engine.rules.characteristics.armour(&s.reader(), near));
    try expectEqual(without, engine.rules.characteristics.armour(&s.reader(), far));
}
