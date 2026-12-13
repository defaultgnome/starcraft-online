//! Game tests: the abilities of `abilities/protoss/zealot.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Event = engine.Event;
const GameScenario = engine.GameScenario;
const protoss_support = @import("protoss_support.zig");
const KitShot = protoss_support.KitShot;
const chargeAt = protoss_support.chargeAt;
const evadeGranted = protoss_support.evadeGranted;
const impactDice = protoss_support.impactDice;
const keywordsOf = protoss_support.keywordsOf;
const kit_cards = protoss_support.kit_cards;
const open_ground = protoss_support.open_ground;
const statsOf = protoss_support.statsOf;
const templar_caste = protoss_support.templar_caste;
const unreducedDamage = protoss_support.unreducedDamage;
const valueOf = protoss_support.valueOf;
const wide_ground = protoss_support.wide_ground;

/// The Charge Rolls among `events`.
fn chargeDice(events: []const Event) ?[]const Event.DieFace {
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .charge) {
            return event.dice_rolled.results;
        }
    }
    return null;
}

/// Zealots of player 0 and a Marine of player 1 9 inches away, in player 0's Assault turn.
fn zealotsAndMarine(s: *GameScenario, upgrades: []const data.UpgradeId) ![2]engine.UnitId {
    const zealots = try s.put(0, .zealot, .{
        .at = &.{ at(1000, 1000), at(1000, 1150) },
        .upgrades = upgrades,
    });
    const marine = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.assault, 0);
    return .{ zealots, marine };
}

/// One Zealot charges the Marine 10 inches away and ends in Base contact with it. Every die
/// rolled after the Charge Roll misses.
fn zealotCharges(upgrades: []const data.UpgradeId) !usize {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)}, .upgrades = upgrades });
    const marine = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try s.activation(.assault, 0);
    try s.forceDice(&.{6});
    _ = (try s.command(0, try chargeAt(&s, zealot, marine))).accepted;
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1 });
    const moved = try s.command(0, .{ .charge_move = .{ .to = at(2000 - 126, 1000) } });
    return impactDice(moved.accepted);
}

test "Titan Killers: Close Combat Damage is 2 against Size 3 or larger" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const guard = try s.put(0, .praetor_guard, .{ .at = &.{at(1000, 1000)} });
    const large = try s.put(1, .siege_tank, .{ .at = &.{at(1800, 1000)} });
    try s.apply(.{ .status_changed = .{ .unit = large, .status = .siege_mode, .on = true } });
    const small = try s.put(1, .marauder, .{ .at = &.{at(1800, 2000)} });

    const reader = s.reader();
    const carried = reader.loadout(guard);
    var checked: u8 = 0;
    for (carried.slots()) |slot| {
        const against_large = try statsOf(&s, guard, slot.weapon.id, large);
        const against_small = try statsOf(&s, guard, slot.weapon.id, small);
        try expectEqual(null, against_small.damage_fixed);
        if (slot.weapon.phase != .combat) continue;
        checked += 1;
        try expectEqual(2, against_large.damage_fixed);
    }
    try expect(checked > 0);
}

test "Charge: the Charge Roll is 2D6, the higher counting" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const units = try zealotsAndMarine(&s, &.{});
    try expect((try s.use(.{
        .unit = units[0],
        .ability = .charge,
        .payment = &.{0},
    })) == .accepted);
    try s.forceDice(&.{ 2, 6 });
    const events = (try s.command(0, try chargeAt(&s, units[0], units[1]))).accepted;
    try std.testing.expectEqualSlices(Event.DieFace, &.{ 2, 6 }, chargeDice(events).?);
    // Speed 4 and the 6 rolled.
    const moving = s.view().decisionTop().?.charge_move;
    try expectEqual(1000, moving.distance);
}

test "Charge: without it the Charge Roll is one die" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const units = try zealotsAndMarine(&s, &.{});
    try s.forceDice(&.{6});
    const events = (try s.command(0, try chargeAt(&s, units[0], units[1]))).accepted;
    try expectEqual(1, chargeDice(events).?.len);
}

test "My Life for Aiur: each eligible Model makes one more IMPACT die" {
    try expectEqual(3, try zealotCharges(&.{}));
    try expectEqual(4, try zealotCharges(&.{.my_life_for_aiur}));
}

test "Charge: not offered once the Unit has taken its Action, so the Activation ends" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const units = try zealotsAndMarine(&s, &.{});
    _ = (try s.command(0, .{ .hold = .{ .unit = units[0] } })).accepted;
    try expectEqual(1, s.view().decisionTop().?.activation.player);
}

test "Precognition: the Praetor Guard may always roll Evade" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const guard = try s.put(0, .praetor_guard, .{ .at = &.{at(1000, 1000)} });
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1300, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try expect(evadeGranted(&s, guard, enemy));
    try expect(!evadeGranted(&s, zealot, enemy));
}

test "We Stand as One: PRECISION (2) against an enemy a friend is also Engaged with" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.we_stand_as_one},
    });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    const blades = .psi_blades;
    try expectEqual(null, valueOf(try keywordsOf(&s, zealot, blades, enemy), .precision));
    _ = try s.put(0, .zealot, .{ .at = &.{at(1300, 1000)} });
    try expectEqual(2, valueOf(try keywordsOf(&s, zealot, blades, enemy), .precision));
}

test "Zealous Round: count as Activated to take 2 off the Total Damage" {
    const unreduced = try unreducedDamage(.marauder);
    var shot = try KitShot.init(.marauder);
    defer shot.s.deinit();
    try shot.fire();
    const result = try shot.s.command(0, .{ .react = .{
        .unit = KitShot.zealot,
        .ability = .zealous_round,
    } });
    try expect(result == .accepted);
    try expectEqual(unreduced - 2, shot.damage());
    try expect(shot.s.reader().activatedThisPhase(KitShot.zealot));
}

test "Zealous Round is not offered to an Activated Unit" {
    var shot = try KitShot.init(.marauder);
    defer shot.s.deinit();
    try shot.s.deal(0, &.{});
    try shot.s.apply(.{ .activation_marked = .{ .unit = KitShot.zealot, .phase = .assault } });
    try shot.fire();
    try expectEqual(null, shot.window());
}

test "Leg Enhancements: this Unit performs a 2 inch Move action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.leg_enhancements},
    });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, kit_cards);
    try s.activation(.movement, 0);

    var sent: engine.Command = .{ .use_ability = .{
        .unit = zealot,
        .owner = .{ .unit = zealot },
        .ability = .leg_enhancements,
        .targets = &.{},
        .payment = &.{0},
    } };
    try expectEqual(.end_illegal, (try s.command(0, sent)).rejected);
    sent.use_ability.path = .{ .to = at(1201, 1000) };
    try expectEqual(.path_too_long, (try s.command(0, sent)).rejected);
    sent.use_ability.path = .{ .to = at(1200, 1000) };
    try expect(try s.command(0, sent) == .accepted);
    try expectEqual(at(1200, 1000), s.unitOf(zealot).models[0].position);
}

test "Leg Enhancements is not offered to an Engaged Unit, which could not Move" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.leg_enhancements},
    });
    _ = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    try s.deal(0, kit_cards);
    try s.activation(.movement, 0);

    const listed = try engine.query.usableAbilities(s.arena.allocator(), s.view(), zealot);
    for (listed) |option| try expect(option.ability != .leg_enhancements);
}
