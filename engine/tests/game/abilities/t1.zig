//! Game tests: the abilities of batch T1.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    positions: []const Point,
    upgrades: []const data.UpgradeId,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), upgrades);
    try s.place(id, positions);
    return id;
}

/// Terran Armed Forces (1 CP) at index 0, then `tactical`.
fn deal(s: *GameScenario, player: engine.PlayerId, tactical: data.TacticalCardId) !void {
    s.state.public.players[player].cards = try s.arena.allocator().dupe(engine.CardState, &.{
        .{ .card = .{ .faction = .terran_armed_forces } },
        .{ .card = .{ .tactical = tactical } },
    });
}

fn movementTurn(s: *GameScenario, player: engine.PlayerId) !void {
    try s.phase(1, .movement);
    try s.decide(.{ .activation = .{ .player = player } });
}

fn use(
    unit: engine.UnitId,
    ability: data.AbilityId,
    targets: []const engine.Target,
) engine.Command {
    return .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .unit = unit },
        .ability = ability,
        .targets = targets,
        .payment = &.{0},
    } };
}

fn useCard(unit: engine.UnitId, card: engine.CardIndex, ability: data.AbilityId) engine.Command {
    return .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = card },
        .ability = ability,
        .targets = &.{},
        .payment = &.{},
    } };
}

fn damaged(s: *GameScenario, unit: engine.UnitId, amount: u16) !void {
    try s.apply(.{ .damage_added = .{ .unit = unit, .amount = amount, .non_lethal = true } });
}

fn damageOf(s: *GameScenario, unit: engine.UnitId) u16 {
    return s.state.public.findUnit(unit).?.damage;
}

test "Anti-Armour Missile: DEBUFF Armour (1) on one Enemy Unit within 12 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, &.{at(1000, 1000)}, &.{});
    const near = try put(&s, 1, .marauder, &.{at(2000, 1000)}, &.{});
    const far = try put(&s, 1, .marauder, &.{at(1000, 2600)}, &.{});
    try deal(&s, 0, .factory);
    try movementTurn(&s, 0);

    const missed = try s.command(0, use(raven, .anti_armour_missile, &.{.{ .unit = far }}));
    try expectEqual(.target_out_of_range, missed.rejected);
    const own = try s.command(0, use(raven, .anti_armour_missile, &.{.{ .unit = raven }}));
    try expectEqual(.target_illegal, own.rejected);

    const before = engine.characteristics.armour(&s.reader(), near);
    const hit = try s.command(0, use(raven, .anti_armour_missile, &.{.{ .unit = near }}));
    try expect(hit == .accepted);
    try expectEqual(before + 1, engine.characteristics.armour(&s.reader(), near));
}

test "Field Repair: the active Mechanical Unit resolves HEAL (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try put(&s, 0, .siege_tank, &.{at(1000, 1000)}, &.{});
    const marauder = try put(&s, 0, .marauder, &.{at(1000, 2000)}, &.{});
    try damaged(&s, tank, 3);
    try damaged(&s, marauder, 3);
    try deal(&s, 0, .factory);
    try movementTurn(&s, 0);

    const biological = try s.command(0, useCard(marauder, 1, .field_repair));
    try expectEqual(.target_illegal, biological.rejected);
    try expect((try s.command(0, useCard(tank, 1, .field_repair))) == .accepted);
    try expectEqual(1, damageOf(&s, tank));
}

test "Medpack: HEAL equal to the Medics within 4 inches of another friend" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // The third Medic is out of reach.
    const places: []const Point = &.{ at(1000, 1000), at(1000, 1150), at(1000, 300) };
    const medics = try put(&s, 0, .medic, places, &.{});
    const friend = try put(&s, 0, .marauder, &.{at(1450, 1000)}, &.{});
    try damaged(&s, friend, 4);
    try deal(&s, 0, .factory);
    try movementTurn(&s, 0);

    const self = try s.command(0, use(medics, .medpack, &.{.{ .unit = medics }}));
    try expectEqual(.target_illegal, self.rejected);
    const healed = try s.command(0, use(medics, .medpack, &.{.{ .unit = friend }}));
    try expect(healed == .accepted);
    try expectEqual(2, damageOf(&s, friend));
}

test "Stabilizer Medpacks: Medpack counts one more Medic" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medics = try put(&s, 0, .medic, &.{at(1000, 1000)}, &.{.stabilizer_medpacks});
    const friend = try put(&s, 0, .marauder, &.{at(1450, 1000)}, &.{});
    try damaged(&s, friend, 4);
    try deal(&s, 0, .factory);
    try movementTurn(&s, 0);

    const healed = try s.command(0, use(medics, .medpack, &.{.{ .unit = friend }}));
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
    const marines = try put(&s, 0, .marine, &.{at(1000, 1150)}, &.{});
    const friends = try put(&s, 1, .marauder, &.{at(1700, 1150)}, &.{});
    const medics = try put(&s, 1, .medic, &.{
        at(1900, 1100), at(1900, 1250),
    }, medic_upgrades);
    try damaged(&s, friends, 1);
    try deal(&s, 1, .factory);
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    // To hit, then Armour and Evade.
    try s.forceDice(&.{ 6, 6, 1, 1, 1, 1 });
    const fired = try s.command(0, .{ .ranged_attack = .{
        .unit = marines,
        .weapon = 0,
        .target = friends,
    } });
    try expect(fired == .accepted);
    const top = s.state.public.decisionTop().?;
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
    const marines = try put(&s, 1, .marine, &.{at(1000, 1000)}, &.{});
    try deal(&s, 1, .factory);
    try movementTurn(&s, 1);

    try expect((try s.command(1, useCard(marines, 0, .terran_tenacity))) == .accepted);
    try expectEqual(1, s.state.public.first_player);
    try expect(s.state.public.first_player_locked);
    try expect(s.state.public.players[1].cards[0].used_game);
}

test "Terran Tenacity: refused while the First Player Marker is locked" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 1, .marine, &.{at(1000, 1000)}, &.{});
    try deal(&s, 1, .factory);
    try movementTurn(&s, 1);
    try s.apply(.{ .first_player_set = .{ .player = 0, .locked = true } });

    const refused = try s.command(1, useCard(marines, 0, .terran_tenacity));
    try expectEqual(.not_eligible_now, refused.rejected);
}

test "Mode Transformation: gains SIEGE MODE and Size 3, later loses it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try put(&s, 0, .siege_tank, &.{at(1000, 1000)}, &.{.mode_transformation});
    try deal(&s, 0, .factory);
    try movementTurn(&s, 0);

    try expect((try s.command(0, use(tank, .mode_transformation, &.{}))) == .accepted);
    try expect(s.reader().hasStatus(tank, .siege_mode));
    try expectEqual(3, engine.characteristics.size(&s.reader(), tank));

    try s.apply(.round_cleaned_up);
    try s.phase(2, .movement);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect((try s.command(0, use(tank, .mode_transformation, &.{}))) == .accepted);
    try expect(!s.reader().hasStatus(tank, .siege_mode));
}

test "Super Stimpack: BUFF Speed (2) and PRECISION (2) on every weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try put(&s, 0, .nova_assault, &.{at(1000, 1000)}, &.{});
    try deal(&s, 0, .factory);
    try movementTurn(&s, 0);
    const before = engine.characteristics.speed(&s.reader(), nova).?;

    try expect((try s.command(0, use(nova, .super_stimpack, &.{}))) == .accepted);
    try expectEqual(before + 2, engine.characteristics.speed(&s.reader(), nova).?);
    const reader = s.reader();
    const carried = engine.loadout.loadout(reader.profile(nova), &.{}, 1);
    try expect(carried.count > 0);
    for (carried.slots()) |*slot| {
        const stats = try engine.characteristics.weapon(&reader, nova, slot, null);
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
    const carried = engine.loadout.loadout(reader.profile(marines), upgrades, 1);
    const held = &carried.weapons[slot];
    const stats = try engine.characteristics.weapon(&reader, marines, held, target);
    for (stats.keywords) |keyword| {
        if (keyword == .anti_evade) return keyword.anti_evade;
    }
    return 0;
}

test "Slugthrower: the C-14 Rifle gains ANTI-EVADE (1) against a target within 8 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, &.{at(1000, 1000)}, &.{.slugthrower});
    const plain = try put(&s, 0, .marine, &.{at(1000, 1200)}, &.{});
    const near = try put(&s, 1, .marauder, &.{at(1800, 1000)}, &.{});
    const far = try put(&s, 1, .marauder, &.{at(2400, 1000)}, &.{});
    try expectEqual(1, try antiEvadeOf(&s, marines, 0, near));
    try expectEqual(0, try antiEvadeOf(&s, marines, 0, far));
    // Strike is not the C-14 Rifle.
    try expectEqual(0, try antiEvadeOf(&s, marines, 1, near));
    try expectEqual(0, try antiEvadeOf(&s, plain, 0, near));
}

test "Suppression Shells: DEBUFF Speed (3) on an Enemy charging a friend within 8 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const charger = try put(&s, 0, .marauder, &.{at(3000, 1000)}, &.{});
    const charged = try put(&s, 1, .marine, &.{at(2000, 1000)}, &.{});
    const marauders = try put(&s, 1, .spec_ops_marauder, &.{at(1500, 1000)}, &.{});
    try deal(&s, 1, .factory);
    try s.phase(1, .assault);
    try s.apply(.{ .unit_activated = .{ .unit = charger } });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = charger, .stage = .in_action } });
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try engine.reactions.offer(&exec, .{
        .charge_declared = .{ .unit = charger, .targets = &.{charged} },
    });
    const before = engine.characteristics.speed(&s.reader(), charger).?;

    const answered = try s.command(1, .{ .react = .{
        .unit = marauders,
        .ability = .suppression_shells,
        .payment = &.{0},
    } });
    try expect(answered == .accepted);
    try expectEqual(before - 3, engine.characteristics.speed(&s.reader(), charger).?);
}

fn toughOf(s: *GameScenario, unit: engine.UnitId) u8 {
    var question: engine.characteristics.Question = .{ .target_keywords = .{
        .defender = unit,
        .attacker = null,
    } };
    engine.characteristics.ask(&s.reader(), unit, &question);
    return question.target_keywords.tough;
}

test "Heavy Plating: TOUGH (1), but not in SIEGE MODE" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try put(&s, 0, .siege_tank, &.{at(1000, 1000)}, &.{});
    try expectEqual(1, toughOf(&s, tank));
    try s.apply(.{ .status_changed = .{ .unit = tank, .status = .siege_mode, .on = true } });
    try expectEqual(0, toughOf(&s, tank));
}

test "Veteran of Tarsonis: Armour is 1 better within 3 inches of a Mission Marker" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const near = try put(&s, 0, .marauder, &.{at(1300, 1000)}, &.{.veteran_of_tarsonis});
    const far = try put(&s, 0, .marauder, &.{at(2400, 1000)}, &.{.veteran_of_tarsonis});
    const without = engine.characteristics.armour(&s.reader(), near);
    s.state.public.markers[0].position = at(1000, 1000);
    try expectEqual(without - 1, engine.characteristics.armour(&s.reader(), near));
    try expectEqual(without, engine.characteristics.armour(&s.reader(), far));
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
    const view = &s.state.public;
    for (try engine.query.usableAbilities(s.arena.allocator(), view, unit)) |option| {
        if (option.ability == .go_go_go) return true;
    }
    return false;
}

test "Go! Go! Go!: listed for a Biological Unit only" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, &.{at(1000, 1000)}, &.{});
    const raven = try put(&s, 0, .raven, &.{at(1000, 2000)}, &.{});
    try deal(&s, 0, .barracks);
    try movementTurn(&s, 0);
    try expect(try listsGoGoGo(&s, marines));
    try expect(!try listsGoGoGo(&s, raven));
}

test "Go! Go! Go!: the active Biological Unit performs a 2 inch Move action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, &.{at(1000, 1000)}, &.{});
    const raven = try put(&s, 0, .raven, &.{at(1000, 2000)}, &.{});
    _ = try put(&s, 1, .marauder, &.{at(3000, 1000)}, &.{});
    try deal(&s, 0, .barracks);
    try movementTurn(&s, 0);

    const machine = try s.command(0, moveAbility(raven, 1, at(1100, 2000)));
    try expectEqual(.target_illegal, machine.rejected);
    const nowhere = try s.command(0, moveAbility(marines, 1, null));
    try expectEqual(.end_illegal, nowhere.rejected);
    const far = try s.command(0, moveAbility(marines, 1, at(1201, 1000)));
    try expectEqual(.path_too_long, far.rejected);
    try expect(!s.state.public.players[0].cards[1].exhausted);

    const moved = try s.command(0, moveAbility(marines, 1, at(1200, 1000)));
    try expect(moved == .accepted);
    try expectEqual(at(1200, 1000), s.state.public.findUnit(marines).?.models[0].position);
    try expectEqual(null, s.state.public.findUnit(marines).?.activated_in);
}
