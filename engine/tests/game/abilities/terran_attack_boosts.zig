//! Game tests: the abilities of `abilities/terran/attack_boosts.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const characteristics = engine.characteristics;
const targeting = engine.targeting;
const Point = engine.geometry.Point;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// The Unit's Turn, before its action, with `card` and a 2-resource card to pay with.
fn beginTurn(
    s: *GameScenario,
    unit: engine.UnitId,
    phase: engine.Phase,
    card: ?data.TacticalCardId,
) !void {
    const player = s.reader().owner(unit);
    const cards = try s.arena.allocator().dupe(engine.CardState, &.{
        .{ .card = .{ .tactical = .barracks_proxy } },
        .{ .card = .{ .tactical = card orelse .barracks_proxy } },
    });
    try s.deal(player, cards);
    try s.phase(1, phase);
    try openTurn(s, unit);
}

fn openTurn(s: *GameScenario, unit: engine.UnitId) !void {
    const player = s.reader().owner(unit);
    try s.decide(.{ .activation = .{ .player = player } });
    try s.decide(.{ .unit_turn = .{ .player = player, .unit = unit, .stage = .before_action } });
}

fn stats(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: []const u8,
    target: engine.UnitId,
) !characteristics.WeaponStats {
    const reader = s.reader();
    const carried = reader.loadout(attacker);
    const slot = &carried.weapons[carried.slotNamed(name).?];
    return characteristics.weapon(&reader, attacker, slot, target);
}

fn keyword(
    found: characteristics.WeaponStats,
    kind: std.meta.Tag(@FieldType(engine.Effect.KeywordGrant, "keyword")),
) ?@FieldType(engine.Effect.KeywordGrant, "keyword") {
    for (found.keywords) |held| {
        if (held == kind) return held;
    }
    return null;
}

fn precision(found: characteristics.WeaponStats) u8 {
    const held = keyword(found, .precision) orelse return 0;
    return held.precision;
}

test "Stimpack: NON-LETHAL DAMAGE (2), BUFF Speed (3), PRECISION (3) on rifle and Strike" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    const printed = characteristics.speed(&s.reader(), marine).?;
    try beginTurn(&s, marine, .movement, null);
    try expect(try s.use(.{ .unit = marine, .ability = .stimpack, .payment = &.{0} }) == .accepted);
    try expectEqual(2, s.unitOf(marine).damage);
    try expectEqual(printed + 3, characteristics.speed(&s.reader(), marine).?);
    try expectEqual(3, precision(try stats(&s, marine, "C-14 Rifle", enemy)));
    try expectEqual(3, precision(try stats(&s, marine, "Strike", enemy)));
}

test "Stimpack on a Marauder: PRECISION (2) on the Quad K12 and Strike" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marauder = try s.put(0, .marauder, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    try beginTurn(&s, marauder, .movement, null);
    try expect(try s.use(.{
        .unit = marauder,
        .ability = .stimpack,
        .payment = &.{0},
    }) == .accepted);
    try expectEqual(2, precision(try stats(&s, marauder, "Quad K12", enemy)));
    try expectEqual(2, precision(try stats(&s, marauder, "Strike", enemy)));
    // An enemy's weapon gains nothing from shooting a stimmed Unit.
    try expectEqual(0, precision(try stats(&s, enemy, "Claws", marauder)));
}

test "Commando Stimpack: BUFF Speed (3) and PRECISION (2), and no Damage" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marauder = try s.put(0, .spec_ops_marauder, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    const printed = characteristics.speed(&s.reader(), marauder).?;
    try beginTurn(&s, marauder, .movement, null);
    try expect(try s.use(.{
        .unit = marauder,
        .ability = .commando_stimpack,
        .payment = &.{0},
    }) == .accepted);
    try expectEqual(0, s.unitOf(marauder).damage);
    try expectEqual(printed + 3, characteristics.speed(&s.reader(), marauder).?);
    try expectEqual(2, precision(try stats(&s, marauder, "Quad K12", enemy)));
    try expectEqual(2, precision(try stats(&s, marauder, "Strike", enemy)));
}

test "Aftershock Rounds: in SIEGE MODE the Damage is the target's Size, at least 1" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const marauder = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    const burrowed = try s.put(1, .roach, .{ .at = &.{at(1800, 1500)} });
    try s.apply(.{ .status_changed = .{ .unit = burrowed, .status = .burrowed, .on = true } });
    try expectEqual(null, (try stats(&s, tank, "Shock Cannon", marauder)).damage_fixed);
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    try expectEqual(2, (try stats(&s, tank, "Shock Cannon", marauder)).damage_fixed);
    try expectEqual(1, (try stats(&s, tank, "Shock Cannon", burrowed)).damage_fixed);
}

test "Point Blank: in SIEGE MODE no Engaged enemy may be targeted, others may" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1200, 1000)} });
    const reader = s.reader();
    const carried = reader.loadout(tank);
    const cannon = carried.slotNamed("Shock Cannon").?;
    try expectEqual(null, try targeting.checkTarget(&reader, tank, 0, enemy, null));
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    const refused = try targeting.checkTarget(&s.reader(), tank, cannon, enemy, null);
    try expectEqual(.target_illegal, refused.?);
}

test "Grenades - Frag: the C-14 Rifle's S Dice is D6 against a target Within 8 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.unit(0, .marine, 1, &.{.grenades_frag});
    try s.place(marine, &.{at(1000, 1000)});
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1700, 1000)} });
    try expectEqual(.d6, (try stats(&s, marine, "C-14 Rifle", enemy)).surge_dice.?);
    try expect((try stats(&s, marine, "Strike", enemy)).surge_dice != .d6);
    try s.place(enemy, &.{at(2100, 1000)});
    try expectEqual(.d3, (try stats(&s, marine, "C-14 Rifle", enemy)).surge_dice.?);
    const raider = try s.put(0, .raynors_raider, .{ .at = &.{at(1500, 1000)} });
    try expectEqual(.d6, (try stats(&s, raider, "C-14 Rifle", enemy)).surge_dice.?);
}

fn attackWith(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: []const u8,
    target: engine.UnitId,
) !void {
    const reader = s.reader();
    const carried = reader.loadout(attacker);
    // Every die misses.
    try s.forceDice(&@as([16]engine.Event.DieFace, @splat(1)));
    const result = try s.command(reader.owner(attacker), .{ .ranged_attack = .{
        .unit = attacker,
        .weapon = carried.slotNamed(name).?,
        .target = target,
    } });
    try expect(result == .accepted);
}

test "Magrail Munitions: only the first Attack of the game with the Quad K12 gains PIERCE" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marauder = try s.put(0, .spec_ops_marauder, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .siege_tank, .{ .at = &.{at(1700, 1000)} });
    const pierce = keyword(try stats(&s, marauder, "Quad K12", enemy), .pierce).?.pierce;
    try expectEqual(.armoured, pierce.tag);
    try expectEqual(3, pierce.damage);
    try beginTurn(&s, marauder, .assault, null);
    try attackWith(&s, marauder, "Quad K12", enemy);
    const after = keyword(try stats(&s, marauder, "Quad K12", enemy), .pierce);
    try expect(after == null or after.?.pierce.damage != 3);
    // It lasts the whole game.
    try s.apply(.round_cleaned_up);
    const later = keyword(try stats(&s, marauder, "Quad K12", enemy), .pierce);
    try expect(later == null or later.?.pierce.damage != 3);
}

test "Optical Flare: DEBUFF Range (4) and no LONG RANGE until the End of the Round" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medic = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1800, 1000)} });
    const friend = try s.put(0, .marine, .{ .at = &.{at(1000, 1500)} });
    const printed = (try stats(&s, enemy, "C-14 Rifle", medic)).range.?;
    try beginTurn(&s, medic, .movement, null);
    const own = try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = friend }},
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, own.rejected);
    try expect(try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    }) == .accepted);
    // A DEBUFF, for whatever removes or hears of one.
    try expect(s.reader().findEffect(enemy, .optical_flare).?.kind == .weapon_debuff);
    const flared = try stats(&s, enemy, "C-14 Rifle", medic);
    try expectEqual(printed - 4, flared.range.?);
    try expect(flared.long_range_denied);
    // Shooting at the flared Unit loses nothing.
    const at_it = try stats(&s, friend, "C-14 Rifle", enemy);
    try expectEqual(printed, at_it.range.?);
    try expect(!at_it.long_range_denied);
}

test "Optical Flare reaches 12 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medic = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2500, 1000)} });
    try beginTurn(&s, medic, .movement, null);
    const far = try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    });
    try expectEqual(.target_out_of_range, far.rejected);
}

test "Target Lock: friendly Goliaths' Autocannons gain Surge Light, Armoured, D3+1" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 1000)} });
    const other = try s.put(0, .goliath, .{ .at = &.{at(1000, 1600)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    const bystander = try s.put(1, .zergling, .{ .at = &.{at(1800, 1600)} });
    try beginTurn(&s, goliath, .movement, null);
    try expect(try s.use(.{
        .unit = goliath,
        .ability = .target_lock,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    }) == .accepted);
    for ([_]engine.UnitId{ goliath, other }) |friend| {
        const locked = try stats(&s, friend, "Autocannon", enemy);
        try expectEqual(.d3_plus_1, locked.surge_dice.?);
        for ([_]data.CombatTag{ .light, .armoured }) |tag| {
            try expect(std.mem.findScalar(data.CombatTag, locked.surge_tags, tag) != null);
        }
    }
    try expect((try stats(&s, goliath, "Autocannon", bystander)).surge_dice != .d3_plus_1);
    const missiles = try stats(&s, goliath, "Hellfire Missiles", enemy);
    try expectEqual(.d3, missiles.surge_dice.?);
}

test "A-13 Flash Grenade Launcher: Optical Flare reaches 16 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medic = try s.unit(0, .medic, 1, &.{.a_13_flash_grenade_launcher});
    try s.place(medic, &.{at(1000, 1000)});
    // 15 inches between the Bases, then 17.
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2626, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(1000, 2826)} });
    try beginTurn(&s, medic, .movement, null);
    const refused = try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = far }},
        .payment = &.{0},
    });
    try expectEqual(.target_out_of_range, refused.rejected);
    try expect(try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    }) == .accepted);
}

fn critical(found: characteristics.WeaponStats) bool {
    return keyword(found, .critical_hit) != null;
}

test "Infantry Weapons: the first Ranged Weapon used gains CRITICAL HIT (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    try beginTurn(&s, marine, .assault, .engineering_bay);
    try expect(try s.use(.{
        .unit = marine,
        .ability = .infantry_weapons,
        .owner = .{ .card = 1 },
    }) == .accepted);
    try expect(critical(try stats(&s, marine, "C-14 Rifle", enemy)));
    try expect(!critical(try stats(&s, marine, "Strike", enemy)));
    try attackWith(&s, marine, "C-14 Rifle", enemy);
    try expect(!critical(try stats(&s, marine, "C-14 Rifle", enemy)));
}

test "Infantry Weapons needs a Biological Unit, Vehicle Weapons a Mechanical one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 1000)} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1600)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    try beginTurn(&s, goliath, .assault, .engineering_bay);
    try expectEqual(.target_illegal, (try s.use(.{
        .unit = goliath,
        .ability = .infantry_weapons,
        .owner = .{ .card = 1 },
    })).rejected);
    try beginTurn(&s, marine, .assault, .armory);
    try expectEqual(.target_illegal, (try s.use(.{
        .unit = marine,
        .ability = .vehicle_weapons,
        .owner = .{ .card = 1 },
    })).rejected);
    try beginTurn(&s, goliath, .assault, .armory);
    try expect(try s.use(.{
        .unit = goliath,
        .ability = .vehicle_weapons,
        .owner = .{ .card = 1 },
    }) == .accepted);
    try expect(critical(try stats(&s, goliath, "Autocannon", enemy)));
}

test "Let's Have a Blast: the first Ranged Weapon used gains ANTI-EVADE (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1700, 1000)} });
    try beginTurn(&s, marine, .assault, .barracks_tech_lab);
    try expect(try s.use(.{
        .unit = marine,
        .ability = .lets_have_a_blast,
        .owner = .{ .card = 1 },
    }) == .accepted);
    const rifle = try stats(&s, marine, "C-14 Rifle", enemy);
    try expectEqual(1, keyword(rifle, .anti_evade).?.anti_evade);
    try expectEqual(null, keyword(try stats(&s, marine, "Strike", enemy), .anti_evade));
}

test "Pound 'Em Flat: PRECISION (2) only for a Stationary Mechanical Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    try beginTurn(&s, goliath, .assault, .factory_tech_lab);
    try expectEqual(.not_eligible_now, (try s.use(.{
        .unit = goliath,
        .ability = .pound_em_flat,
        .owner = .{ .card = 1 },
    })).rejected);
    try s.apply(.{ .status_changed = .{ .unit = goliath, .status = .stationary, .on = true } });
    try expect(try s.use(.{
        .unit = goliath,
        .ability = .pound_em_flat,
        .owner = .{ .card = 1 },
    }) == .accepted);
    try expectEqual(2, precision(try stats(&s, goliath, "Autocannon", enemy)));
}

/// Marks `enemy` with player 0's Nova Covert Ops, used on `unit`'s Turn.
fn mark(s: *GameScenario, unit: engine.UnitId, enemy: engine.UnitId) !void {
    const player = s.reader().owner(unit);
    const cards = try s.arena.allocator().dupe(engine.CardState, &.{
        .{ .card = .{ .faction = .nova_covert_ops } },
    });
    try s.deal(player, cards);
    try s.phase(1, .movement);
    try openTurn(s, unit);
    const result = try s.command(player, .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = 0 },
        .ability = .mark_for_death,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{},
    } });
    try expect(result == .accepted);
}

fn marked(found: characteristics.WeaponStats) bool {
    return critical(found) and precision(found) == 1;
}

test "R-099 Mark for Death: the first weapon of each Attack against the marked Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // The AGG-12 is left to fire after the rifles, so the Attack goes on.
    const marine = try s.unit(0, .marine, 2, &.{.agg_12});
    try s.place(marine, &.{ at(1000, 1000), at(1000, 1150) });
    const other = try s.put(0, .marine, .{ .at = &.{at(1000, 1600)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    const bystander = try s.put(1, .marauder, .{ .at = &.{at(1700, 1600)} });
    try mark(&s, marine, enemy);
    try expect(marked(try stats(&s, marine, "C-14 Rifle", enemy)));
    try expect(marked(try stats(&s, marine, "Strike", enemy)));
    try expect(!critical(try stats(&s, marine, "C-14 Rifle", bystander)));
    try expect(!critical(try stats(&s, enemy, "Quad K12", marine)));
    try s.phase(1, .assault);
    try openTurn(&s, marine);
    try attackWith(&s, marine, "C-14 Rifle", enemy);
    try expect(!critical(try stats(&s, marine, "AGG-12", enemy)));
    // Another Unit's Attack has its own first weapon.
    try expect(marked(try stats(&s, other, "C-14 Rifle", enemy)));
    // And so has this Unit's next one.
    try s.apply(.phase_cleaned_up);
    try expect(marked(try stats(&s, marine, "Strike", enemy)));
}

test "Mark for Death on both sides: a marked Unit keeps its mark when it uses the other" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const mine = try s.unit(0, .marine, 2, &.{.agg_12});
    try s.place(mine, &.{ at(1000, 1000), at(1000, 1150) });
    const theirs = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    try mark(&s, mine, theirs);
    try mark(&s, theirs, mine);
    try s.phase(1, .assault);
    try openTurn(&s, mine);
    try attackWith(&s, mine, "C-14 Rifle", theirs);
    try expect(!critical(try stats(&s, mine, "AGG-12", theirs)));
    try expect(marked(try stats(&s, theirs, "Quad K12", mine)));
    // The last weapon ends the Activation, and the record with it.
    try attackWith(&s, mine, "AGG-12", theirs);
    try expect(s.unitOf(mine).activated_in == .assault);
    try expect(marked(try stats(&s, mine, "Strike", theirs)));
    try expect(marked(try stats(&s, theirs, "Quad K12", mine)));
}
