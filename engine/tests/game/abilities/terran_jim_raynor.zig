//! Game tests: the abilities of `abilities/terran/jim_raynor.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const characteristics = engine.rules.characteristics;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");
const accept = terran_support.accept;
const armed_forces = terran_support.armed_forces;
const beginHeroTurn = terran_support.beginHeroTurn;
const open_ground = terran_support.open_ground;
const penalised = terran_support.penalised;
const refusal = terran_support.refusal;

fn criticalHit(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: data.WeaponId,
    target: engine.UnitId,
) !u8 {
    const reader = s.reader();
    const carried = reader.loadout(attacker);
    const slot = &carried.weapons[carried.slotOf(name).?];
    const stats = try characteristics.weapon(&reader, attacker, slot, target);
    for (stats.keywords) |held| {
        if (held == .critical_hit) return held.critical_hit;
    }
    return 0;
}

fn order(raynor: engine.UnitId, option: u8, friend: *const [1]engine.Target) //
GameScenario.Use {
    var used = GameScenario.Use{ .unit = raynor, .ability = .orders };
    used.option = option;
    used.targets = friend;
    used.payment = if (option == 2) &.{ 0, 1 } else &.{0};
    return used;
}

test "Orders: CRITICAL HIT (2), no Disengage penalty, or the Activation Marker removed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try s.put(0, .jim_raynor, .{ .at = &.{at(1000, 1000)} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(1500, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{ armed_forces, armed_forces, armed_forces, armed_forces });
    try beginHeroTurn(&s, raynor, .movement);
    const friend: [1]engine.Target = .{.{ .unit = marine }};

    try accept(&s, order(raynor, 0, &friend));
    try expectEqual(2, try criticalHit(&s, marine, .c_14_rifle, enemy));

    var second = order(raynor, 1, &friend);
    second.payment = &.{1};
    try accept(&s, second);
    try expect(!penalised(&s, marine));
    // Both stand, as they are different effects.
    try expectEqual(2, try criticalHit(&s, marine, .c_14_rifle, enemy));

    // The marker option costs 2 CP and needs an activated Unit.
    var third = order(raynor, 2, &friend);
    third.payment = &.{ 2, 3 };
    try expectEqual(engine.Rejection.target_illegal, try refusal(&s, third));
    try s.apply(.{ .activation_marked = .{ .unit = marine, .phase = .movement } });
    try accept(&s, third);
    try expectEqual(null, s.unitOf(marine).activated_in);
}

test "Orders: another Friendly Biological Unit Within 8\"" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try s.put(0, .jim_raynor, .{ .at = &.{at(1000, 1000)} });
    const far = try s.put(0, .marine, .{ .at = &.{at(2000, 1000)} });
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1500, 1500)} });
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(&s, raynor, .movement);
    for ([_]engine.UnitId{ raynor, far, tank }) |id| {
        const friend: [1]engine.Target = .{.{ .unit = id }};
        try expect(try s.use(order(raynor, 0, &friend)) == .rejected);
    }
}

test "Freedom Fighters: friends Within 8\" never count below Supply 1" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try s.put(0, .jim_raynor, .{ .at = &.{at(1000, 1000)} });
    // One Marine has Supply 0.
    const near = try s.put(0, .marine, .{ .at = &.{at(1500, 1000)} });
    const far = try s.put(0, .marine, .{ .at = &.{at(3000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1000, 1500)} });
    const reader = s.reader();
    try expectEqual(1, engine.rules.supply.objectiveSupply(&reader, near, 0));
    try expectEqual(0, engine.rules.supply.objectiveSupply(&reader, far, 0));
    try expectEqual(0, engine.rules.supply.objectiveSupply(&reader, enemy, 0));
    // His own Supply 1, with Commander's 1 on top.
    try expectEqual(2, engine.rules.supply.objectiveSupply(&reader, raynor, 0));
}
