//! Game tests: the abilities of `abilities/zerg/stukov.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Question = engine.rules.question.Question;
const support = @import("terran_support.zig");
const zerg_support = @import("zerg_support.zig");

const payer: engine.CardState = .{ .card = .{ .faction = .zerg_swarm } };
const stukovs: engine.CardState = .{ .card = .{ .faction = .stukovs_forces } };
const infested_barracks: engine.CardState = .{ .card = .{ .tactical = .infested_barracks } };
const hive: engine.CardState = .{ .card = .{ .tactical = .hive } };
const command_center: engine.CardState = .{ .card = .{ .tactical = .infested_command_center } };

fn infested(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = .infestation, .on = true } });
}

fn hasInfestation(s: *GameScenario, unit: engine.UnitId) bool {
    return s.unitOf(unit).statuses.infestation;
}

/// Stukov at (1000, 1000), an enemy Marine `gap` away from his Base, Stukov's turn in `phase`.
fn duel(s: *GameScenario, gap: i32, phase: engine.Phase, upgrades: []const data.UpgradeId) !Duel {
    const stukov = try s.put(0, .stukov, .{ .at = &.{at(1000, 1000)}, .upgrades = upgrades });
    const x = 1000 + gap + support.radius + support.radius;
    const marine = try s.put(1, .marine, .{ .at = &.{
        at(x, 1000), at(x, 1200), at(x, 1400), at(x, 1600),
    } });
    try s.deal(0, &.{ payer, stukovs, infested_barracks, hive, command_center });
    try s.deal(1, &.{});
    try support.beginHeroTurn(s, stukov, phase);
    return .{ .stukov = stukov, .marine = marine };
}

const data = @import("data");
const Duel = struct { stukov: engine.UnitId, marine: engine.UnitId };

test "Spread Infestation: the enemy Unit within 8 inches gains INFESTATION" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const d = try duel(&s, 700, .movement, &.{});
    try support.accept(&s, .{
        .unit = d.stukov,
        .ability = .spread_infestation,
        .targets = &.{.{ .unit = d.marine }},
        .payment = &.{0},
    });
    try expect(hasInfestation(&s, d.marine));
}

test "Spread Infestation: out of range 9 inches" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const d = try duel(&s, 900, .movement, &.{});
    try expectEqual(.target_out_of_range, try support.refusal(&s, .{
        .unit = d.stukov,
        .ability = .spread_infestation,
        .targets = &.{.{ .unit = d.marine }},
        .payment = &.{0},
    }));
    try expect(!hasInfestation(&s, d.marine));
}

test "Admiral of the Infested: the enemy counts as Activated and loses INFESTATION" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const d = try duel(&s, 700, .movement, &.{});
    const friend = try s.put(0, .infested_marine, .{ .at = &.{at(1000, 1800)} });
    try s.apply(.{ .unit_activated = .{ .unit = friend } });
    try infested(&s, d.marine);
    try support.accept(&s, .{
        .unit = d.stukov,
        .ability = .admiral_of_the_infested,
        .targets = &.{ .{ .unit = d.marine }, .{ .unit = friend } },
        .payment = &.{0},
    });
    try expect(!hasInfestation(&s, d.marine));
    try expect(s.reader().activatedThisPhase(d.marine));
    try expect(s.unitOf(friend).activated_in == null);
}

test "Admiral of the Infested: needs an infested enemy" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const d = try duel(&s, 700, .movement, &.{});
    try expectEqual(.target_illegal, try support.refusal(&s, .{
        .unit = d.stukov,
        .ability = .admiral_of_the_infested,
        .targets = &.{.{ .unit = d.marine }},
        .payment = &.{0},
    }));
}

test "Bio-Kill Switch: every infested enemy suffers Damage (2) and loses INFESTATION" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const d = try duel(&s, 700, .assault, &.{.bio_kill_switch});
    const near = try s.put(1, .marauder, .{ .at = &.{at(2500, 2500)} });
    const far = try s.put(1, .marauder, .{ .at = &.{at(4500, 3000)} });
    try infested(&s, near);
    try infested(&s, far);
    try support.accept(&s, .{ .unit = d.stukov, .ability = .bio_kill_switch });
    try expectEqual(2, support.damageOf(&s, near));
    try expectEqual(2, support.damageOf(&s, far));
    try expectEqual(0, support.damageOf(&s, d.marine));
    try expect(!hasInfestation(&s, near));
    try expect(!hasInfestation(&s, far));
}

test "Plague Warden: an infested enemy within 6 inches counts 1 less Supply" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const d = try duel(&s, 500, .movement, &.{.plague_warden});
    const far = try s.put(1, .marine, .{ .at = &.{
        at(4000, 3000), at(4000, 3200), at(4000, 3400), at(4000, 3100),
    } });
    try infested(&s, far);
    try expectEqual(1, objectiveSupply(&s, d.marine));
    try infested(&s, d.marine);
    try expectEqual(0, objectiveSupply(&s, d.marine));
    try expectEqual(1, objectiveSupply(&s, far));
}

fn objectiveSupply(s: *GameScenario, unit: engine.UnitId) i16 {
    const reader = s.reader();
    const base: i16 = reader.currentSupply(unit);
    var question: Question = .{ .objective_supply = .{ .unit = unit, .bonus = base } };
    engine.rules.ask.ask(&reader, unit, &question);
    return @max(question.objective_supply.bonus, 0);
}

test "Corrode Armor: the target of Stukov's Ranged Attack gains DEBUFF Armour (1)" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const d = try duel(&s, 500, .assault, &.{});
    try s.offer(.{ .attack_resolved = .{
        .unit = d.stukov,
        .weapon = .corrosive_blast,
        .target = d.marine,
        .damage_dealt = 0,
        .supply_reduced = 0,
        .destroyed = false,
    } });
    try expectEqual(null, try s.react(0, .{
        .unit = d.stukov,
        .ability = .corrode_armor,
        .payment = &.{0},
    }));
    const effect = s.reader().findEffect(d.marine, .corrode_armor);
    try expect(effect != null);
}

test "Ashes of the UED: a Terran Ground Mechanical Unit is Infested and cannot burrow" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(2000, 1000)} });
    const enemy_tank = try s.put(1, .siege_tank, .{ .at = &.{at(3000, 1000)} });
    try expect(!s.reader().hasTag(tank, .infested));
    try s.deal(0, &.{ payer, stukovs });
    try expect(s.reader().hasTag(tank, .infested));
    try expect(!s.reader().hasTag(marine, .infested));
    try expect(!s.reader().hasTag(enemy_tank, .infested));
    var ctx = s.ctx(0, .ashes_of_the_ued);
    try ctx.addStatus(tank, .burrowed);
    try expect(!s.unitOf(tank).statuses.burrowed);
}

test "Hostile Incubation: sets an Infested Missile Turret that is idle this Round" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    const stukov = try s.put(0, .stukov, .{ .at = &.{at(500, 500)} });
    try s.deal(0, &.{ stukovs, infested_barracks });
    try support.beginHeroTurn(&s, stukov, .movement);
    try support.accept(&s, .{
        .unit = stukov,
        .ability = .hostile_incubation,
        .owner = .{ .card = 0 },
        .payment = &.{1},
        .path = .{ .to = at(2500, 2500) },
    });
    const turret = s.view().units[s.view().units.len - 1];
    try expectEqual(.infested_missile_turret, turret.profile);
    try expect(s.reader().setThisRound(turret.id));
    try expectEqual(.rejected, std.meta.activeTag(try s.use(.{
        .unit = stukov,
        .ability = .hostile_incubation,
        .owner = .{ .card = 0 },
        .payment = &.{1},
        .path = .{ .to = at(3500, 2500) },
    })));
}

test "For the Swarm!: a Biological Ground Unit moves 2 inches" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const marine = try s.put(0, .infested_marine, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{ payer, stukovs, infested_barracks });
    try support.beginHeroTurn(&s, marine, .movement);
    try support.accept(&s, .{
        .unit = marine,
        .ability = .for_the_swarm,
        .owner = .{ .card = 2 },
        .path = .{ .to = at(1200, 1000) },
    });
    try expectEqual(1200, s.unitOf(marine).models[0].position.x);
}

test "Parasitic Bio-Toxins: an Infested Unit ending its action near an enemy infests it" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const marine = try s.put(0, .infested_marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    const far = try s.put(1, .marauder, .{ .at = &.{at(3800, 1000)} });
    try s.deal(0, &.{ payer, stukovs, command_center });
    try support.beginHeroTurn(&s, marine, .movement);
    try s.offer(.{ .action_resolved = .{ .unit = marine, .action = .move } });
    try expectEqual(.target_out_of_range, (try s.react(0, .{
        .unit = marine,
        .ability = .parasitic_bio_toxins,
        .targets = &.{.{ .unit = far }},
    })).?);
    try expectEqual(null, try s.react(0, .{
        .unit = marine,
        .ability = .parasitic_bio_toxins,
        .targets = &.{.{ .unit = enemy }},
    }));
    try expect(hasInfestation(&s, enemy));
}

test "Live for the Swarm: PRECISION (2) against an infested Unit or one near Creep" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const marine = try s.put(0, .infested_marine, .{ .at = &.{at(1000, 1000)} });
    const target = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    try expectEqual(null, zerg_support.keyword(try zerg_support.statsOf(
        &s,
        marine,
        .assault,
        target,
    ), .precision));
    try infested(&s, target);
    try expectEqual(2, zerg_support.keyword(try zerg_support.statsOf(
        &s,
        marine,
        .assault,
        target,
    ), .precision));
    try expectEqual(2, zerg_support.keyword(try zerg_support.statsOf(
        &s,
        marine,
        .combat,
        target,
    ), .precision));
}

test "Plagued Munitions: the attacked Unit that suffered Damage suffers NON-LETHAL Damage (1)" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const marine = try s.put(0, .infested_marine, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.plagued_munitions},
    });
    const target = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    const shot: engine.Trigger.AttackResolved = .{
        .unit = marine,
        .weapon = .infested_c_14_rifle,
        .target = target,
        .damage_dealt = 0,
        .supply_reduced = 0,
        .destroyed = false,
    };
    try s.notify(.{ .attack_resolved = shot });
    try expectEqual(0, support.damageOf(&s, target));
    var hit = shot;
    hit.damage_dealt = 1;
    try s.forceDice(&support.ones);
    try s.fire(.{ .attack_resolved = hit });
    try expectEqual(1, support.damageOf(&s, target));
}

test "Detection: the Turret shows a HIDDEN enemy within 8 inches, not at 9" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const turret = try s.put(0, .infested_missile_turret, .{ .at = &.{at(1000, 1000)} });
    const near = try s.put(1, .marine, .{ .at = &.{at(1000 + 700 + 40 + 63, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(1000 + 900 + 40 + 63, 3000)} });
    _ = turret;
    const reader = s.reader();
    var q: Question = .{ .detection = .{ .unit = near } };
    engine.rules.ask.ask(&reader, near, &q);
    try expect(q.detection.detected);
    q = .{ .detection = .{ .unit = far } };
    engine.rules.ask.ask(&reader, far, &q);
    try expect(!q.detection.detected);
}

const Watch = struct {
    s: GameScenario,
    turret: engine.UnitId,
    enemy: engine.UnitId,

    fn init(profile: data.UnitProfileId) !Watch {
        var s = GameScenario.init(support.table);
        errdefer s.deinit();
        const turret = try s.put(0, .infested_missile_turret, .{ .at = &.{at(2000, 1500)} });
        const enemy = try s.put(1, profile, .{ .at = &.{at(2600, 1500)} });
        try s.activation(.assault, 1);
        try s.apply(.{ .unit_activated = .{ .unit = enemy } });
        try s.decide(.{ .unit_turn = .{ .player = 1, .unit = enemy, .stage = .after_action } });
        try expect(try s.command(1, .end_activation) == .accepted);
        return .{ .s = s, .turret = turret, .enemy = enemy };
    }
};

test "Ocular Overwatch: a Flying Unit ending its Activation near the Turret is shot at" {
    var w = try Watch.init(.raven);
    defer w.s.deinit();
    try expect(support.windowOpen(&w.s));
    try w.s.forceDice(&support.ones);
    const result = try w.s.command(0, .{ .react = .{
        .unit = w.turret,
        .ability = .ocular_overwatch,
    } });
    var declared = false;
    for (result.accepted) |event| {
        if (event == .attack_declared) declared = event.attack_declared.target == w.enemy;
    }
    try expect(declared);
}

test "Ocular Overwatch: no window for a Ground Unit" {
    var w = try Watch.init(.marauder);
    defer w.s.deinit();
    try expect(!support.windowOpen(&w.s));
}

test "Brutal Instinct: a Friendly Ground Unit near an Enemy that ends its Activation burrows" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{ payer, hive });
    const friend = try s.put(0, .infested_marine, .{ .at = &.{at(2000, 1500)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(2600, 1500)} });
    try s.activation(.movement, 1);
    try s.apply(.{ .unit_activated = .{ .unit = enemy } });
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = enemy, .stage = .after_action } });
    try expect(try s.command(1, .end_activation) == .accepted);
    try expect(support.windowOpen(&s));
    try expectEqual(null, try s.react(0, .{
        .unit = friend,
        .ability = .brutal_instinct,
        .targets = &.{.{ .unit = friend }},
    }));
    try expect(s.unitOf(friend).statuses.burrowed);
}

fn destroyedInfested(s: *GameScenario, enemy: engine.UnitId) !void {
    try infested(s, enemy);
    try s.destroy(enemy, &.{ 0, 1, 2, 3 }, false);
}

fn fourMarines(s: *GameScenario, player: engine.PlayerId, x: i32, y: i32) !engine.UnitId {
    return s.put(player, .marine, .{ .at = &.{
        at(x, y), at(x, y + 200), at(x, y + 400), at(x, y + 600),
    } });
}

test "Infestation: an infested enemy that is Destroyed passes it to another within 8 inches" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const turret = try s.put(0, .infested_missile_turret, .{ .at = &.{at(500, 500)} });
    const dying = try fourMarines(&s, 1, 2000, 1500);
    const next = try s.put(1, .marauder, .{ .at = &.{at(2700, 1500)} });
    const far = try s.put(1, .marauder, .{ .at = &.{at(4500, 3000)} });
    try s.activation(.movement, 0);
    try destroyedInfested(&s, dying);
    try expect(support.windowOpen(&s));
    try expectEqual(.target_out_of_range, (try s.react(0, .{
        .unit = turret,
        .ability = .infestation_jump,
        .targets = &.{.{ .unit = far }},
    })).?);
    try expectEqual(null, try s.react(0, .{
        .unit = turret,
        .ability = .infestation_jump,
        .targets = &.{.{ .unit = next }},
    }));
    try expect(hasInfestation(&s, next));
}

test "Universal Carrier: a Friendly Biological Unit near an infested enemy's loss heals 2" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{ payer, .{ .card = .{ .virus = .healing_pathogen } } });
    const friend = try s.put(0, .marauder, .{ .at = &.{at(2500, 1500)} });
    try support.damaged(&s, friend, 3);
    const dying = try fourMarines(&s, 1, 2000, 1500);
    try s.activation(.movement, 0);
    try destroyedInfested(&s, dying);
    try expectEqual(1, support.damageOf(&s, friend));
}

test "Fetid Touch: an infested Unit cannot be returned to Reserves" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{ payer, .{ .card = .{ .virus = .weighted_pustule } } });
    const marine = try s.put(1, .marine, .{ .at = &.{at(2000, 1500)} });
    const other = try s.put(1, .marine, .{ .at = &.{at(3000, 1500)} });
    try infested(&s, marine);
    var ctx = s.ctx(0, .fetid_touch);
    try ctx.returnToReserves(marine);
    try expect(s.unitOf(marine).onBattlefield());
    try ctx.returnToReserves(other);
    try expect(!s.unitOf(other).onBattlefield());
}

test "Fetid Touch: an infested Unit cannot resolve PLACE" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{ payer, .{ .card = .{ .virus = .weighted_pustule } } });
    const marine = try s.put(1, .marine, .{ .at = &.{at(2000, 1500)} });
    try infested(&s, marine);
    var ctx = s.ctx(0, .fetid_touch);
    const refused = try GameScenario.refusal(&ctx, ctx.place(
        marine,
        .{ .to = at(2100, 1500) },
        500,
        .{},
    ));
    try expectEqual(.not_eligible_now, refused.?);
}

test "Growing Infestation: an infested Unit has no Reaction to use, but a clean one does" {
    for ([_]bool{ true, false }) |sick| {
        var s = GameScenario.init(support.table);
        defer s.deinit();
        try s.deal(0, &.{payer});
        try s.deal(1, &.{ payer, .{ .card = .{ .virus = .hungering_infestation } } });
        const marine = try s.put(0, .infested_marine, .{ .at = &.{
            at(2000, 1500), at(2000, 1700),
        } });
        _ = try s.put(1, .marauder, .{ .at = &.{at(2300, 1500)} });
        if (sick) try infested(&s, marine);
        try s.activation(.movement, 1);
        try s.destroy(marine, &.{0}, false);
        try expectEqual(!sick, support.windowOpen(&s));
    }
}

fn detonating(profile: data.UnitProfileId, models: []const engine.ModelIndex) !i32 {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{payer});
    const marine = try s.put(0, profile, .{ .at = &.{ at(2000, 1500), at(2000, 1700) } });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(2250, 1500)} });
    try s.activation(.movement, 1);
    try s.destroy(marine, models, false);
    try expect(support.windowOpen(&s));
    try s.forceDice(&support.ones);
    const ability: data.AbilityId = if (profile == .infested_trooper)
        .trooper_detonation
    else
        .detonation;
    const reacted = try s.command(0, .{ .react = .{
        .unit = marine,
        .ability = ability,
        .payment = &.{0},
    } });
    try expect(reacted == .accepted);
    return support.damageOf(&s, enemy);
}

test "Detonation: Enemy Units within 2 inches suffer HITS 1 (1) for each Model destroyed" {
    try expectEqual(1, try detonating(.infested_marine, &.{0}));
}

test "Trooper Detonation: HITS 1 (2)" {
    try expectEqual(2, try detonating(.infested_trooper, &.{0}));
}

test "Stukov's Creep: the Virus Card's Creep Tumors stay in play and an Enemy Move removes them" {
    var s = GameScenario.init(.{ .width = 4400, .height = 3000, .terrain = &.{} });
    defer s.deinit();
    const marine = try s.put(1, .marine, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{ payer, .{ .card = .{ .virus = .healing_pathogen } } });
    var ctx = s.ctx(0, .stukovs_creep);
    _ = try ctx.addToken(.{
        .kind = .creep_tumor,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = at(1500, 1000), .radius = 50 },
    });
    try expect(s.view().tokens[0].stay_in_play);
    try expect(s.view().tokens[0].displacement);
    try s.phase(1, .movement);
    try s.decide(.{ .activation = .{ .player = 1 } });
    const to = at(1500, 1125);
    const moved = try s.command(1, .{ .move = .{ .unit = marine, .leader = 0, .to = to } });
    try expect(moved == .accepted);
    try expectEqual(0, s.view().tokens.len);
}

// Review fixes.

/// Player 0's Infested Unit of `profile`, with a Marauder of player 1's 2.5 inches from it.
fn blasted(
    profile: data.UnitProfileId,
    models: []const engine.geometry.Point,
    dead: []const engine.ModelIndex,
) !struct { windows: usize, damage: i32 } {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{payer});
    const unit = try s.put(0, profile, .{ .at = models });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(2250, 1500)} });
    try s.activation(.movement, 1);
    try s.destroy(unit, dead, false);
    var windows: usize = 0;
    try s.forceDice(&support.ones);
    while (support.windowOpen(&s)) {
        const ability: data.AbilityId = if (profile == .infested_trooper)
            .trooper_detonation
        else
            .detonation;
        const reacted = try s.command(0, .{ .react = .{
            .unit = unit,
            .ability = ability,
            .payment = &.{0},
        } });
        if (reacted == .rejected) {
            _ = try s.command(0, .decline_reaction);
        }
        windows += 1;
        if (windows > 4) break;
    }
    return .{ .windows = windows, .damage = support.damageOf(&s, enemy) };
}

test "Detonation: fires when the last Model of the Unit dies" {
    const found = try blasted(.infested_trooper, &.{at(2000, 1500)}, &.{0});
    try expectEqual(1, found.windows);
    try expectEqual(2, found.damage);
}

test "Detonation: a whole squad dying together blasts once, HITS for each Model" {
    const found = try blasted(.infested_marine, &.{ at(2000, 1500), at(2000, 1700) }, &.{ 0, 1 });
    try expectEqual(1, found.windows);
    try expectEqual(2, found.damage);
}

fn trooperDown(s: *GameScenario) !engine.UnitId {
    const dying = try s.put(1, .infested_trooper, .{ .at = &.{at(2000, 1500)} });
    try infested(s, dying);
    try s.activation(.movement, 0);
    try s.destroy(dying, &.{0}, false);
    return dying;
}

test "Infestation: a Destroyed infested Unit of 0 Supply still passes it on" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const turret = try s.put(0, .infested_missile_turret, .{ .at = &.{at(500, 500)} });
    const next = try s.put(1, .marauder, .{ .at = &.{at(2700, 1500)} });
    _ = try trooperDown(&s);
    try expect(support.windowOpen(&s));
    try expectEqual(null, try s.react(0, .{
        .unit = turret,
        .ability = .infestation_jump,
        .targets = &.{.{ .unit = next }},
    }));
    try expect(hasInfestation(&s, next));
}

test "Universal Carrier: a Destroyed infested Unit of 0 Supply still heals" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{ payer, .{ .card = .{ .virus = .healing_pathogen } } });
    const friend = try s.put(0, .marauder, .{ .at = &.{at(2500, 1500)} });
    try support.damaged(&s, friend, 3);
    _ = try trooperDown(&s);
    try expectEqual(1, support.damageOf(&s, friend));
}

test "Bio-Kill Switch: Damage that does not land leaves INFESTATION; a kill still counts" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{ payer, .{ .card = .{ .virus = .healing_pathogen } } });
    try s.deal(1, &.{.{ .card = .{ .faction = .terran_armed_forces } }});
    const friend = try s.put(0, .marauder, .{ .at = &.{at(4500, 1200)} });
    try support.damaged(&s, friend, 3);
    const stukov = try s.put(0, .stukov, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.bio_kill_switch},
    });
    const shielded = try s.put(1, .marauder, .{ .at = &.{at(2500, 2500)} });
    _ = try s.put(1, .medic, .{
        .at = &.{ at(2500, 2800), at(2700, 2500) },
        .upgrades = &.{.stabilizer_medpacks},
    });
    const hurt = try s.put(1, .marauder, .{ .at = &.{at(4500, 3000)} });
    const lone = try s.put(1, .marine, .{ .at = &.{at(4500, 500)} });
    for ([_]engine.UnitId{ shielded, hurt, lone }) |unit| try infested(&s, unit);
    try support.beginHeroTurn(&s, stukov, .assault);
    try support.accept(&s, .{ .unit = stukov, .ability = .bio_kill_switch });
    // Life Support takes all of the Damage off the first.
    while (s.view().decisionTop()) |top| {
        if (top == .casualties) {
            _ = try s.command(1, .timeout);
        } else if (top == .reaction_window and top.reaction_window.player == 1) {
            const medic = s.view().units[s.view().units.len - 3].id;
            const answered = try s.command(1, .{ .react = .{
                .unit = medic,
                .ability = .life_support,
                .payment = &.{0},
            } });
            if (answered != .accepted) _ = try s.command(1, .decline_reaction);
        } else break;
    }
    try expectEqual(0, support.damageOf(&s, shielded));
    try expect(hasInfestation(&s, shielded));
    try expect(!hasInfestation(&s, hurt));
    // The lone Marine died infested: Universal Carrier saw it.
    try expectEqual(1, support.damageOf(&s, friend));
}

test "Restoration: removes INFESTATION from the Unit it answers" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const medic = try s.put(1, .medic, .{ .at = &.{at(2000, 1000)} });
    const marine = try s.put(1, .marine, .{ .at = &.{at(2300, 1000)} });
    const stukov = try s.put(0, .stukov, .{ .at = &.{at(2000, 1800)} });
    try s.deal(0, &.{ stukovs, infested_barracks });
    try s.deal(1, &.{.{ .card = .{ .faction = .terran_armed_forces } }});
    try support.beginHeroTurn(&s, stukov, .movement);
    try support.accept(&s, .{
        .unit = stukov,
        .ability = .spread_infestation,
        .targets = &.{.{ .unit = marine }},
        .payment = &.{1},
    });
    try expect(hasInfestation(&s, marine));
    try expect(support.windowOpen(&s));
    const answered = try s.command(1, .{ .react = .{
        .unit = medic,
        .ability = .restoration,
        .payment = &.{0},
    } });
    try expect(answered == .accepted);
    try expect(!hasInfestation(&s, marine));
}

/// Player 0 holds Command Center; `holder` holds Growing Infestation.
fn parasitic(s: *GameScenario, holder: engine.PlayerId) !struct {
    sick: engine.UnitId,
    clean: engine.UnitId,
    enemy: engine.UnitId,
} {
    const virus: engine.CardState = .{ .card = .{ .virus = .hungering_infestation } };
    if (holder == 0) {
        try s.deal(0, &.{ payer, stukovs, command_center, virus });
    } else {
        try s.deal(0, &.{ payer, stukovs, command_center });
        try s.deal(1, &.{ payer, virus });
    }
    const sick = try s.put(0, .infested_marine, .{ .at = &.{at(1000, 1000)} });
    const clean = try s.put(0, .infested_marine, .{ .at = &.{at(1000, 1400)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    return .{ .sick = sick, .clean = clean, .enemy = enemy };
}

test "Growing Infestation: a card Reaction cannot be used for an infested Unit" {
    for ([_]bool{ true, false }) |sick| {
        var a = try zerg_support.Attacked.init(.assault, .roach, &.{}, .marine);
        defer a.s.deinit();
        try a.hold(5);
        try a.s.deal(1, &.{.{ .card = .{ .virus = .hungering_infestation } }});
        if (sick) try infested(&a.s, zerg_support.Attacked.victim);
        try a.forceHits(2);
        _ = try a.attack(0);
        const answered = try a.react(zerg_support.Attacked.victim, .carapace, &.{});
        try expectEqual(!sick, answered == .accepted);
    }
}

test "Growing Infestation: the holder's own Reaction may target an infested enemy" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    const f = try parasitic(&s, 0);
    try infested(&s, f.enemy);
    try s.activation(.movement, 0);
    try s.offer(.{ .action_resolved = .{ .unit = f.clean, .action = .move } });
    try expectEqual(null, try s.react(0, .{
        .unit = f.clean,
        .ability = .parasitic_bio_toxins,
        .targets = &.{.{ .unit = f.enemy }},
    }));
}

test "Growing Infestation: a Reaction cannot target the player's own infested Unit" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(1, &.{ payer, hive });
    try s.deal(0, &.{ payer, .{ .card = .{ .virus = .hungering_infestation } } });
    const sick = try s.put(1, .infested_marine, .{ .at = &.{at(2000, 1500)} });
    const clean = try s.put(1, .infested_marine, .{ .at = &.{at(2000, 1900)} });
    const ending = try s.put(0, .marauder, .{ .at = &.{at(2600, 1500)} });
    try infested(&s, sick);
    try s.activation(.movement, 0);
    try s.offer(.{ .activation_ending = .{ .unit = ending } });
    try expectEqual(.target_illegal, (try s.react(1, .{
        .unit = clean,
        .ability = .brutal_instinct,
        .targets = &.{.{ .unit = sick }},
    })).?);
    try expectEqual(null, try s.react(1, .{
        .unit = clean,
        .ability = .brutal_instinct,
        .targets = &.{.{ .unit = clean }},
    }));
}

test "abilityTargets: a Reaction lists only the Units its Trigger lets it name, and one of them" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(1, &.{ payer, hive });
    try s.deal(0, &.{ payer, .{ .card = .{ .virus = .hungering_infestation } } });
    const sick = try s.put(1, .infested_marine, .{ .at = &.{at(2000, 1500)} });
    const clean = try s.put(1, .infested_marine, .{ .at = &.{at(2000, 1900)} });
    const far = try s.put(1, .infested_marine, .{ .at = &.{at(200, 1500)} });
    const ending = try s.put(0, .marauder, .{ .at = &.{at(2600, 1500)} });
    try infested(&s, sick);
    try s.activation(.movement, 0);
    var aim: engine.query.PointAim = .{
        .unit = far,
        .owner = .{ .card = 1 },
        .ability = .brutal_instinct,
    };
    const arena = s.arena.allocator();
    // No window is open, so no Trigger says who is near.
    try expectEqual(0, (try engine.query.abilityTargets(arena, s.view(), aim)).len);
    try s.offer(.{ .activation_ending = .{ .unit = ending } });
    const found = try engine.query.abilityTargets(arena, s.view(), aim);
    try std.testing.expectEqualSlices(engine.UnitId, &.{clean}, found);
    aim.targets = &.{.{ .unit = clean }};
    try expectEqual(0, (try engine.query.abilityTargets(arena, s.view(), aim)).len);
    // A Reaction this Trigger does not open.
    aim.targets = &.{};
    aim.ability = .parasitic_bio_toxins;
    try expectEqual(0, (try engine.query.abilityTargets(arena, s.view(), aim)).len);
}

test "Brutal Instinct: no window when no Friendly Ground Unit can gain BURROWED" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{ stukovs, hive });
    // Ashes of the UED: the Tank is Infested, Ground and cannot burrow.
    _ = try s.put(0, .siege_tank, .{ .at = &.{at(2000, 1500)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(2600, 1500)} });
    try s.activation(.movement, 1);
    try s.apply(.{ .unit_activated = .{ .unit = enemy } });
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = enemy, .stage = .after_action } });
    try expect(try s.command(1, .end_activation) == .accepted);
    try expect(!support.windowOpen(&s));
}

test "Brutal Instinct: a burrowed Friendly Unit may come up" {
    var s = GameScenario.init(support.table);
    defer s.deinit();
    try s.deal(0, &.{ payer, hive });
    const friend = try s.put(0, .infested_marine, .{ .at = &.{at(2000, 1500)} });
    try s.apply(.{ .status_changed = .{ .unit = friend, .status = .burrowed, .on = true } });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(2600, 1500)} });
    try s.activation(.movement, 1);
    try s.apply(.{ .unit_activated = .{ .unit = enemy } });
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = enemy, .stage = .after_action } });
    try expect(try s.command(1, .end_activation) == .accepted);
    try expect(support.windowOpen(&s));
    try expectEqual(null, try s.react(0, .{
        .unit = friend,
        .ability = .brutal_instinct,
        .targets = &.{.{ .unit = friend }},
    }));
    try expect(!s.unitOf(friend).statuses.burrowed);
}
