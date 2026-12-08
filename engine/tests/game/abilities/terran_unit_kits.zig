//! Game tests: the abilities of `abilities/terran/unit_kits.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Terran Armed Forces (1 CP) at index 0, then `tactical`.
fn seat(s: *GameScenario, player: engine.PlayerId, tactical: data.TacticalCardId) !void {
    try s.deal(player, &.{
        .{ .card = .{ .faction = .terran_armed_forces } },
        .{ .card = .{ .tactical = tactical } },
    });
}

fn movementTurn(s: *GameScenario, player: engine.PlayerId) !void {
    try s.activation(.movement, player);
}

fn damaged(s: *GameScenario, unit: engine.UnitId, amount: u16) !void {
    try s.apply(.{ .damage_added = .{ .unit = unit, .amount = amount, .non_lethal = true } });
}

fn damageOf(s: *GameScenario, unit: engine.UnitId) u16 {
    return s.unitOf(unit).damage;
}

test "Anti-Armour Missile: DEBUFF Armour (1) on one Enemy Unit within 12 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 1000)} });
    const near = try s.put(1, .marauder, .{ .at = &.{at(2000, 1000)} });
    const far = try s.put(1, .marauder, .{ .at = &.{at(1000, 2600)} });
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);

    const missed = try s.use(.{
        .unit = raven,
        .ability = .anti_armour_missile,
        .targets = &.{.{ .unit = far }},
        .payment = &.{0},
    });
    try expectEqual(.target_out_of_range, missed.rejected);
    const own = try s.use(.{
        .unit = raven,
        .ability = .anti_armour_missile,
        .targets = &.{.{ .unit = raven }},
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, own.rejected);

    const before = engine.rules.characteristics.armour(&s.reader(), near);
    const hit = try s.use(.{
        .unit = raven,
        .ability = .anti_armour_missile,
        .targets = &.{.{ .unit = near }},
        .payment = &.{0},
    });
    try expect(hit == .accepted);
    try expectEqual(before + 1, engine.rules.characteristics.armour(&s.reader(), near));
}

test "Field Repair: the active Mechanical Unit resolves HEAL (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const marauder = try s.put(0, .marauder, .{ .at = &.{at(1000, 2000)} });
    try damaged(&s, tank, 3);
    try damaged(&s, marauder, 3);
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);

    const biological = try s.use(.{
        .unit = marauder,
        .ability = .field_repair,
        .owner = .{ .card = 1 },
    });
    try expectEqual(.target_illegal, biological.rejected);
    try expect((try s.use(.{
        .unit = tank,
        .ability = .field_repair,
        .owner = .{ .card = 1 },
    })) == .accepted);
    try expectEqual(1, damageOf(&s, tank));
}

test "Medpack: HEAL equal to the Medics within 4 inches of another friend" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // The third Medic is out of reach.
    const places: []const Point = &.{ at(1000, 1000), at(1000, 1150), at(1000, 300) };
    const medics = try s.put(0, .medic, .{ .at = places });
    const friend = try s.put(0, .marauder, .{ .at = &.{at(1450, 1000)} });
    try damaged(&s, friend, 4);
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);

    const self = try s.use(.{
        .unit = medics,
        .ability = .medpack,
        .targets = &.{.{ .unit = medics }},
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, self.rejected);
    const healed = try s.use(.{
        .unit = medics,
        .ability = .medpack,
        .targets = &.{.{ .unit = friend }},
        .payment = &.{0},
    });
    try expect(healed == .accepted);
    try expectEqual(2, damageOf(&s, friend));
}

test "Stabilizer Medpacks: Medpack counts one more Medic" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medics = try s.put(0, .medic, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.stabilizer_medpacks},
    });
    const friend = try s.put(0, .marauder, .{ .at = &.{at(1450, 1000)} });
    try damaged(&s, friend, 4);
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);

    const healed = try s.use(.{
        .unit = medics,
        .ability = .medpack,
        .targets = &.{.{ .unit = friend }},
        .payment = &.{0},
    });
    try expect(healed == .accepted);
    try expectEqual(2, damageOf(&s, friend));
}

const Shot = struct {
    /// Total Damage on the Marauders after the attack.
    damage: u16,
    /// Whether a `damage_total` window opened.
    offered: bool,
};

/// A Marine's two shots, both getting through, at a Marauder that already carries 1 Damage.
fn shoot(
    map: engine.Battlefield,
    medic_upgrades: []const data.UpgradeId,
    react: bool,
) !Shot {
    var s = GameScenario.init(map);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1150)} });
    const friends = try s.put(1, .marauder, .{ .at = &.{at(1700, 1150)} });
    const medics = try s.put(1, .medic, .{ .at = &.{
        at(1900, 1100), at(1900, 1250),
    }, .upgrades = medic_upgrades });
    try damaged(&s, friends, 1);
    try seat(&s, 1, .factory);
    try s.activation(.assault, 0);
    // To hit, then Armour and Evade.
    try s.forceDice(&.{ 6, 6, 1, 1, 1, 1 });
    const fired = try s.command(0, .{ .ranged_attack = .{
        .unit = marines,
        .weapon = 0,
        .target = friends,
    } });
    try expect(fired == .accepted);
    const top = s.view().decisionTop().?;
    const offered = top == .reaction_window;
    if (offered and react) {
        const answered = try s.command(1, .{ .react = .{
            .unit = medics,
            .ability = .life_support,
            .payment = &.{0},
        } });
        try expect(answered == .accepted);
    } else if (offered) {
        try expect((try s.command(1, .decline_reaction)) == .accepted);
    }
    return .{ .damage = damageOf(&s, friends), .offered = offered };
}

test "Life Support: 1 less Total Damage per Medic within 4 inches, old Damage included (FAQ)" {
    const declined = try shoot(open_ground, &.{}, false);
    try expect(declined.offered);
    try expectEqual(3, declined.damage);
    const supported = try shoot(open_ground, &.{}, true);
    try expectEqual(1, supported.damage);
    const stabilized = try shoot(open_ground, &.{.stabilizer_medpacks}, true);
    try expectEqual(0, stabilized.damage);
}

test "R-128 Life Support needs Line of Sight to the damaged friend" {
    // Between the Marauder and the Medics.
    const wall: []const Point = &.{ at(1790, 800), at(1810, 800), at(1810, 1500), at(1790, 1500) };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    const unseen = try shoot(map, &.{}, true);
    try expect(!unseen.offered);
    try expectEqual(3, unseen.damage);
}

test "Terran Tenacity: claims the First Player Marker and locks it, once per Game" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(1, .marine, .{ .at = &.{at(1000, 1000)} });
    try seat(&s, 1, .factory);
    try movementTurn(&s, 1);

    try expect((try s.use(.{
        .unit = marines,
        .ability = .terran_tenacity,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expectEqual(1, s.view().first_player);
    try expect(s.view().first_player_locked);
    try expect(s.view().players[1].cards[0].used_game);
}

test "Terran Tenacity: refused while the First Player Marker is locked" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(1, .marine, .{ .at = &.{at(1000, 1000)} });
    try seat(&s, 1, .factory);
    try movementTurn(&s, 1);
    try s.apply(.{ .first_player_set = .{ .player = 0, .locked = true } });

    const refused = try s.use(.{
        .unit = marines,
        .ability = .terran_tenacity,
        .owner = .{ .card = 0 },
    });
    try expectEqual(.not_eligible_now, refused.rejected);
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

test "Super Stimpack: BUFF Speed (2) and PRECISION (2) on every weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try s.put(0, .nova_assault, .{ .at = &.{at(1000, 1000)} });
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);
    const before = engine.rules.characteristics.speed(&s.reader(), nova).?;

    try expect((try s.use(.{
        .unit = nova,
        .ability = .super_stimpack,
        .payment = &.{0},
    })) == .accepted);
    try expectEqual(before + 2, engine.rules.characteristics.speed(&s.reader(), nova).?);
    const reader = s.reader();
    const carried = engine.rules.loadout.loadout(reader.profile(nova), &.{}, 1);
    try expect(carried.count > 0);
    for (carried.slots()) |*slot| {
        const stats = try engine.rules.characteristics.weapon(&reader, nova, slot, null);
        try expectEqual(2, precisionOf(stats.keywords));
    }
}

fn precisionOf(keywords: anytype) u8 {
    for (keywords) |keyword| {
        if (keyword == .precision) return keyword.precision;
    }
    return 0;
}

fn antiEvadeOf(s: *GameScenario, marines: engine.UnitId, slot: u8, target: engine.UnitId) !u8 {
    const reader = s.reader();
    const upgrades = reader.unit(marines).upgrades;
    const carried = engine.rules.loadout.loadout(reader.profile(marines), upgrades, 1);
    const held = &carried.weapons[slot];
    const stats = try engine.rules.characteristics.weapon(&reader, marines, held, target);
    for (stats.keywords) |keyword| {
        if (keyword == .anti_evade) return keyword.anti_evade;
    }
    return 0;
}

test "Slugthrower: the C-14 Rifle gains ANTI-EVADE (1) against a target within 8 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.slugthrower},
    });
    const plain = try s.put(0, .marine, .{ .at = &.{at(1000, 1200)} });
    const near = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    const far = try s.put(1, .marauder, .{ .at = &.{at(2400, 1000)} });
    try expectEqual(1, try antiEvadeOf(&s, marines, 0, near));
    try expectEqual(0, try antiEvadeOf(&s, marines, 0, far));
    // Strike is not the C-14 Rifle.
    try expectEqual(0, try antiEvadeOf(&s, marines, 1, near));
    try expectEqual(0, try antiEvadeOf(&s, plain, 0, near));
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

fn toughOf(s: *GameScenario, unit: engine.UnitId) u8 {
    var question: engine.rules.question.Question = .{ .target_keywords = .{
        .defender = unit,
        .attacker = null,
    } };
    engine.rules.ask.ask(&s.reader(), unit, &question);
    return question.target_keywords.tough;
}

test "Heavy Plating: TOUGH (1), but not in SIEGE MODE" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    try expectEqual(1, toughOf(&s, tank));
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    try expectEqual(0, toughOf(&s, tank));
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

fn moveAbility(
    unit: engine.UnitId,
    card: engine.CardIndex,
    to: ?Point,
) engine.Command {
    return .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = card },
        .ability = .go_go_go,
        .targets = &.{},
        .payment = &.{},
        .path = if (to) |end| .{ .to = end } else null,
    } };
}

fn listsGoGoGo(s: *GameScenario, unit: engine.UnitId) !bool {
    const view = s.view();
    for (try engine.query.usableAbilities(s.arena.allocator(), view, unit)) |option| {
        if (option.ability == .go_go_go) return true;
    }
    return false;
}

test "Go! Go! Go!: listed for a Biological Unit only" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 2000)} });
    try seat(&s, 0, .barracks);
    try movementTurn(&s, 0);
    try expect(try listsGoGoGo(&s, marines));
    try expect(!try listsGoGoGo(&s, raven));
}

test "Go! Go! Go!: the active Biological Unit performs a 2 inch Move action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 2000)} });
    _ = try s.put(1, .marauder, .{ .at = &.{at(3000, 1000)} });
    try seat(&s, 0, .barracks);
    try movementTurn(&s, 0);

    const machine = try s.command(0, moveAbility(raven, 1, at(1100, 2000)));
    try expectEqual(.target_illegal, machine.rejected);
    const nowhere = try s.command(0, moveAbility(marines, 1, null));
    try expectEqual(.end_illegal, nowhere.rejected);
    const far = try s.command(0, moveAbility(marines, 1, at(1201, 1000)));
    try expectEqual(.path_too_long, far.rejected);
    try expect(!s.view().players[0].cards[1].exhausted);

    const moved = try s.command(0, moveAbility(marines, 1, at(1200, 1000)));
    try expect(moved == .accepted);
    try expectEqual(at(1200, 1000), s.unitOf(marines).models[0].position);
    try expectEqual(null, s.unitOf(marines).activated_in);
}
