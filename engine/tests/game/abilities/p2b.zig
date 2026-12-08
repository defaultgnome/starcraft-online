//! Game tests: the abilities of batch P2B.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const WeaponStats = engine.characteristics.WeaponStats;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Card 0 pays; the others own the abilities under test.
const protoss_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .nerazim } },
    .{ .card = .{ .tactical = .gateway } },
    .{ .card = .{ .tactical = .forge } },
    .{ .card = .{ .tactical = .nexus } },
    .{ .card = .{ .tactical = .twilight_council } },
};
const gateway = 1;
const forge = 2;
const nexus = 3;
const council = 4;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    upgrades: []const data.UpgradeId,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), upgrades);
    try s.place(id, positions);
    return id;
}

fn turn(s: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    s.state.public.players[0].cards = protoss_cards;
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = player } });
}

fn useCard(
    s: *GameScenario,
    unit: engine.UnitId,
    card: u8,
    ability: data.AbilityId,
) !engine.StepResult {
    return s.command(0, .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = card },
        .ability = ability,
        .targets = &.{},
        .payment = &.{},
    } });
}

fn statsOf(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: []const u8,
    target: engine.UnitId,
) !WeaponStats {
    const reader = s.reader();
    const carried = engine.targeting.loadoutOf(&reader, attacker);
    for (carried.slots()) |*slot| {
        if (!std.mem.eql(u8, slot.weapon.name, name)) continue;
        return engine.characteristics.weapon(&reader, attacker, slot, target);
    }
    return error.NoSuchWeapon;
}

fn keyword(
    stats: WeaponStats,
    tag: std.meta.Tag(std.meta.Child(@FieldType(WeaponStats, "keywords"))),
) ?u8 {
    for (stats.keywords) |held| {
        if (held != tag) continue;
        return switch (held) {
            .precision, .critical_hit => |value| value,
            else => 0,
        };
    }
    return null;
}

fn shoot(s: *GameScenario, unit: engine.UnitId, target: engine.UnitId) !engine.StepResult {
    return s.command(0, .{ .ranged_attack = .{ .unit = unit, .weapon = 0, .target = target } });
}

test "Titan Killers: Close Combat Damage is 2 against Size 3 or larger" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const guard = try put(&s, 0, .praetor_guard, &.{}, &.{at(1000, 1000)});
    const large = try put(&s, 1, .siege_tank, &.{}, &.{at(1800, 1000)});
    try s.apply(.{ .status_changed = .{ .unit = large, .status = .siege_mode, .on = true } });
    const small = try put(&s, 1, .marauder, &.{}, &.{at(1800, 2000)});

    const reader = s.reader();
    const carried = engine.targeting.loadoutOf(&reader, guard);
    var checked: u8 = 0;
    for (carried.slots()) |slot| {
        const against_large = try statsOf(&s, guard, slot.weapon.name, large);
        const against_small = try statsOf(&s, guard, slot.weapon.name, small);
        try expectEqual(null, against_small.damage_fixed);
        if (slot.weapon.phase != .combat) continue;
        checked += 1;
        try expectEqual(2, against_large.damage_fixed);
    }
    try expect(checked > 0);
}

test "Resonating Glaives: the Glaive Cannon gains BUFF RoA (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const adept = try put(&s, 0, .adept, &.{.resonating_glaives}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(1600, 1000)});
    try turn(&s, .assault, 0);

    const strike = try statsOf(&s, adept, "Strike", enemy);
    const result = try s.command(0, .{ .use_ability = .{
        .unit = adept,
        .owner = .{ .unit = adept },
        .ability = .resonating_glaives,
        .targets = &.{},
        .payment = &.{0},
    } });
    try expect(result == .accepted);
    try expectEqual(3, (try statsOf(&s, adept, "Glaive Cannon", enemy)).rate_of_attack);
    const after = try statsOf(&s, adept, "Strike", enemy);
    try expectEqual(strike.rate_of_attack, after.rate_of_attack);
}

test "Quick Strikes: the first Close Combat Weapon used gains PRECISION (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(1150, 1000)});
    try turn(&s, .combat, 0);

    try expect((try useCard(&s, stalker, gateway, .quick_strikes)) == .accepted);
    const stomp = try statsOf(&s, stalker, "Stomp", enemy);
    try expectEqual(2, keyword(stomp, .precision));
    try expectEqual(1, stomp.spends.len);
    const gun = try statsOf(&s, stalker, "Particle Disruptors", enemy);
    try expectEqual(null, keyword(gun, .precision));
}

test "Ground Weapons: a Ground Unit's first Ranged Weapon gains CRITICAL HIT (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    const flyer = try put(&s, 0, .raven, &.{}, &.{at(1000, 2000)});
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(1800, 1000)});
    try turn(&s, .assault, 0);

    const refused = try useCard(&s, flyer, forge, .ground_weapons);
    try expectEqual(.target_illegal, refused.rejected);
    try expect((try useCard(&s, stalker, forge, .ground_weapons)) == .accepted);
    const gun = try statsOf(&s, stalker, "Particle Disruptors", enemy);
    try expectEqual(1, keyword(gun, .critical_hit));
    try expectEqual(1, gun.spends.len);
    try expectEqual(null, keyword(try statsOf(&s, stalker, "Stomp", enemy), .critical_hit));
}

test "Ancient Pride: the first Weapon used gains INSTANT, and only that one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marauder, &.{}, &.{at(1800, 1000)});
    try turn(&s, .assault, 0);

    try expect((try useCard(&s, stalker, nexus, .ancient_pride)) == .accepted);
    try expectEqual(0, keyword(try statsOf(&s, stalker, "Stomp", enemy), .instant));
    try expect((try shoot(&s, stalker, enemy)) == .accepted);
    try expectEqual(0, s.state.public.findUnit(stalker).?.effects.len);
    try expectEqual(null, keyword(try statsOf(&s, stalker, "Stomp", enemy), .instant));
}

test "Weapons of the Firstborn: the first Ranged Weapon reaches 4 inches farther" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(500, 1000)});
    const flyer = try put(&s, 0, .raven, &.{}, &.{at(500, 2500)});
    // Past the printed 12 inches, within 16.
    const enemy = try put(&s, 1, .marauder, &.{}, &.{at(2000, 1000)});
    try turn(&s, .assault, 0);

    try expectEqual(.target_out_of_range, (try shoot(&s, stalker, enemy)).rejected);
    const refused = try useCard(&s, flyer, council, .weapons_of_the_firstborn);
    try expectEqual(.target_illegal, refused.rejected);
    try expect((try useCard(&s, stalker, council, .weapons_of_the_firstborn)) == .accepted);
    try expect((try shoot(&s, stalker, enemy)) == .accepted);
    try expectEqual(0, s.state.public.findUnit(stalker).?.effects.len);
}

test "a Ranged Weapon grant is refused for a Unit with no Ranged Weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try put(&s, 0, .zealot, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marauder, &.{}, &.{at(1800, 1000)});
    try turn(&s, .assault, 0);

    const crit = try useCard(&s, zealot, forge, .ground_weapons);
    try expectEqual(.target_illegal, crit.rejected);
    const range = try useCard(&s, zealot, council, .weapons_of_the_firstborn);
    try expectEqual(.target_illegal, range.rejected);
    try expect((try useCard(&s, zealot, nexus, .ancient_pride)) == .accepted);
}

/// A BURROWED Stalker loses HIDDEN by moving, and player 0 takes the window.
fn revealStalker(s: *GameScenario, stalker: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = stalker, .status = .burrowed, .on = true } });
    try s.apply(.{ .status_changed = .{ .unit = stalker, .status = .hidden, .on = true } });
    const moved = try s.command(0, .{ .move = .{
        .unit = stalker,
        .leader = 0,
        .to = at(1100, 1000),
        .waypoints = &.{},
        .followers = &.{},
    } });
    try expect(moved == .accepted);
    const reacted = try s.command(0, .{ .react = .{
        .unit = stalker,
        .ability = .might_of_the_nerazim,
    } });
    try expect(reacted == .accepted);
}

test "Might of the Nerazim: BUFF Speed (2) and CRITICAL HIT (2) on the first weapon (R-099)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marauder, &.{}, &.{at(1800, 1000)});
    _ = try put(&s, 0, .zealot, &.{}, &.{at(1000, 2500)});
    try turn(&s, .movement, 0);
    const speed = engine.characteristics.speed(&s.reader(), stalker).?;

    try revealStalker(&s, stalker);
    try expectEqual(speed + 2, engine.characteristics.speed(&s.reader(), stalker).?);
    const gun = "Particle Disruptors";
    try expectEqual(2, keyword(try statsOf(&s, stalker, gun, enemy), .critical_hit));
    try expectEqual(2, keyword(try statsOf(&s, stalker, "Stomp", enemy), .critical_hit));
    // The Effect on the attacker gives nothing to those who shoot at it.
    const back = try statsOf(&s, enemy, "Quad K12", stalker);
    try expectEqual(null, keyword(back, .critical_hit));

    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect((try shoot(&s, stalker, enemy)) == .accepted);
    try expectEqual(null, keyword(try statsOf(&s, stalker, gun, enemy), .critical_hit));
    try expectEqual(speed + 2, engine.characteristics.speed(&s.reader(), stalker).?);
}
