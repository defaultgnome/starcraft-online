//! Game tests: the wave 4 Protoss abilities (Alarak, Slayer, Reaver, Scarabs, Tal'darim Pylon).

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const protoss_support = @import("protoss_support.zig");
const terran_support = @import("terran_support.zig");

const evadeGranted = protoss_support.evadeGranted;
const exhausted = protoss_support.exhausted;
const keywordsOf = protoss_support.keywordsOf;
const open_ground = protoss_support.open_ground;
const positionOf = protoss_support.positionOf;
const reaction_cards = protoss_support.reaction_cards;
const valueOf = protoss_support.valueOf;

const tal_darim: engine.CardState = .{ .card = .{ .faction = .tal_darim } };
const robotics: engine.CardState = .{ .card = .{ .tactical = .robotics_support_bay } };

fn zones(s: *GameScenario) !void {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
}

fn radiusOf(profile: data.UnitProfileId) i32 {
    return engine.base_size.fixtureRadius(profile);
}

/// Player `player` has lost `count` Supply: Zealots far away that began as two Models and now
/// stand as one.
fn lose(s: *GameScenario, player: engine.PlayerId, count: i32) !void {
    var y: i32 = 200;
    for (0..@intCast(count)) |_| {
        const zealot = try s.put(player, .zealot, .{ .at = &.{at(4200, y)} });
        var held = s.unitOf(zealot).*;
        held.model_count_starting = 2;
        try s.replaceUnit(held);
        y += 150;
    }
}

/// The Unit's Turn, before its Action.
fn turn(s: *GameScenario, phase: engine.Phase, unit: engine.UnitId) !void {
    const player = s.unitOf(unit).owner;
    try s.activation(phase, player);
    try s.decide(.{ .unit_turn = .{ .player = player, .unit = unit, .stage = .before_action } });
}

fn keywordOf(f: *Fixture, tag: anytype) ?u8 {
    return valueOf(keywordsOf(&f.s, f.alarak, .bane_blades, f.enemy) catch unreachable, tag);
}

fn rateOf(f: *Fixture) u8 {
    const stats = protoss_support.statsOf(&f.s, f.alarak, .bane_blades, f.enemy) catch unreachable;
    return stats.rate_of_attack;
}

fn damageOf(s: *const GameScenario, unit: engine.UnitId) u16 {
    return s.unitOf(unit).damage;
}

fn impactDice(s: *GameScenario, alarak: engine.UnitId, enemy: engine.UnitId) u8 {
    const reader = s.reader();
    var question: engine.rules.question.Question = .{ .impact = .{
        .attacker = alarak,
        .target = enemy,
        .dice_per_model = 6,
    } };
    engine.rules.ask.ask(&reader, alarak, &question);
    return question.impact.dice_per_model;
}

const Fixture = struct {
    s: GameScenario,
    alarak: engine.UnitId,
    friend: engine.UnitId,
    enemy: engine.UnitId,

    /// Alarak with a Zealot 5" away and a Goliath 7" away, `lost` Supply down.
    fn init(lost: i32) !Fixture {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const alarak = try s.put(0, .alarak, .{ .at = &.{at(2000, 1000)} });
        const friend = try s.put(0, .zealot, .{ .at = &.{at(2000, 1500)} });
        const enemy = try s.put(1, .goliath, .{ .at = &.{at(2700, 1000)} });
        try lose(&s, 0, lost);
        return .{ .s = s, .alarak = alarak, .friend = friend, .enemy = enemy };
    }

    fn use(f: *Fixture, ability: data.AbilityId, to: ?Point, enemy: bool) !engine.StepResult {
        const targets: []const engine.Target = if (enemy)
            &.{ .{ .unit = f.friend }, .{ .unit = f.enemy } }
        else
            &.{.{ .unit = f.friend }};
        return f.s.use(.{
            .unit = f.alarak,
            .ability = ability,
            .targets = targets,
            .path = if (to) |end| .{ .to = end } else null,
        });
    }
};

test "Highlord: 3 more IMPACT dice from 2 lost Supply" {
    var one = try Fixture.init(1);
    defer one.s.deinit();
    try expectEqual(6, impactDice(&one.s, one.alarak, one.enemy));
    var two = try Fixture.init(2);
    defer two.s.deinit();
    try expectEqual(9, impactDice(&two.s, two.alarak, two.enemy));
}

test "Highlord: INSTANT from 4 lost Supply" {
    var three = try Fixture.init(3);
    defer three.s.deinit();
    try expectEqual(null, keywordOf(&three, .instant));
    var four = try Fixture.init(4);
    defer four.s.deinit();
    try expectEqual(0, keywordOf(&four, .instant));
}

test "Destruction Wave: the friend suffers 2 and the Enemy HITS 4, HITS 6 when Empowered" {
    var plain = try Fixture.init(0);
    defer plain.s.deinit();
    try turn(&plain.s, .assault, plain.alarak);
    try plain.s.forceDice(&@as([32]engine.Event.DieFace, @splat(1)));
    try expect(try plain.use(.destruction_wave, null, true) == .accepted);
    try expectEqual(2, damageOf(&plain.s, plain.friend));
    try expectEqual(4, damageOf(&plain.s, plain.enemy));

    var strong = try Fixture.init(6);
    defer strong.s.deinit();
    try turn(&strong.s, .assault, strong.alarak);
    try strong.s.forceDice(&@as([32]engine.Event.DieFace, @splat(1)));
    try expect(try strong.use(.destruction_wave, null, true) == .accepted);
    try expectEqual(6, damageOf(&strong.s, strong.enemy));
}

test "Destruction Wave: refused for a Friendly Unit out of reach, or for a Friendly enemy target" {
    var f = try Fixture.init(0);
    defer f.s.deinit();
    try turn(&f.s, .assault, f.alarak);
    const own = try f.s.use(.{
        .unit = f.alarak,
        .ability = .destruction_wave,
        .targets = &.{ .{ .unit = f.friend }, .{ .unit = f.friend } },
    });
    try expect(own == .rejected);
    const alone = try f.use(.destruction_wave, null, false);
    try expect(alone == .rejected);
}

test "Wrath of the Highlord: a 4 inch Run, 6 inches when Empowered" {
    var plain = try Fixture.init(0);
    defer plain.s.deinit();
    try turn(&plain.s, .assault, plain.alarak);
    try expect(try plain.use(.wrath_of_the_highlord, at(1400, 1000), false) == .rejected);
    try expect(try plain.use(.wrath_of_the_highlord, at(1600, 1000), false) == .accepted);
    try expectEqual(1600, positionOf(&plain.s, plain.alarak).x);
    try expectEqual(2, damageOf(&plain.s, plain.friend));

    var strong = try Fixture.init(6);
    defer strong.s.deinit();
    try turn(&strong.s, .assault, strong.alarak);
    try expect(try strong.use(.wrath_of_the_highlord, at(1400, 1000), false) == .accepted);
    try expectEqual(1400, positionOf(&strong.s, strong.alarak).x);
}

test "Empower Me: the friend suffers 2 and the Bane Blades get BUFF RoA 4, or 6 Empowered" {
    var plain = try Fixture.init(0);
    defer plain.s.deinit();
    const printed = rateOf(&plain);
    try turn(&plain.s, .assault, plain.alarak);
    try expect(try plain.use(.empower_me, null, false) == .accepted);
    try expectEqual(2, damageOf(&plain.s, plain.friend));
    const buffed = rateOf(&plain);
    try expectEqual(printed + 4, buffed);

    var strong = try Fixture.init(6);
    defer strong.s.deinit();
    try turn(&strong.s, .assault, strong.alarak);
    try expect(try strong.use(.empower_me, null, false) == .accepted);
    const empowered = rateOf(&strong);
    try expectEqual(printed + 6, empowered);
}

/// The Goliath hits Alarak with every die; `sacrifice` answers the window (null: declines).
/// Returns Alarak's and the friend's Damage.
fn goliathShot(lost: i32, sacrifice: bool) ![2]u16 {
    var f = try Fixture.init(lost);
    defer f.s.deinit();
    try f.s.deal(0, reaction_cards);
    try f.s.activation(.assault, 1);
    var faces: [32]engine.Event.DieFace = @splat(1);
    @memset(faces[0..8], 6);
    try f.s.forceDice(&faces);
    const fired = try f.s.command(1, .{ .ranged_attack = .{
        .unit = f.enemy,
        .weapon = 0,
        .target = f.alarak,
    } });
    try expect(fired == .accepted);
    for (0..4) |_| {
        const top = f.s.view().decisionTop() orelse break;
        if (top != .reaction_window) break;
        const answered: engine.StepResult = if (sacrifice) try f.s.command(0, .{ .react = .{
            .unit = f.alarak,
            .ability = .sacrifice,
            .targets = &.{.{ .unit = f.friend }},
            .payment = &.{0},
        } }) else .{ .rejected = .target_illegal };
        if (answered == .rejected) {
            _ = try f.s.command(top.reaction_window.player, .decline_reaction);
        }
    }
    return .{ damageOf(&f.s, f.alarak), damageOf(&f.s, f.friend) };
}

test "Sacrifice: 2 less Damage to Alarak and 2 to the friend, 3 less when Empowered" {
    const without = try goliathShot(0, false);
    try expect(without[0] > 3);
    const plain = try goliathShot(0, true);
    try expectEqual(without[0] - 2, plain[0]);
    try expectEqual(2, plain[1]);
    const none = try goliathShot(6, false);
    const strong = try goliathShot(6, true);
    try expectEqual(none[0] - 3, strong[0]);
}

test "Chain of Ascension: PRECISION (1) from 4 lost Supply, spent by the first Batch" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(1900, 1000)} });
    try lose(&s, 0, 3);
    try s.deal(0, &.{tal_darim});
    try expectEqual(null, valueOf(try keywordsOf(&s, marine, .c_14_rifle, enemy), .precision));
    try lose(&s, 0, 1);
    try expectEqual(1, valueOf(try keywordsOf(&s, marine, .c_14_rifle, enemy), .precision));
    try expectEqual(null, valueOf(try keywordsOf(&s, marine, .c_14_rifle, enemy), .critical_hit));
    try s.activation(.assault, 0);
    try expect(try protoss_support.shoot(&s, marine, enemy) == .accepted);
    try expectEqual(null, valueOf(try keywordsOf(&s, marine, .c_14_rifle, enemy), .precision));
}

test "Chain of Ascension: a first Batch below 4 lost Supply is spent too, until next Round" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(1900, 1000)} });
    try s.deal(0, &.{tal_darim});
    try s.activation(.assault, 0);
    try expect(try protoss_support.shoot(&s, marine, enemy) == .accepted);
    try lose(&s, 0, 4);
    try expectEqual(null, valueOf(try keywordsOf(&s, marine, .c_14_rifle, enemy), .precision));
    try s.apply(.round_cleaned_up);
    try expectEqual(1, valueOf(try keywordsOf(&s, marine, .c_14_rifle, enemy), .precision));
}

test "Chain of Ascension: CRITICAL HIT (1) too from 6 lost Supply" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(1900, 1000)} });
    try lose(&s, 0, 6);
    try s.deal(0, &.{tal_darim});
    try expectEqual(1, valueOf(try keywordsOf(&s, marine, .c_14_rifle, enemy), .critical_hit));
}

test "Nimble: the Scarab is granted EVADE, another Unit is not" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const scarab = try s.put(0, .scarab, .{ .at = &.{at(1000, 1000)} });
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1500, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2500, 1000)} });
    try s.deal(0, reaction_cards);
    try expect(evadeGranted(&s, scarab, enemy));
    try expect(!evadeGranted(&s, zealot, enemy));
}

fn useRobotics(s: *GameScenario, unit: engine.UnitId) !engine.StepResult {
    return s.use(.{ .unit = unit, .ability = .master_of_robotics, .owner = .{ .card = 1 } });
}

test "Master of Robotics: HEAL (2) for a Mechanical Unit only" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 2000)} });
    try s.deal(0, &.{ protoss_support.nerazim, robotics });
    try s.apply(.{ .damage_added = .{ .unit = goliath, .amount = 3, .non_lethal = true } });
    try turn(&s, .movement, marine);
    const biological = try useRobotics(&s, marine);
    try expect(biological == .rejected);
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = goliath, .stage = .before_action } });
    const healed = try useRobotics(&s, goliath);
    try expect(healed == .accepted);
    try expectEqual(1, damageOf(&s, goliath));
}

test "Proxy Pylon: sets the Tal'darim Pylon, which has no abilities that Round, and no second" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    try zones(&s);
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(500, 500)} });
    try s.deal(0, &.{tal_darim});
    try turn(&s, .movement, zealot);
    const used: GameScenario.Use = .{
        .unit = zealot,
        .ability = .proxy_pylon,
        .owner = .{ .card = 0 },
        .path = .{ .to = at(2000, 2000) },
    };
    try expect(try s.use(used) == .accepted);
    const pylon: engine.UnitId = @intCast(s.view().units.len);
    try expectEqual(.tal_darim_pylon, s.unitOf(pylon).profile);
    try expect(s.reader().setThisRound(pylon));
    var again = used;
    again.path = .{ .to = at(3000, 2000) };
    try expect(try s.use(again) == .rejected);
}

/// A Tal'darim Pylon at (2000, 1500), set a Round ago unless `fresh`, with `card` Exhausted.
fn pylonAt(s: *GameScenario, fresh: bool) !engine.UnitId {
    const pylon = try s.put(0, .tal_darim_pylon, .{ .at = &.{at(2000, 1500)} });
    if (fresh) {
        try s.apply(.{ .effect_added = .{ .unit = pylon, .effect = .{
            .source = .pylon_warp_in,
            .kind = .{ .ability_defined = .{ 0, 0 } },
        } } });
    }
    return pylon;
}

fn monumentReadies(fresh: bool, gap: i32) !bool {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try pylonAt(&s, fresh);
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(2000 + gap, 1500)} });
    try s.deal(0, &.{
        .{ .card = .{ .faction = .nerazim } },
        .{ .card = .{ .tactical = .gateway }, .exhausted = true },
    });
    try s.fire(.{ .supply_reduced = .{
        .unit = zealot,
        .owner = 0,
        .amount = 1,
        .stood = &.{.{ .centre = at(2000 + gap, 1500), .radius = radiusOf(.zealot) }},
    } });
    return !exhausted(&s, 0, 1);
}

test "Bloodshard Monument: readies a Tactical Card for Supply lost within 8 inches" {
    try expect(try monumentReadies(false, 600));
    try expect(!try monumentReadies(false, 1200));
    try expect(!try monumentReadies(true, 600));
}

/// A Marine `gap` from the Pylon at (2000, 1500).
fn beyondPylon(gap: i32) Point {
    return at(2000 + radiusOf(.tal_darim_pylon) + gap + radiusOf(.marine), 1500);
}

fn overwatchOpens(gap: i32, fresh: bool) !bool {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try pylonAt(&s, fresh);
    const marine = try s.put(1, .marine, .{ .at = &.{beyondPylon(gap)} });
    try s.deal(0, reaction_cards);
    try s.activation(.assault, 1);
    try s.apply(.{ .unit_activated = .{ .unit = marine } });
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = marine, .stage = .after_action } });
    try expect(try s.command(1, .end_activation) == .accepted);
    return windowOpen(&s);
}

fn windowOpen(s: *const GameScenario) bool {
    const top = s.view().decisionTop() orelse return false;
    return top == .reaction_window;
}

test "Pylon Overwatch: a Ranged Attack at an Enemy ending its Activation within 8 inches" {
    try expect(try overwatchOpens(700, false));
    try expect(!try overwatchOpens(900, false));
    try expect(!try overwatchOpens(700, true));

    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const pylon = try pylonAt(&s, false);
    const marine = try s.put(1, .marine, .{ .at = &.{beyondPylon(700)} });
    try s.deal(0, reaction_cards);
    try s.activation(.assault, 1);
    try s.apply(.{ .unit_activated = .{ .unit = marine } });
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = marine, .stage = .after_action } });
    try expect(try s.command(1, .end_activation) == .accepted);
    try s.forceDice(&@as([32]engine.Event.DieFace, @splat(1)));
    const react: engine.Command.React = .{
        .unit = pylon,
        .ability = .pylon_overwatch,
        .payment = &.{0},
    };
    const fired = try s.command(0, .{ .react = react });
    try expect(fired == .accepted);
    var declared: ?engine.Event = null;
    for (fired.accepted) |event| {
        if (event == .attack_declared) declared = event;
    }
    try expectEqual(pylon, declared.?.attack_declared.unit);
    const slot = s.reader().loadout(pylon).slotOf(.overcharged_pylon).?;
    try expectEqual(slot, declared.?.attack_declared.weapon);
    try expectEqual(marine, declared.?.attack_declared.target);
}

const Reaver = struct {
    s: GameScenario,
    reaver: engine.UnitId,

    fn init(upgrades: []const data.UpgradeId) !Reaver {
        var s = GameScenario.init(terran_support.table);
        errdefer s.deinit();
        try zones(&s);
        const reaver = try s.put(0, .reaver, .{ .at = &.{at(2000, 1500)}, .upgrades = upgrades });
        try turn(&s, .movement, reaver);
        return .{ .s = s, .reaver = reaver };
    }

    /// Beside the Reaver, in Base contact.
    fn summon(r: *Reaver, ability: data.AbilityId, profile: data.UnitProfileId) !engine.StepResult {
        const x = 2000 + radiusOf(.reaver) + radiusOf(profile);
        return r.s.use(.{ .unit = r.reaver, .ability = ability, .path = .{ .to = at(x, 1500) } });
    }

    fn declineMove(r: *Reaver) !void {
        try expect(try r.s.command(0, .{ .ability_input = .{ .decline = true } }) == .accepted);
    }

    fn count(r: *const Reaver, profile: data.UnitProfileId) usize {
        var found: usize = 0;
        for (r.s.view().units) |held| {
            if (held.profile == profile and held.summoned_by == r.reaver) found += 1;
        }
        return found;
    }
};

test "Scarab: summons a Scarab, and Limited AI refuses a second Scarab while it stands" {
    var r = try Reaver.init(&.{ .solarite_scarab, .phasing_scarab });
    defer r.s.deinit();
    try expect(try r.summon(.scarab, .scarab) == .accepted);
    try expectEqual(1, r.count(.scarab));
    try r.declineMove();
    const second = try r.summon(.solarite_scarab, .solarite_scarab);
    try expectEqual(.not_eligible_now, second.rejected);
    try expectEqual(0, r.count(.solarite_scarab));
    // The gate lifts once the Scarab is gone.
    const scarab: engine.UnitId = @intCast(r.s.view().units.len);
    try r.s.destroy(scarab, &.{0}, true);
    try expect(try r.summon(.solarite_scarab, .solarite_scarab) == .accepted);
    try expectEqual(1, r.count(.solarite_scarab));
}

test "Solarite Scarab and Phasing Scarab: each summons its own Unit" {
    var solar = try Reaver.init(&.{.solarite_scarab});
    defer solar.s.deinit();
    try expect(try solar.summon(.solarite_scarab, .solarite_scarab) == .accepted);
    try expectEqual(1, solar.count(.solarite_scarab));
    var phasing = try Reaver.init(&.{.phasing_scarab});
    defer phasing.s.deinit();
    try expect(try phasing.summon(.phasing_scarab, .phasing_scarab) == .accepted);
    try expectEqual(1, phasing.count(.phasing_scarab));
}

test "Scarab: the summoned Scarab may Move at once" {
    var r = try Reaver.init(&.{});
    defer r.s.deinit();
    try expect(try r.summon(.scarab, .scarab) == .accepted);
    const scarab: engine.UnitId = @intCast(r.s.view().units.len);
    const from = positionOf(&r.s, scarab);
    const to = at(from.x + 300, from.y);
    const moved = try r.s.command(0, .{ .ability_input = .{ .path = .{ .to = to } } });
    try expect(moved == .accepted);
    try expectEqual(from.x + 300, positionOf(&r.s, scarab).x);
}

fn triangulate(
    s: *GameScenario,
    reaver: engine.UnitId,
    scarab: engine.UnitId,
    to: Point,
) !engine.StepResult {
    return s.use(.{
        .unit = reaver,
        .ability = .siege_triangulation,
        .targets = &.{.{ .unit = scarab }},
        .path = .{ .to = to },
        .payment = &.{0},
    });
}

test "Siege Triangulation: moves the Reaver's own Scarab up to 5 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const reaver = try s.put(0, .reaver, .{ .at = &.{at(1000, 1000)} });
    const own = try s.put(0, .scarab, .{ .at = &.{at(1500, 1500)} });
    const other = try s.put(0, .scarab, .{ .at = &.{at(1500, 2000)} });
    var held = s.unitOf(own).*;
    held.summoned_by = reaver;
    try s.replaceUnit(held);
    held = s.unitOf(other).*;
    held.summoned_by = other;
    try s.replaceUnit(held);
    try s.deal(0, reaction_cards);
    try turn(&s, .assault, reaver);
    const far = try triangulate(&s, reaver, own, at(2100, 1500));
    try expect(far == .rejected);
    const foreign = try triangulate(&s, reaver, other, at(1700, 2000));
    try expectEqual(.target_illegal, foreign.rejected);
    const moved = try triangulate(&s, reaver, own, at(2000, 1500));
    try expect(moved == .accepted);
    try expectEqual(2000, positionOf(&s, own).x);
}

test "Large: the Reaver needs a 3 inch gap and removes Size 1 terrain; other Units do not" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const reaver = try s.put(0, .reaver, .{ .at = &.{at(1000, 1000)} });
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1500, 1000)} });
    const asked = struct {
        fn of(game: *GameScenario, unit: engine.UnitId) engine.rules.question.MovementRules {
            const reader = game.reader();
            var question: engine.rules.question.Question = .{ .movement_rules = .{ .unit = unit } };
            engine.rules.ask.ask(&reader, unit, &question);
            return question.movement_rules;
        }
    };
    try expectEqual(300, asked.of(&s, reaver).gap_clearance.?);
    try expectEqual(1, asked.of(&s, reaver).removes_size_max.?);
    try expectEqual(null, asked.of(&s, zealot).gap_clearance);
}

/// A Zealot of `models` Models loses its first or all; the Slayer, 10 inches off, may react.
fn seekBloodshed(models: u8, destroy_all: bool) !Point {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const slayer = try s.put(0, .slayer, .{ .at = &.{at(1000, 1000)} });
    const squad: []const Point = &.{ at(1000, 2000), at(1200, 2000) };
    const zealot = try s.put(0, .zealot, .{ .at = squad[0..models] });
    var held = s.unitOf(zealot).*;
    held.model_count_starting = models;
    try s.replaceUnit(held);
    try s.deal(0, reaction_cards);
    try s.activation(.assault, 1);
    var stood: [2]engine.geometry.Circle = undefined;
    for (squad[0..models], 0..) |place, index| {
        stood[index] = .{ .centre = place, .radius = radiusOf(.zealot) };
    }
    const both = [_]engine.ModelIndex{ 0, 1 };
    try s.destroy(zealot, if (destroy_all) both[0..models] else both[0..1], true);
    try s.fire(.{ .supply_reduced = .{
        .unit = zealot,
        .owner = 0,
        .amount = 1,
        .stood = stood[0..models],
    } });
    try expect(windowOpen(&s));
    const react: engine.Command.React = .{
        .unit = slayer,
        .ability = .seek_bloodshed,
        .payment = &.{0},
    };
    const reacted = try s.command(0, .{ .react = react });
    try expect(reacted == .accepted);
    return positionOf(&s, slayer);
}

// A lone Slayer has Speed 8, so a 4 inch hop is not the bound.
test "Seek Bloodshed: the Slayer moves towards the friend that lost Supply, still there or gone" {
    const present = try seekBloodshed(2, false);
    try expect(present.y > 1000);
    try expect(present.y <= 1800);
    const gone = try seekBloodshed(1, true);
    try expectEqual(at(1000, 1800), gone);
}

test "Seek Bloodshed: not offered beyond 12 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try s.put(0, .slayer, .{ .at = &.{at(1000, 1000)} });
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 2500)} });
    try s.deal(0, reaction_cards);
    try s.activation(.assault, 1);
    try s.fire(.{ .supply_reduced = .{
        .unit = zealot,
        .owner = 0,
        .amount = 1,
        .stood = &.{.{ .centre = at(1000, 2500), .radius = radiusOf(.zealot) }},
    } });
    try expect(!windowOpen(&s));
}

test "Seek Bloodshed: a wiped out Unit is sought at the circle nearest the Slayer" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const slayer = try s.put(0, .slayer, .{ .at = &.{at(1000, 1000)} });
    // The first circle is not the nearest.
    const far = at(1900, 1900);
    const near = at(1000, 1900);
    const zealot = try s.put(0, .zealot, .{ .at = &.{ far, near } });
    var held = s.unitOf(zealot).*;
    held.model_count_starting = 2;
    try s.replaceUnit(held);
    try s.deal(0, reaction_cards);
    try s.activation(.assault, 1);
    try s.destroy(zealot, &.{ 0, 1 }, true);
    try s.fire(.{ .supply_reduced = .{
        .unit = zealot,
        .owner = 0,
        .amount = 2,
        .stood = &.{
            .{ .centre = far, .radius = radiusOf(.zealot) },
            .{ .centre = near, .radius = radiusOf(.zealot) },
        },
    } });
    const react: engine.Command.React = .{
        .unit = slayer,
        .ability = .seek_bloodshed,
        .payment = &.{0},
    };
    try expect(try s.command(0, .{ .react = react }) == .accepted);
    try expectEqual(at(1000, 1800), positionOf(&s, slayer));
}

fn useMicrofactory(r: *Reaver) !engine.StepResult {
    return r.s.use(.{ .unit = r.reaver, .ability = .microfactory, .payment = &.{ 0, 1 } });
}

/// Round 1: Scarab, then it is gone. Round 2 begins with the Reaver's Turn.
fn usedScarabLastRound(r: *Reaver) !void {
    try r.s.deal(0, reaction_cards);
    try expect(try r.summon(.scarab, .scarab) == .accepted);
    try r.declineMove();
    const scarab: engine.UnitId = @intCast(r.s.view().units.len);
    try r.s.destroy(scarab, &.{0}, true);
    try r.s.apply(.round_cleaned_up);
    try turn(&r.s, .movement, r.reaver);
}

test "Microfactory: Scarab is used again once, then used up again" {
    var r = try Reaver.init(&.{});
    defer r.s.deinit();
    try usedScarabLastRound(&r);
    try expectEqual(.ability_used_up, (try r.summon(.scarab, .scarab)).rejected);
    try expect(try useMicrofactory(&r) == .accepted);
    try expect(try r.summon(.scarab, .scarab) == .accepted);
    try r.declineMove();
    const scarab: engine.UnitId = @intCast(r.s.view().units.len);
    try r.s.destroy(scarab, &.{0}, true);
    try r.s.apply(.round_cleaned_up);
    try turn(&r.s, .movement, r.reaver);
    try expectEqual(.ability_used_up, (try r.summon(.scarab, .scarab)).rejected);
}

test "Microfactory: does not reopen Solarite Scarab" {
    var r = try Reaver.init(&.{.solarite_scarab});
    defer r.s.deinit();
    try r.s.deal(0, reaction_cards);
    try expect(try r.summon(.solarite_scarab, .solarite_scarab) == .accepted);
    try r.declineMove();
    const scarab: engine.UnitId = @intCast(r.s.view().units.len);
    try r.s.destroy(scarab, &.{0}, true);
    try r.s.apply(.round_cleaned_up);
    try turn(&r.s, .movement, r.reaver);
    try expect(try useMicrofactory(&r) == .accepted);
    const again = try r.summon(.solarite_scarab, .solarite_scarab);
    try expectEqual(.ability_used_up, again.rejected);
}

const token_radius = 50;
const spot = at(2000, 1800);

/// A Reaver with Shuttle in Reserves, player 0 to activate in the Movement Phase.
fn shuttleStart(s: *GameScenario) !engine.UnitId {
    s.sizeTokens(token_radius);
    try zones(s);
    const reaver = try s.unit(0, .reaver, 1, &.{.shuttle});
    _ = try s.put(1, .marine, .{ .at = &.{at(3500, 2500)} });
    return reaver;
}

fn shuttleUse(reaver: engine.UnitId, comptime where: Point) GameScenario.Use {
    return .{ .unit = reaver, .ability = .shuttle, .targets = &.{.{ .point = where }} };
}

test "Shuttle: from Reserves sets a Faction Indicator and ends the Activation" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const reaver = try shuttleStart(&s);
    try s.activation(.movement, 0);
    try expect(try s.use(shuttleUse(reaver, spot)) == .accepted);
    try expectEqual(1, s.view().tokens.len);
    try expectEqual(.faction_indicator, s.view().tokens[0].kind);
    try expectEqual(reaver, s.view().tokens[0].from_unit.?);
    try expect(!s.unitOf(reaver).onBattlefield());
    try expectEqual(1, s.view().decisionTop().?.activation.player);
}

test "Shuttle: refused within 10 inches of an Enemy Model, and without the upgrade" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const reaver = try shuttleStart(&s);
    try s.activation(.movement, 0);
    const reach = 1000 + token_radius + radiusOf(.marine);
    _ = try s.put(1, .marine, .{ .at = &.{at(spot.x + reach, spot.y)} });
    try expectEqual(.end_illegal, (try s.use(shuttleUse(reaver, spot))).rejected);
    var plain = GameScenario.init(terran_support.table);
    defer plain.deinit();
    plain.sizeTokens(token_radius);
    try zones(&plain);
    const bare = try plain.unit(0, .reaver, 1, &.{});
    try plain.activation(.movement, 0);
    try expectEqual(.not_eligible_now, (try plain.use(shuttleUse(bare, spot))).rejected);
}

/// The Shuttle's indicator stands, and the Round ends with the player asked.
fn shuttleAsked(s: *GameScenario, reaver: engine.UnitId) !void {
    try s.apply(.{ .token_added = .{
        .id = 0,
        .kind = .faction_indicator,
        .owner = 0,
        .from_unit = reaver,
        .circle = .{ .centre = spot, .radius = token_radius },
        .ability = .shuttle,
    } });
    try s.activation(.combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    try expect(s.view().decisionTop().? == .ability_input);
}

test "Shuttle: at the End of the Round the Reaver deploys base-to-base with the indicator" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const reaver = try shuttleStart(&s);
    try shuttleAsked(&s, reaver);
    const other = try s.put(0, .zealot, .{ .at = &.{at(500, 500)} });
    const beside = at(spot.x + token_radius + radiusOf(.reaver), spot.y);
    const wrong = try s.command(0, .{ .ability_input = .{
        .targets = &.{.{ .unit = other }},
        .path = .{ .to = beside },
    } });
    try expectEqual(.target_illegal, wrong.rejected);
    const deployed = try s.command(0, .{ .ability_input = .{
        .targets = &.{.{ .unit = reaver }},
        .path = .{ .to = beside },
    } });
    try expect(deployed == .accepted);
    try expectEqual(beside, s.unitOf(reaver).models[0].position);
}

test "Shuttle: declining leaves the Reaver in Reserves and the indicator goes" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const reaver = try shuttleStart(&s);
    try shuttleAsked(&s, reaver);
    try expect((try s.command(0, .{ .ability_input = .{ .decline = true } })) == .accepted);
    try expect(!s.unitOf(reaver).onBattlefield());
    try expectEqual(0, s.view().tokens.len);
}

test "A Unit in Reserves does not hear a passive that does not work there" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // Timed Life would remove a Scarab at the End of the Round, were it heard in Reserves.
    const scarab = try s.unit(0, .scarab, 1, &.{});
    _ = try s.put(1, .marine, .{ .at = &.{at(3500, 2500)} });
    try s.activation(.combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    try expect(!removed(&s, scarab));
}

const Blink = struct {
    s: GameScenario,
    slayer: engine.UnitId,
    enemy: engine.UnitId,
    other: engine.UnitId,

    /// A Slayer at (1000, 1000), an Enemy Marine straight above it and another to the side.
    fn init() !Blink {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const slayer = try s.put(0, .slayer, .{ .at = &.{at(1000, 1000)} });
        const enemy = try s.put(1, .marine, .{ .at = &.{at(1000, 3000)} });
        const other = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
        try s.deal(0, reaction_cards);
        try turn(&s, .movement, slayer);
        return .{ .s = s, .slayer = slayer, .enemy = enemy, .other = other };
    }

    fn blink(b: *Blink, to: Point, towards: ?engine.UnitId) !engine.StepResult {
        return b.s.use(.{
            .unit = b.slayer,
            .ability = .blink,
            .path = .{ .to = to, .towards = towards },
            .payment = &.{0},
        });
    }

    fn rate(b: *Blink, target: engine.UnitId) u8 {
        const stats = protoss_support.statsOf(&b.s, b.slayer, .particle_disruptors, target);
        return (stats catch unreachable).rate_of_attack;
    }
};

test "Bloodshard Blink: PLACE Directly Towards the Enemy Unit buffs RoA against it only" {
    var b = try Blink.init();
    defer b.s.deinit();
    const printed = b.rate(b.enemy);
    try expect(try b.blink(at(1000, 1600), b.enemy) == .accepted);
    try expectEqual(at(1000, 1600), positionOf(&b.s, b.slayer));
    try expectEqual(printed + 1, b.rate(b.enemy));
    try expectEqual(printed, b.rate(b.other));
}

test "Bloodshard Blink: any distance up to X along the line is Directly Towards" {
    var b = try Blink.init();
    defer b.s.deinit();
    try expect(try b.blink(at(1000, 1250), b.enemy) == .accepted);
}

test "Bloodshard Blink: an end off the line, a Friendly target and no ability are refused" {
    var b = try Blink.init();
    defer b.s.deinit();
    try expectEqual(.end_illegal, (try b.blink(at(1200, 1500), b.enemy)).rejected);
    const friend = try b.s.put(0, .zealot, .{ .at = &.{at(2500, 2500)} });
    try expectEqual(.target_illegal, (try b.blink(at(1000, 1600), friend)).rejected);
    const stalker = try b.s.put(0, .stalker, .{ .at = &.{at(500, 500)} });
    try b.s.decide(.{ .unit_turn = .{ .player = 0, .unit = stalker, .stage = .before_action } });
    const plain = try b.s.use(.{
        .unit = stalker,
        .ability = .blink,
        .path = .{ .to = at(500, 1100), .towards = b.enemy },
        .payment = &.{0},
    });
    try expectEqual(.not_eligible_now, plain.rejected);
}

test "Bloodshard Blink: a plain Blink is as before and buffs nothing" {
    var b = try Blink.init();
    defer b.s.deinit();
    const printed = b.rate(b.enemy);
    try expect(try b.blink(at(1200, 1500), null) == .accepted);
    try expectEqual(printed, b.rate(b.enemy));
}

/// A Scarab of player 0 that counts as summoned, as `Ctx.removeUnit` needs.
fn summonedScarab(s: *GameScenario, placed: GameScenario.Put) !engine.UnitId {
    const scarab = try s.put(0, .scarab, placed);
    var held = s.unitOf(scarab).*;
    // Any parent will do for the tests: the Unit is only ever removed.
    held.summoned_by = scarab;
    try s.replaceUnit(held);
    return scarab;
}

/// The Scarab left the battlefield and is not Destroyed: its Unit is gone.
fn removed(s: *GameScenario, unit: engine.UnitId) bool {
    return s.view().findUnit(unit) == null;
}

const all_ones: [32]engine.Event.DieFace = @splat(1);

/// How many attacks `unit` declared among `events`, and against whom (the last).
fn declaredBy(events: []const engine.Event, unit: engine.UnitId) ?engine.UnitId {
    var target: ?engine.UnitId = null;
    for (events) |event| {
        if (event == .attack_declared and event.attack_declared.unit == unit) {
            target = event.attack_declared.target;
        }
    }
    return target;
}

/// A Scarab at (1000, 1000); `ender` of `profile` stands `gap` away from its Base (1/100 inch)
/// and ends its Activation, for `owner`.
fn endsActivation(
    s: *GameScenario,
    scarab: engine.UnitId,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    gap: i32,
    dice: []const engine.Event.DieFace,
) !struct { unit: engine.UnitId, events: []const engine.Event } {
    _ = scarab;
    const x = 1000 + radiusOf(.scarab) + gap + radiusOf(profile);
    const unit = try s.put(owner, profile, .{ .at = &.{at(x, 1000)} });
    try s.forceDice(dice);
    try s.activation(.assault, owner);
    try s.apply(.{ .unit_activated = .{ .unit = unit } });
    try s.decide(.{ .unit_turn = .{ .player = owner, .unit = unit, .stage = .after_action } });
    const ended = try s.command(owner, .end_activation);
    return .{ .unit = unit, .events = ended.accepted };
}

fn detonates(owner: engine.PlayerId, profile: data.UnitProfileId, gap: i32) !bool {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const scarab = try summonedScarab(&s, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1 - owner, .zealot, .{ .at = &.{at(3500, 2500)} });
    const ended = try endsActivation(&s, scarab, owner, profile, gap, &all_ones);
    const struck = declaredBy(ended.events, scarab) == ended.unit;
    try expectEqual(struck, removed(&s, scarab));
    return struck;
}

test "Proximity Detonation: an Enemy Ground Unit ending its Activation within 2 inches" {
    try expect(try detonates(1, .marine, 150));
    try expect(!try detonates(1, .marine, 300));
    try expect(!try detonates(1, .raven, 150));
    try expect(!try detonates(0, .marine, 150));
}

/// Twelve hits, then saves that fail.
const hitting: [24]engine.Event.DieFace = blk: {
    var dice: [24]engine.Event.DieFace = @splat(1);
    @memset(dice[0..12], 6);
    break :blk dice;
};

fn damagedBy(events: []const engine.Event, unit: engine.UnitId) bool {
    for (events) |event| {
        if (event == .damage_dealt and event.damage_dealt.unit == unit) return true;
    }
    return false;
}

/// The Marine ends its Activation `gap` from the Scarab, which then strikes with hits.
fn strikeHurts(gap: i32) !bool {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const scarab = try summonedScarab(&s, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(0, .zealot, .{ .at = &.{at(3500, 2500)} });
    const ended = try endsActivation(&s, scarab, 1, .marine, gap, &hitting);
    try expectEqual(ended.unit, declaredBy(ended.events, scarab).?);
    try expect(removed(&s, scarab));
    return damagedBy(ended.events, ended.unit);
}

test "Proximity Detonation: the strike lands on a Unit within 2 inches, not in contact" {
    try expect(try strikeHurts(150));
}

test "Proximity Detonation: the strike lands on a Unit the Scarab is Engaged with" {
    try expect(try strikeHurts(0));
}

test "Proximity Detonation: the next Activation is asked once it has resolved" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const scarab = try summonedScarab(&s, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(0, .zealot, .{ .at = &.{at(3500, 2500)} });
    _ = try endsActivation(&s, scarab, 1, .marine, 150, &all_ones);
    try expectEqual(0, s.view().decisionTop().?.activation.player);
}

/// A Scarab that charges the Marine 2.5 inches off and ends in Base contact.
const Charged = struct { s: GameScenario, scarab: engine.UnitId, events: []const engine.Event };

fn scarabCharges() !Charged {
    var s = GameScenario.init(open_ground);
    errdefer s.deinit();
    const scarab = try summonedScarab(&s, .{ .at = &.{at(1000, 1000)} });
    const reach = radiusOf(.scarab) + 250 + radiusOf(.marine);
    const marine = try s.put(1, .marine, .{ .at = &.{at(1000 + reach, 1000)} });
    try s.activation(.assault, 0);
    try s.forceDice(&.{6});
    const declared = try s.command(0, try protoss_support.chargeAt(&s, scarab, marine));
    _ = declared.accepted;
    try s.forceDice(&all_ones);
    const moved = try s.command(0, .{ .charge_move = .{ .to = at(1250, 1000) } });
    return .{ .s = s, .scarab = scarab, .events = moved.accepted };
}

test "Explosive Charge: a successful Charge, then a Close Combat Attack, then removed" {
    var charged = try scarabCharges();
    defer charged.s.deinit();
    try expect(declaredBy(charged.events, charged.scarab) != null);
    try expect(removed(&charged.s, charged.scarab));
}

/// A Scarab charging two Marines it ends between, in contact with both; `gone` destroys the
/// first before the move. Who the Scarab then strikes, or null if no one.
fn chargesTwo(gone: bool) !?engine.UnitId {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const scarab = try summonedScarab(&s, .{ .at = &.{at(1000, 1000)} });
    const touching = radiusOf(.scarab) + radiusOf(.marine);
    const first = try s.put(1, .marine, .{ .at = &.{at(1250, 1000 - touching)} });
    const second = try s.put(1, .marine, .{ .at = &.{at(1250, 1000 + touching)} });
    try s.activation(.assault, 0);
    try s.forceDice(&.{6});
    const targets = try s.arena.allocator().dupe(engine.UnitId, &.{ first, second });
    _ = (try s.command(0, .{ .declare_charge = .{ .unit = scarab, .targets = targets } })).accepted;
    if (gone) try s.destroy(first, &.{0}, true);
    try s.forceDice(&all_ones);
    const moved = try s.command(0, .{ .charge_move = .{ .to = at(1250, 1000) } });
    try expect(moved == .accepted);
    try expect(removed(&s, scarab) or declaredBy(moved.accepted, scarab) == null);
    return declaredBy(moved.accepted, scarab);
}

test "Explosive Charge: strikes the first of two targets, or the next one standing" {
    const marines = [_]engine.UnitId{ 2, 3 };
    try expectEqual(marines[0], (try chargesTwo(false)).?);
    try expectEqual(marines[1], (try chargesTwo(true)).?);
}

test "Explosive Charge: the Scarab's own Close Combat Attack Action leaves it standing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const scarab = try s.put(0, .scarab, .{ .at = &.{at(1000, 1000)} });
    const reach = radiusOf(.scarab) + radiusOf(.marine);
    const marine = try s.put(1, .marine, .{ .at = &.{at(1000 + reach, 1000)} });
    try turn(&s, .combat, scarab);
    try s.forceDice(&all_ones);
    const struck = try s.command(0, .{ .close_combat_attack = .{
        .unit = scarab,
        .target = marine,
        .weapon = 0,
    } });
    try expect(struck == .accepted);
    try expect(s.unitOf(scarab).onBattlefield());
}

test "Proximity Detonation: Pylon Overwatch and the Scarab both resolve, then the next Activation" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const pylon = try pylonAt(&s, false);
    const scarab = try summonedScarab(&s, .{ .at = &.{at(1000, 1500)} });
    const x = 1000 + radiusOf(.scarab) + 150 + radiusOf(.marine);
    const marine = try s.put(1, .marine, .{ .at = &.{at(x, 1500)} });
    try s.deal(0, reaction_cards);
    try s.forceDice(&all_ones);
    try s.activation(.assault, 1);
    try s.apply(.{ .unit_activated = .{ .unit = marine } });
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = marine, .stage = .after_action } });
    const Striker = enum { pylon, scarab };
    var struck = std.EnumSet(Striker).empty;
    var first: ?Striker = null;
    var step = try s.command(1, .end_activation);
    for (0..6) |_| {
        if (step == .accepted) {
            if (declaredBy(step.accepted, scarab) != null) struck.insert(.scarab);
            if (declaredBy(step.accepted, pylon) != null) struck.insert(.pylon);
            // The Scarab waits for the Reaction window to be answered (R-213).
            if (first == null and struck.count() > 0) {
                first = if (struck.contains(.pylon)) .pylon else .scarab;
            }
        }
        const top = s.view().decisionTop().?;
        if (top == .activation) break;
        if (top != .reaction_window) break;
        step = try s.command(0, .{ .react = .{
            .unit = pylon,
            .ability = .pylon_overwatch,
            .payment = &.{0},
        } });
        if (step == .rejected) step = try s.command(top.reaction_window.player, .decline_reaction);
    }
    try expect(struck.contains(.pylon));
    try expect(struck.contains(.scarab));
    try expectEqual(Striker.pylon, first.?);
    try expect(removed(&s, scarab));
    // Every Unit has activated, so the Round turns over to who goes first next.
    try expect(s.view().decisionTop().? == .choice);
}

test "Bloodshard Monument and Seek Bloodshed ignore a lost token with no Supply" {
    var monument = GameScenario.init(open_ground);
    defer monument.deinit();
    _ = try pylonAt(&monument, false);
    const trooper = try monument.put(0, .zealot, .{ .at = &.{at(2600, 1500)} });
    try monument.deal(0, &.{
        .{ .card = .{ .faction = .nerazim } },
        .{ .card = .{ .tactical = .gateway }, .exhausted = true },
    });
    const none: engine.Trigger.SupplyReduced = .{
        .unit = trooper,
        .owner = 0,
        .amount = 0,
        .stood = &.{.{ .centre = at(2600, 1500), .radius = radiusOf(.zealot) }},
    };
    try monument.fire(.{ .supply_reduced = none });
    try expect(exhausted(&monument, 0, 1));

    var seek = GameScenario.init(open_ground);
    defer seek.deinit();
    _ = try seek.put(0, .slayer, .{ .at = &.{at(1000, 1000)} });
    const friend = try seek.put(0, .zealot, .{ .at = &.{at(1000, 2000)} });
    try seek.deal(0, reaction_cards);
    try seek.activation(.assault, 1);
    var zero = none;
    zero.unit = friend;
    zero.stood = &.{.{ .centre = at(1000, 2000), .radius = radiusOf(.zealot) }};
    try seek.fire(.{ .supply_reduced = zero });
    try expect(!windowOpen(&seek));
}
