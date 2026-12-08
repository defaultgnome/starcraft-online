//! Game tests: the abilities of batch Z4. No token has a size in the data yet (D13), so tests of
//! what a token does set it with an event.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
const token_radius = 50;

/// Card 0 pays; the others own the abilities under test.
const zerg_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .zerg_swarm } },
    .{ .card = .{ .tactical = .defiler_mound } },
    .{ .card = .{ .tactical = .cocoon } },
    .{ .card = .{ .tactical = .overseer } },
    // Its Living Glob of Tissue gives Creep Tumors STAY IN PLAY and DISPLACEMENT (R-148).
    .{ .card = .{ .creep = .accelerating_creep } },
};
const swarm = 0;
const mound = 1;
const cocoon = 2;
const overseer = 3;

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
    s.state.public.players[0].cards = zerg_cards;
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = player } });
}

fn use(
    s: *GameScenario,
    unit: engine.UnitId,
    owner: engine.AbilityOwner,
    ability: data.AbilityId,
    path: ?engine.LeaderPath,
) !engine.StepResult {
    return s.command(0, .{ .use_ability = .{
        .unit = unit,
        .owner = owner,
        .ability = ability,
        .targets = &.{},
        .path = path,
        .payment = if (owner == .unit) &.{swarm} else &.{},
    } });
}

fn setToken(
    s: *GameScenario,
    kind: engine.Token.Kind,
    ability: data.AbilityId,
    owner: engine.PlayerId,
    from: ?engine.UnitId,
    centre: Point,
) !u16 {
    const id = engine.tokens.nextId(&s.state.public);
    try s.apply(.{ .token_added = .{
        .id = id,
        .kind = kind,
        .owner = owner,
        .from_unit = from,
        .circle = .{ .centre = centre, .radius = token_radius },
        .ability = ability,
        .survives_destruction = kind == .corrosive_bile,
    } });
    return id;
}

fn unitOf(s: *GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.state.public.findUnit(id).?;
}

/// Both players pass, which ends the Phase.
fn passBoth(s: *GameScenario) ![]const engine.Event {
    const first = s.state.public.decisionTop().?.activation.player;
    try expect((try s.command(first, .pass)) == .accepted);
    const second = try s.command(1 - first, .pass);
    return second.accepted;
}

fn rolls(events: []const engine.Event, purpose: engine.DicePurpose) struct {
    dice: usize,
    target_number: ?u4,
} {
    var dice: usize = 0;
    var target_number: ?u4 = null;
    for (events) |event| {
        if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
        dice += event.dice_rolled.results.len;
        target_number = event.dice_rolled.target_number;
    }
    return .{ .dice = dice, .target_number = target_number };
}

test "D13 a token ability is refused while its token has no size, and not offered" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const defiler = try put(&s, 0, .defiler, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try turn(&s, .movement, 0);
    const set: engine.Command.UseAbility = .{
        .unit = defiler,
        .owner = .{ .unit = defiler },
        .ability = .gestate_dark_swarm,
        .targets = &.{.{ .point = at(1200, 1000) }},
        .payment = &.{},
    };
    const refused = try s.command(0, .{ .use_ability = set });
    try expectEqual(.ability_not_implemented, refused.rejected);
    const listed = try engine.query.usableAbilities(s.arena.allocator(), &s.state.public, defiler);
    for (listed) |option| try expect(option.ability != .gestate_dark_swarm);
}

test "Corrosive Bile: HITS 5 (1) within 1 inch at the End of the Assault Phase" {
    engine.abilities.writtenForTest(true);
    defer engine.abilities.writtenForTest(false);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try put(&s, 0, .ravager, &.{}, &.{at(500, 500)});
    const near = try put(&s, 1, .marine, &.{}, &.{at(2000, 1000)});
    // 1.01 inches from the token's edge.
    _ = try put(&s, 1, .marine, &.{}, &.{at(2000, 1214 + 1)});
    _ = try setToken(&s, .corrosive_bile, .corrosive_bile, 0, ravager, at(2000, 1000));
    // The tokens outlast their Ravager.
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try engine.casualties.destroy(&exec, ravager, &.{0}, false);
    _ = try put(&s, 0, .roach, &.{}, &.{at(500, 2000)});
    try turn(&s, .assault, 0);
    const events = try passBoth(&s);
    try expectEqual(5, rolls(events, .armour).dice);
    try expectEqual(0, s.state.public.tokens.len);
    try expect(unitOf(&s, near).damage > 0 or unitOf(&s, near).destroyed);
}

test "Bloated Bile Ducts: 2 inches; Potent Bile: DEBUFF Armour (1) for the enemy" {
    engine.abilities.writtenForTest(true);
    defer engine.abilities.writtenForTest(false);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const upgrades: []const data.UpgradeId = &.{ .bloated_bile_ducts, .potent_bile };
    const ravager = try put(&s, 0, .ravager, upgrades, &.{at(500, 500)});
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(2000, 1300)});
    _ = try setToken(&s, .corrosive_bile, .corrosive_bile, 0, ravager, at(2000, 1000));
    try turn(&s, .assault, 0);
    const events = try passBoth(&s);
    const printed = s.reader().profile(enemy).armour;
    try expectEqual(5, rolls(events, .armour).dice);
    try expectEqual(printed + 1, rolls(events, .armour).target_number.?);
    // The DEBUFF is of those Armour Rolls alone.
    try expectEqual(printed, engine.characteristics.armour(&s.reader(), enemy));
}

test "Corrosive Bile: both of a Ravager Unit's tokens hit every Unit, none dropped" {
    engine.abilities.writtenForTest(true);
    defer engine.abilities.writtenForTest(false);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try put(&s, 0, .ravager, &.{}, &.{ at(500, 500), at(700, 500) });
    // 41 Units reached by both tokens: 82 HITS, more than one for each Unit of two lists.
    for (0..41) |_| _ = try put(&s, 1, .bile_launcher, &.{}, &.{at(2100, 1000)});
    for (0..2) |_| {
        _ = try setToken(&s, .corrosive_bile, .corrosive_bile, 0, ravager, at(2100, 1000));
    }
    try turn(&s, .assault, 0);
    const events = try passBoth(&s);
    var attacks: usize = 0;
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .armour) attacks += 1;
    }
    try expectEqual(82, attacks);
}

const Swarmed = struct {
    s: GameScenario,
    defiler: engine.UnitId,
    target: engine.UnitId,
    attacker: engine.UnitId,

    /// A Marine shoots a friendly Zergling beside a Dark Swarm token.
    fn init(swarmed: *Swarmed) !void {
        swarmed.s = GameScenario.init(open_ground);
        const s = &swarmed.s;
        swarmed.defiler = try put(s, 0, .defiler, &.{}, &.{at(1000, 1000)});
        swarmed.target = try put(s, 0, .zergling, &.{}, &.{at(1300, 1000)});
        swarmed.attacker = try put(s, 1, .marine, &.{}, &.{at(2000, 1000)});
        _ = try setToken(s, .dark_swarm, .gestate_dark_swarm, 0, swarmed.defiler, at(1150, 1100));
        try turn(s, .assault, 1);
        const shot = try s.command(1, .{ .ranged_attack = .{
            .unit = swarmed.attacker,
            .target = swarmed.target,
            .weapon = 0,
        } });
        try expect(shot == .accepted);
    }
};

test "Dark Swarm: the targeted Size 1 Unit rolls Evade with +1" {
    var swarmed: Swarmed = undefined;
    try swarmed.init();
    const s = &swarmed.s;
    defer s.deinit();
    try s.forceDice(&.{ 6, 6 });
    const result = try s.command(0, .{ .react = .{
        .unit = swarmed.defiler,
        .ability = .dark_swarm,
        .payment = &.{swarm},
    } });
    const evade = s.reader().profile(swarmed.target).evade;
    const rolled = rolls(result.accepted, .evade);
    try expect(rolled.dice > 0);
    // A Zergling's printed Evade, or 6+ with none, less the +1.
    try expectEqual((evade orelse 6) - 1, rolled.target_number.?);
}

test "R-105 Consume may remove the attacked Unit, and the attack ends with no target" {
    var swarmed: Swarmed = undefined;
    try swarmed.init();
    const s = &swarmed.s;
    defer s.deinit();
    var react: engine.Command.React = .{ .unit = swarmed.defiler, .ability = .dark_swarm };
    react.discounts = &.{.{ .consume = .{ .unit = swarmed.target, .model = 0 } }};
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try expectEqual(null, try engine.reactions.reactWith(consuming, &exec, 0, react));
    try expect(unitOf(s, swarmed.target).destroyed);
    // Whatever the removal asks is declined, and the attack runs out.
    for (0..4) |_| {
        const top = s.state.public.decisionTop().?;
        if (top != .reaction_window) break;
        try expect((try s.command(top.player(), .decline_reaction)) == .accepted);
    }
    const left = s.state.public.decisionTop().?;
    try expect(left == .unit_turn or left == .activation);
}

/// Consume is another batch's: a stand-in beside the real Dark Swarm.
fn consuming(id: data.AbilityId) engine.abilities.Ability {
    return switch (id) {
        .consume => .{ .kind = .passive },
        else => engine.abilities.ability(id),
    };
}

fn expectTumorAlone(s: *GameScenario) !void {
    try expectEqual(1, s.state.public.tokens.len);
    const tumor = s.state.public.tokens[0];
    try expectEqual(.creep_tumor, tumor.kind);
    try expect(tumor.stay_in_play and tumor.displacement);
    // Nothing of the Bile Bomb goes with it.
    try expectEqual(null, tumor.from_unit);
    try expectEqual(null, tumor.ability);
}

test "Bombard: a Bile Bomb removed with its Launcher leaves a Creep Tumor" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try put(&s, 0, .bile_launcher, &.{}, &.{at(500, 1000)});
    _ = try setToken(&s, .bile_bomb, .bombard, 0, launcher, at(2500, 1200));
    s.state.public.players[0].cards = zerg_cards;
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try engine.casualties.destroy(&exec, launcher, &.{0}, false);
    try expectTumorAlone(&s);
}

test "Bombard: a Bile Bomb removed at the end of the Round leaves a Creep Tumor" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try put(&s, 0, .bile_launcher, &.{}, &.{at(500, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 2000)});
    _ = try setToken(&s, .bile_bomb, .bombard, 0, launcher, at(2500, 1200));
    try turn(&s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    try expectEqual(2, s.state.public.round);
    try expectTumorAlone(&s);
}

test "R-144 a Creep Tumor with no spot beside its Bile Bomb is not set" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    // The Bile Bomb fills the whole battlefield.
    var s = GameScenario.init(.{ .width = 100, .height = 100, .terrain = &.{} });
    defer s.deinit();
    _ = try setToken(&s, .bile_bomb, .bombard, 0, null, at(50, 50));
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try engine.tokens.remove(&exec, s.state.public.tokens[0]);
    try expectEqual(0, s.state.public.tokens.len);
}

test "R-143 Bombard: Bile Bomb reaches past its Range to the token, which is then removed" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try put(&s, 0, .bile_launcher, &.{}, &.{at(500, 1000)});
    const far = try put(&s, 1, .marine, &.{}, &.{at(2500, 1000)});
    try turn(&s, .assault, 0);
    const shot: engine.Command = .{ .ranged_attack = .{
        .unit = launcher,
        .target = far,
        .weapon = 0,
    } };
    try expectEqual(.target_out_of_range, (try s.command(0, shot)).rejected);
    _ = try setToken(&s, .bile_bomb, .bombard, 0, launcher, at(2500, 1200));
    try expect((try s.command(0, shot)) == .accepted);
    try expectTumorAlone(&s);
    try expectEqual(null, s.reader().findEffect(launcher, .bombard));
}

test "Bombard: the Creep Tumor is no Bile Bomb, so a later shot has the weapon's Range" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try put(&s, 0, .bile_launcher, &.{}, &.{at(500, 1000)});
    const far = try put(&s, 1, .ravager, &.{}, &.{at(2500, 1000)});
    _ = try setToken(&s, .bile_bomb, .bombard, 0, launcher, at(2500, 1200));
    s.state.public.players[0].cards = zerg_cards;
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try engine.tokens.remove(&exec, s.state.public.tokens[0]);
    try turn(&s, .assault, 0);
    const shot: engine.Command = .{ .ranged_attack = .{
        .unit = launcher,
        .target = far,
        .weapon = 0,
    } };
    try expectEqual(.target_out_of_range, (try s.command(0, shot)).rejected);
}

test "Oversight Mode: its Faction Indicator is a marker, which a Model may end on" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try put(&s, 0, .kerrigan, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    _ = try setToken(&s, .faction_indicator, .oversight_mode, 0, null, at(1500, 1000));
    // A token a Model may not end on, for comparison.
    _ = try setToken(&s, .creep_tumor, .spawn_creep_tumor, 0, null, at(1000, 1500));
    try turn(&s, .assault, 0);
    const owner: engine.AbilityOwner = .{ .unit = kerrigan };
    const blocked = try use(&s, kerrigan, owner, .leaping_strike, .{ .to = at(1000, 1500) });
    try expectEqual(.end_illegal, blocked.rejected);
    const onto = try use(&s, kerrigan, owner, .leaping_strike, .{ .to = at(1500, 1000) });
    try expect(onto == .accepted);
}

test "Oversight Mode: an enemy within 6 inches of the indicator is detected" {
    engine.abilities.writtenForTest(true);
    defer engine.abilities.writtenForTest(false);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const near = try put(&s, 1, .marine, &.{}, &.{at(2000, 1000)});
    const far = try put(&s, 1, .marine, &.{}, &.{at(3500, 1000)});
    _ = try setToken(&s, .faction_indicator, .oversight_mode, 0, null, at(2300, 1000));
    try expect(detected(&s, near));
    try expect(!detected(&s, far));
}

fn detected(s: *GameScenario, unit: engine.UnitId) bool {
    var question: engine.characteristics.Question = .{ .detection = .{ .unit = unit } };
    engine.characteristics.ask(&s.reader(), unit, &question);
    return question.detection.detected;
}

test "Deep Tunnel: at the End of the Round the Unit may come up at its token" {
    engine.abilities.writtenForTest(true);
    defer engine.abilities.writtenForTest(false);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try put(&s, 0, .ravager, &.{}, &.{at(500, 500)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 2000)});
    _ = try setToken(&s, .ravager_burrow, .deep_tunnel, 0, ravager, at(1500, 500));
    try turn(&s, .combat, 0);
    // With nothing Engaged, one pass ends the Combat Phase and the Round.
    try expect((try s.command(0, .pass)) == .accepted);
    try expect(s.state.public.decisionTop().? == .ability_input);
    const answered = try s.command(0, .{ .ability_input = .{} });
    try expect(answered == .accepted);
    try expectEqual(at(1500, 500), unitOf(&s, ravager).models[0].position);
    try expectEqual(0, s.state.public.tokens.len);
}

/// Two Ravagers asked whether they come up at their token at (1500, 500).
fn tunnelling(s: *GameScenario) !engine.UnitId {
    const ravager = try put(s, 0, .ravager, &.{}, &.{ at(500, 500), at(500, 800) });
    _ = try put(s, 1, .marine, &.{}, &.{at(3000, 2000)});
    _ = try setToken(s, .ravager_burrow, .deep_tunnel, 0, ravager, at(1500, 500));
    try turn(s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    return ravager;
}

fn answer(s: *GameScenario, input: engine.Command.AbilityInput) !engine.StepResult {
    return s.command(0, .{ .ability_input = input });
}

test "R-145 Deep Tunnel: the player sets the Models, one of them on the token" {
    engine.abilities.writtenForTest(true);
    defer engine.abilities.writtenForTest(false);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try tunnelling(&s);
    const centre = at(1500, 500);
    const placed = try answer(&s, .{ .path = .{
        .leader = 1,
        .to = centre,
        .followers = &.{at(1500, 800)},
    } });
    try expect(placed == .accepted);
    try expectEqual(centre, unitOf(&s, ravager).models[1].position);
    try expectEqual(at(1500, 800), unitOf(&s, ravager).models[0].position);
}

test "R-145 Deep Tunnel refuses an answer it would not read" {
    engine.abilities.writtenForTest(true);
    defer engine.abilities.writtenForTest(false);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try tunnelling(&s);
    const centre = at(1500, 500);
    const aimed = try answer(&s, .{ .targets = &.{.{ .unit = ravager }} });
    try expectEqual(.target_illegal, aimed.rejected);
    const elsewhere = try answer(&s, .{ .path = .{ .to = at(1600, 500) } });
    try expectEqual(.end_illegal, elsewhere.rejected);
    const walked = try answer(&s, .{ .path = .{ .to = centre, .waypoints = &.{centre} } });
    try expectEqual(.end_illegal, walked.rejected);
    const both = try answer(&s, .{ .decline = true, .path = .{ .to = centre } });
    try expectEqual(.end_illegal, both.rejected);
    // Declining leaves the Unit and its token as they were.
    try expect((try answer(&s, .{ .decline = true })) == .accepted);
    try expectEqual(at(500, 500), unitOf(&s, ravager).models[0].position);
}

test "Deep Tunnel refuses an answer with a point far off the battlefield" {
    engine.abilities.writtenForTest(true);
    defer engine.abilities.writtenForTest(false);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try tunnelling(&s);
    const centre = at(1500, 500);
    const far = at(std.math.maxInt(i32), std.math.minInt(i32));
    const aimed = try answer(&s, .{ .path = .{ .to = far } });
    try expectEqual(.end_illegal, aimed.rejected);
    const routed = try answer(&s, .{ .path = .{ .to = centre, .waypoints = &.{far} } });
    try expectEqual(.end_illegal, routed.rejected);
    const followed = try answer(&s, .{ .path = .{ .to = centre, .followers = &.{far} } });
    try expectEqual(.end_illegal, followed.rejected);
}

test "Leaping Strike: an Unengaged Kerrigan is PLACED within 6 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try put(&s, 0, .kerrigan, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try turn(&s, .assault, 0);
    const owner: engine.AbilityOwner = .{ .unit = kerrigan };
    const far = try use(&s, kerrigan, owner, .leaping_strike, .{ .to = at(1700, 1000) });
    try expectEqual(.target_out_of_range, far.rejected);
    const leapt = try use(&s, kerrigan, owner, .leaping_strike, .{ .to = at(1550, 1000) });
    try expect(leapt == .accepted);
    try expectEqual(at(1550, 1000), unitOf(&s, kerrigan).models[0].position);
}

test "Leaping Strike is not offered to an Engaged Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try put(&s, 0, .kerrigan, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(1180, 1000)});
    try turn(&s, .assault, 0);
    const listed = try engine.query.usableAbilities(
        s.arena.allocator(),
        &s.state.public,
        kerrigan,
    );
    for (listed) |option| try expect(option.ability != .leaping_strike);
}

test "Tunnel Network: the Unit returns to Reserves instead of acting" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try turn(&s, .movement, 0);
    const used = try use(&s, roach, .{ .card = mound }, .tunnel_network, null);
    try expect(used == .accepted);
    try expect(!unitOf(&s, roach).onBattlefield());
}

test "Poisonous Essence: Engaged Biological enemies suffer 2 at the End of Assault" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    const engaged = try put(&s, 1, .marine, &.{}, &.{at(1150, 1000)});
    const apart = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try turn(&s, .movement, 0);
    const used = try use(&s, roach, .{ .card = mound }, .poisonous_essence, null);
    try expect(used == .accepted);
    try s.apply(.{ .phase_started = .{ .round = 1, .phase = .assault } });
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try engine.notify.notify(&exec, .{ .phase_ending = .{ .round = 1, .phase = .assault } });
    try expectEqual(2, unitOf(&s, engaged).damage);
    try expectEqual(0, unitOf(&s, apart).damage);
}

/// A Unit that started with `starting` Models and has the ones at `positions` left.
fn thinned(
    s: *GameScenario,
    profile: data.UnitProfileId,
    starting: u8,
    positions: []const Point,
) !engine.UnitId {
    const id = try put(s, 0, profile, &.{}, positions);
    const units = try s.arena.allocator().dupe(engine.Unit, s.state.public.units);
    for (units) |*unit| {
        if (unit.id == id) unit.model_count_starting = starting;
    }
    s.state.public.units = units;
    return id;
}

test "Zergling Reconstitution: RESPAWN (2), or RESPAWN (3) ON CREEP" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const dry = try thinned(&s, .swarmling, 12, &.{ at(1000, 1000), at(1000, 1100) });
    const wet = try thinned(&s, .swarmling, 12, &.{ at(2500, 1000), at(2500, 1100) });
    _ = try put(&s, 1, .marine, &.{}, &.{at(4000, 2500)});
    _ = try setToken(&s, .creep_tumor, .spawn_creep_tumor, 0, null, at(2700, 1000));
    try turn(&s, .movement, 0);
    const on_dry = try use(&s, dry, .{ .unit = dry }, .zergling_reconstitution, null);
    try expect(on_dry == .accepted);
    try expectEqual(4, unitOf(&s, dry).models.len);
    try turn(&s, .movement, 0);
    s.state.public.players[0].cards = zerg_cards;
    const on_wet = try use(&s, wet, .{ .unit = wet }, .zergling_reconstitution, null);
    try expect(on_wet == .accepted);
    try expectEqual(5, unitOf(&s, wet).models.len);
}

test "Spawn Larva: a non-Unique Size 1 Unit resolves RESPAWN (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const lings = try thinned(&s, .zergling, 6, &.{ at(1000, 1000), at(1000, 1100) });
    const roach = try thinned(&s, .roach, 3, &.{at(2000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(4000, 2500)});
    try turn(&s, .movement, 0);
    const big = try use(&s, roach, .{ .card = cocoon }, .spawn_larva, null);
    try expectEqual(.target_illegal, big.rejected);
    const used = try use(&s, lings, .{ .card = cocoon }, .spawn_larva, null);
    try expect(used == .accepted);
    try expectEqual(4, unitOf(&s, lings).models.len);
}

test "R-123 R-142 Lunge: after a shot at a friend within 10 inches, Move Towards" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const hydralisk = try put(&s, 0, .hydralisk, &.{}, &.{at(1000, 1500)});
    const friend = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    const attacker = try put(&s, 1, .marine, &.{}, &.{at(2000, 1500)});
    try turn(&s, .assault, 1);
    const shot = try s.command(1, .{ .ranged_attack = .{
        .unit = attacker,
        .target = friend,
        .weapon = 0,
    } });
    try expect(shot == .accepted);
    const top = s.state.public.decisionTop().?;
    try expectEqual(.attack_resolved, std.meta.activeTag(top.reaction_window.trigger));
    const lunged = try s.command(0, .{ .react = .{
        .unit = hydralisk,
        .ability = .lunge,
        .payment = &.{swarm},
    } });
    try expect(lunged == .accepted);
    try expect(unitOf(&s, hydralisk).models[0].position.x > 1000);
}
