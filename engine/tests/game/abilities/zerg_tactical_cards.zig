//! Game tests: the abilities of `abilities/zerg/tactical_cards.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const ravager_radius = engine.geometry.baseRadiusFromMillimetres(50);
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const zerg_support = @import("zerg_support.zig");
const Attacked = zerg_support.Attacked;
const beginBileTurn = zerg_support.beginBileTurn;
const beginClawsTurn = zerg_support.beginClawsTurn;
const beginCocoonTurn = zerg_support.beginCocoonTurn;
const beginKitTurn = zerg_support.beginKitTurn;
const beginSpeedTurn = zerg_support.beginSpeedTurn;
const beside = zerg_support.beside;
const burrowed = zerg_support.burrowed;
const charging = zerg_support.charging;
const declare = zerg_support.declare;
const distance = zerg_support.distance;
const expectAccepted = zerg_support.expectAccepted;
const keyword = zerg_support.keyword;
const listed = zerg_support.listed;
const morph = zerg_support.morph;
const morph_cocoon = zerg_support.morph_cocoon;
const open_ground = zerg_support.open_ground;
const radius = zerg_support.radius;
const refusedBy = zerg_support.refusedBy;
const roach_radius = zerg_support.roach_radius;
const setToken = zerg_support.setToken;
const speed_chamber = zerg_support.speed_chamber;
const statsOf = zerg_support.statsOf;
const statuses = zerg_support.statuses;
const swarm = zerg_support.swarm;
const thinned = zerg_support.thinned;
const useOwn = zerg_support.useOwn;

const lair = 1;
const pool = 2;
const den = 3;
const claws_chamber = 5;
const mound = 1;
const bile_cocoon = 2;

/// What the Roach takes from two hits that it fails to save, answering no window.
fn unreducedDamage() !u16 {
    var a = try Attacked.init(.assault, .roach, &.{}, .marine);
    defer a.s.deinit();
    try a.hold(claws_chamber);
    try a.forceHits(2);
    _ = try a.attack(0);
    while (a.window() != null) _ = try a.decline();
    return a.damage();
}

/// The Unit with the highest id, the one last brought into the game.
fn newest(s: *GameScenario) *const engine.Unit {
    const units = s.view().units;
    return &units[units.len - 1];
}

fn detected(s: *GameScenario, unit: engine.UnitId) bool {
    var question: engine.rules.question.Question = .{ .detection = .{ .unit = unit } };
    engine.rules.ask.ask(&s.reader(), unit, &question);
    return question.detection.detected;
}

test "Predation: the active Unit's Close Combat Weapons gain INSTANT" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    try beginClawsTurn(&s, .combat, 0);
    try expectEqual(null, keyword(try statsOf(&s, roach, .combat, enemy), .instant));

    try expect((try s.use(.{
        .unit = roach,
        .owner = .{ .card = lair },
        .ability = .predation,
    })) == .accepted);
    try expectEqual(0, keyword(try statsOf(&s, roach, .combat, enemy), .instant));
    try expectEqual(null, keyword(try statsOf(&s, roach, .assault, enemy), .instant));
}

test "Feral Rage: the first Close Combat Weapon used gains PRECISION (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    try beginClawsTurn(&s, .combat, 0);

    try expect((try s.use(.{
        .unit = roach,
        .owner = .{ .card = pool },
        .ability = .feral_rage,
    })) == .accepted);
    const claws = try statsOf(&s, roach, .combat, enemy);
    try expectEqual(2, keyword(claws, .precision));
    try expectEqual(1, claws.spends.len);
    try expectEqual(null, keyword(try statsOf(&s, roach, .assault, enemy), .precision));
}

test "Missile Attacks: the first Ranged Weapon used gains PRECISION (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1600, 1000)} });
    try beginClawsTurn(&s, .assault, 0);

    try expect((try s.use(.{
        .unit = roach,
        .owner = .{ .card = den },
        .ability = .missile_attacks,
    })) == .accepted);
    const spines = try statsOf(&s, roach, .assault, enemy);
    try expectEqual(1, keyword(spines, .precision));
    try expectEqual(1, spines.spends.len);
    try expectEqual(null, keyword(try statsOf(&s, roach, .combat, enemy), .precision));
}

test "Carapace: TOUGH (1) for this Armour Roll, for the Unit rolling" {
    const unreduced = try unreducedDamage();
    var a = try Attacked.init(.assault, .roach, &.{}, .marine);
    defer a.s.deinit();
    try a.hold(claws_chamber);
    try a.forceHits(2);
    _ = try a.attack(0);
    try expectEqual(.armour_roll, std.meta.activeTag(a.window().?.trigger));
    // R-131: "That Unit gains".
    const other = try a.react(3, .carapace, &.{});
    try expectEqual(.not_eligible_now, other.rejected);

    try expect((try a.react(Attacked.victim, .carapace, &.{})) == .accepted);
    while (a.window() != null) _ = try a.decline();
    try expect(unreduced > 0);
    try expect(a.damage() < unreduced);
}

test "Ravager Morph: a Roach Unit gives up one Model for a Ravager in contact with it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try s.put(0, .roach, .{ .at = &.{ at(2000, 1500), at(2000, 1630) } });
    try beginCocoonTurn(&s);
    try expect(try listed(&s, roaches));
    try expectAccepted(try morph(&s, roaches, 1, beside));
    const view = s.view();
    try expectEqual(1, view.findUnit(roaches).?.models.len);
    const ravager = newest(&s);
    try expectEqual(data.UnitProfileId.ravager, ravager.profile);
    try expectEqual(0, ravager.owner);
    try expectEqual(1, ravager.models.len);
    try expectEqual(beside, ravager.models[0].position);
    // FAQ: the Supply the Roaches lose scores.
    try expectEqual(1, view.players[0].supply_lost_round);
    try expect(view.players[0].cards[morph_cocoon].exhausted);
}

test "Ravager Morph is Once per Game" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try s.put(0, .roach, .{
        .at = &.{ at(2000, 1500), at(2000, 1630), at(2000, 1760) },
    });
    try beginCocoonTurn(&s);
    try expectAccepted(try morph(&s, roaches, 2, beside));
    try s.apply(.round_cleaned_up);
    try s.phase(2, .movement);
    s.clearPending();
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect(!try listed(&s, roaches));
    const again = try morph(&s, roaches, 1, at(2000 + roach_radius + ravager_radius, 1500));
    try expectEqual(.ability_used_up, again.rejected);
}

test "Ravager Morph refused for what it names leaves the card Ready and the Roaches whole" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try s.put(0, .roach, .{ .at = &.{ at(2000, 1500), at(2000, 1630) } });
    const others = try s.put(0, .roach, .{ .at = &.{at(1000, 500)} });
    try beginCocoonTurn(&s);
    const model: engine.Target = .{ .model = .{ .unit = roaches, .model = 1 } };
    const elsewhere: engine.Target = .{ .model = .{ .unit = others, .model = 0 } };
    const Case = struct {
        targets: []const engine.Target,
        path: ?engine.LeaderPath,
        refused: engine.Rejection,
    };
    const far = at(std.math.maxInt(i32), std.math.minInt(i32));
    const cases = [_]Case{
        .{ .targets = &.{}, .path = .{ .to = beside }, .refused = .target_illegal },
        .{ .targets = &.{elsewhere}, .path = .{ .to = beside }, .refused = .target_illegal },
        .{ .targets = &.{ model, model }, .path = .{ .to = beside }, .refused = .target_illegal },
        .{ .targets = &.{model}, .path = null, .refused = .target_illegal },
        // Not in contact, and a point no distance can be measured to.
        .{ .targets = &.{model}, .path = .{ .to = at(500, 2500) }, .refused = .end_illegal },
        .{ .targets = &.{model}, .path = .{ .to = far }, .refused = .end_illegal },
    };
    for (cases) |case| {
        const result = try s.command(0, .{ .use_ability = .{
            .unit = roaches,
            .owner = .{ .card = morph_cocoon },
            .ability = .ravager_morph,
            .targets = case.targets,
            .path = case.path,
            .payment = &.{},
        } });
        try expectEqual(case.refused, result.rejected);
    }
    try expectEqual(2, s.unitOf(roaches).models.len);
    try expect(!s.view().players[0].cards[morph_cocoon].exhausted);
}

test "Ravager Morph keeps more than 1 inch from any Enemy Unit, on the ground or Flying" {
    const Enemy = struct { profile: data.UnitProfileId, base_mm: u8 };
    const enemies = [_]Enemy{
        .{ .profile = .marine, .base_mm = 32 },
        .{ .profile = .raven, .base_mm = 40 },
    };
    for (enemies) |enemy| {
        const enemy_radius = engine.geometry.baseRadiusFromMillimetres(enemy.base_mm);
        // Left of where the Ravager is set, 1" from its Base, then 1/100 inch more.
        const touching_x = beside.x - ravager_radius - enemy_radius;
        for ([_]i32{ 100, 101 }) |gap| {
            var s = GameScenario.init(open_ground);
            defer s.deinit();
            const roaches = try s.put(0, .roach, .{ .at = &.{ at(2000, 1500), at(2000, 1630) } });
            _ = try s.put(1, enemy.profile, .{ .at = &.{at(touching_x - gap, 1500)} });
            try beginCocoonTurn(&s);
            const result = try morph(&s, roaches, 1, beside);
            if (gap == 100) {
                try expectEqual(.end_illegal, result.rejected);
            } else try expectAccepted(result);
        }
    }
}

test "Ravager Morph is not offered without the Available Supply for the Ravager" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try s.put(0, .roach, .{ .at = &.{ at(2000, 1500), at(2000, 1630) } });
    // Fire in the Sky's 5 Supply, all taken: the Roaches 1, two Units of seven Marines 4.
    try s.apply(.{ .mission_set = .fire_in_the_sky });
    var column: [7]Point = undefined;
    for (&column, 0..) |*point, index| point.* = at(500, 500 + 150 * @as(i32, @intCast(index)));
    _ = try s.put(0, .marine, .{ .at = &column });
    for (&column) |*point| point.x += 300;
    _ = try s.put(0, .marine, .{ .at = &column });
    try beginCocoonTurn(&s);
    try expect(!try listed(&s, roaches));
    const refused = try morph(&s, roaches, 1, beside);
    try expectEqual(.not_enough_supply, refused.rejected);
}

test "Ravager Morph of a last Roach ends that Unit's Activation and brings in the Ravager" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(2000, 1500)} });
    try beginCocoonTurn(&s);
    try expectAccepted(try morph(&s, roach, 0, beside));
    try expectEqual(0, s.unitOf(roach).models.len);
    try expectEqual(data.UnitProfileId.ravager, newest(&s).profile);
    // The opponent's turn: no Unit Turn is left open for a Unit with no Models.
    try expectEqual(1, s.view().decisionTop().?.activation.player);
}

test "R-103 Pneumatized Carapace adds a die to Metabolic Boost's two" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const charge = try charging(&s, .zergling);
    try useOwn(&s, charge.charger, .metabolic_boost);
    try declare(&s, charge, &.{ 1, 2 });
    try s.forceDice(&.{6});
    const reacted = try s.command(0, .{ .react = .{
        .unit = charge.charger,
        .ability = .pneumatized_carapace,
    } });
    try std.testing.expectEqualStrings("accepted", @tagName(reacted));
    try expectEqual(1000, distance(&s));
}

test "Extended Claws is refused for a Unit without IMPACT" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try s.put(0, .bile_launcher, .{ .at = &.{at(1000, 1000)} });
    try beginSpeedTurn(&s, .assault);
    const refused = try s.use(.{
        .unit = launcher,
        .owner = .{ .card = speed_chamber },
        .ability = .extended_claws,
    });
    try expectEqual(.target_illegal, refused.rejected);
}

test "Oversight Mode: its Faction Indicator is a marker, which a Model may end on" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    _ = try setToken(&s, .faction_indicator, .oversight_mode, 0, null, at(1500, 1000));
    // A token a Model may not end on, for comparison.
    _ = try setToken(&s, .creep_tumor, .spawn_creep_tumor, 0, null, at(1000, 1500));
    try beginBileTurn(&s, .assault, 0);
    const owner: engine.AbilityOwner = .{ .unit = kerrigan };
    const blocked = try s.use(.{
        .unit = kerrigan,
        .owner = owner,
        .ability = .leaping_strike,
        .payment = if (owner == .unit) &.{swarm} else &.{},
        .path = .{ .to = at(1000, 1500) },
    });
    try expectEqual(.end_illegal, blocked.rejected);
    const onto = try s.use(.{
        .unit = kerrigan,
        .owner = owner,
        .ability = .leaping_strike,
        .payment = if (owner == .unit) &.{swarm} else &.{},
        .path = .{ .to = at(1500, 1000) },
    });
    try expect(onto == .accepted);
}

test "Oversight Mode: an enemy within 6 inches of the indicator is detected" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.writtenAbilities();
    const near = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    _ = try setToken(&s, .faction_indicator, .oversight_mode, 0, null, at(2300, 1000));
    try expect(detected(&s, near));
    try expect(!detected(&s, far));
}

test "Tunnel Network: the Unit returns to Reserves instead of acting" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try beginBileTurn(&s, .movement, 0);
    const used = try s.use(.{
        .unit = roach,
        .owner = .{ .card = mound },
        .ability = .tunnel_network,
    });
    try expect(used == .accepted);
    try expect(!s.unitOf(roach).onBattlefield());
}

test "Poisonous Essence: Engaged Biological enemies suffer 2 at the End of Assault" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const engaged = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    const apart = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try beginBileTurn(&s, .movement, 0);
    const used = try s.use(.{
        .unit = roach,
        .owner = .{ .card = mound },
        .ability = .poisonous_essence,
    });
    try expect(used == .accepted);
    try s.apply(.{ .phase_started = .{ .round = 1, .phase = .assault } });
    try s.notify(.{ .phase_ending = .{ .round = 1, .phase = .assault } });
    try expectEqual(2, s.unitOf(engaged).damage);
    try expectEqual(0, s.unitOf(apart).damage);
}

test "Spawn Larva: a non-Unique Size 1 Unit resolves RESPAWN (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const lings = try thinned(&s, .zergling, 6, &.{ at(1000, 1000), at(1000, 1100) });
    const roach = try thinned(&s, .roach, 3, &.{at(2000, 1000)});
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2500)} });
    try beginBileTurn(&s, .movement, 0);
    const big = try s.use(.{
        .unit = roach,
        .owner = .{ .card = bile_cocoon },
        .ability = .spawn_larva,
    });
    try expectEqual(.target_illegal, big.rejected);
    const used = try s.use(.{
        .unit = lings,
        .owner = .{ .card = bile_cocoon },
        .ability = .spawn_larva,
    });
    try expect(used == .accepted);
    try expectEqual(4, s.unitOf(lings).models.len);
}

test "Lie in Wait: the active, Unengaged Ground Unit gains the Burrowed Status" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    try expectEqual(null, try refusedBy(&s, .{
        .unit = roach,
        .owner = .{ .card = 2 },
        .ability = .lie_in_wait,
    }));
    try expect(statuses(&s, roach).burrowed);
}

test "Lie in Wait: refused for an Engaged Unit and for a Flying one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1000 + radius(.roach) + radius(.marine), 1000)} });
    const flyer = try s.put(0, .raven, .{ .at = &.{at(2000, 2000)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    const engaged = try refusedBy(&s, .{
        .unit = roach,
        .owner = .{ .card = 2 },
        .ability = .lie_in_wait,
    });
    try expectEqual(.unit_engaged, engaged);
    const flying = try refusedBy(&s, .{
        .unit = flyer,
        .owner = .{ .card = 2 },
        .ability = .lie_in_wait,
    });
    try expectEqual(.target_illegal, flying);
}

test "R-111 Lie in Wait is refused for a Biological Structure" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try s.put(0, .bile_launcher, .{ .at = &.{at(1000, 1000)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    const refused = try refusedBy(&s, .{
        .unit = launcher,
        .owner = .{ .card = 2 },
        .ability = .lie_in_wait,
    });
    try expectEqual(.target_illegal, refused);
}

test "Nasty Surprise: the active Ground Unit loses the Burrowed Status, even Engaged" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1000 + radius(.roach) + radius(.marine), 1000)} });
    try burrowed(&s, roach);
    try beginKitTurn(&s, .assault, .roach_warren);
    try expectEqual(null, try refusedBy(&s, .{
        .unit = roach,
        .owner = .{ .card = 1 },
        .ability = .nasty_surprise,
    }));
    try expect(!statuses(&s, roach).burrowed);
    try expect(!statuses(&s, roach).hidden);
}
