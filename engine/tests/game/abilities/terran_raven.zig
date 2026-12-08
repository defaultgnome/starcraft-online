//! Game tests: the abilities of `abilities/terran/raven.zig`.

const std = @import("std");
const engine = @import("engine");
const asking = engine.rules.ask;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const questions = engine.rules.question;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");
const accept = terran_support.accept;
const armed_forces = terran_support.armed_forces;
const begin = terran_support.begin;
const beginHeroTurn = terran_support.beginHeroTurn;
const fromLeft = terran_support.fromLeft;
const listed = terran_support.listed;
const movementTurn = terran_support.movementTurn;
const open_ground = terran_support.open_ground;
const proxy = terran_support.proxy;
const radius = terran_support.radius;
const seat = terran_support.seat;
const table = terran_support.table;

/// A Raven with Seeker Missile that has selected `enemy` in the Movement Phase.
fn seek(s: *GameScenario, raven: engine.UnitId, enemy: engine.UnitId) !void {
    try s.deal(0, &.{proxy});
    try beginHeroTurn(s, raven, .movement);
    var used = GameScenario.Use{ .unit = raven, .ability = .seeker_missile };
    used.targets = try s.arena.allocator().dupe(engine.Target, &.{.{ .unit = enemy }});
    used.payment = &.{0};
    try accept(s, used);
}

/// Both players pass: the second pass is the End of the Phase.
fn endPhase(s: *GameScenario, phase: engine.Phase) !void {
    s.clearPending();
    try s.phase(1, phase);
    s.passed(1);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect(try s.command(0, .pass) == .accepted);
}

test "Seeker Missile: HITS 4 (2) at the End of the Assault Phase, Within 8\" of the Raven" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.seeker_missile},
    });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(1700, 1000)} });
    try seek(&s, raven, enemy);
    try expectEqual(0, s.unitOf(enemy).damage);
    // Every Armour Roll fails: four Hits of 2 Damage.
    try s.forceDice(&.{ 1, 1, 1, 1 });
    try endPhase(&s, .assault);
    try expectEqual(8, s.unitOf(enemy).damage);
}

test "Seeker Missile: a far Unit that is not Stationary suffers nothing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.seeker_missile},
    });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(2100, 1000)} });
    try seek(&s, raven, enemy);
    // Moved out of 8", but still within the 12" it was selected at.
    try s.forceDice(&.{ 1, 1, 1, 1 });
    try endPhase(&s, .assault);
    try expectEqual(0, s.unitOf(enemy).damage);
}

test "Seeker Missile FAQ: a Stationary Unit is hit after the Raven is destroyed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.seeker_missile},
    });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(2100, 1000)} });
    try seek(&s, raven, enemy);
    try s.apply(.{ .status_changed = .{ .unit = enemy, .status = .stationary, .on = true } });
    try s.destroy(raven, &.{0}, false);
    s.clearPending();
    try s.forceDice(&.{ 1, 1, 1, 1 });
    try endPhase(&s, .assault);
    try expectEqual(8, s.unitOf(enemy).damage);
}

test "Seeker Missile: an Engaged target may roll Evade against the Hits" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.seeker_missile},
    });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(1700, 1000)} });
    try seek(&s, raven, enemy);
    const reader = s.reader();
    var question: questions.Question = .{ .evade_granted = .{
        .defender = enemy,
        .attacker = raven,
        .attack_kind = .hits,
    } };
    asking.ask(&reader, enemy, &question);
    try expect(!question.evade_granted.granted);
    _ = try s.put(0, .marine, .{ .at = &.{at(1880, 1000)} });
    const engaged = s.reader();
    asking.ask(&engaged, enemy, &question);
    try expect(question.evade_granted.granted);
}

test "Corvid Reactor R-120: 1 CP off the first ability, aimed at the closest Enemy Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.corvid_reactor},
    });
    const closest = try s.put(1, .zergling, .{ .at = &.{at(1600, 1000)} });
    const tied = try s.put(1, .zergling, .{ .at = &.{at(400, 1000)} });
    const farther = try s.put(1, .zergling, .{ .at = &.{at(1000, 1900)} });
    try beginHeroTurn(&s, raven, .movement);
    var used = GameScenario.Use{ .unit = raven, .ability = .anti_armour_missile };
    used.targets = &.{.{ .unit = farther }};
    try expect(try s.use(used) == .rejected);
    used.targets = &.{.{ .unit = tied }};
    try expect(try listed(&s, raven, .anti_armour_missile));
    try accept(&s, used);
    _ = closest;
}

test "Corvid Reactor: no discount is listed when the closest enemy cannot be selected" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.corvid_reactor},
    });
    // Beyond the Raven's own Detection, so it stays HIDDEN and cannot be selected.
    const closest = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    _ = try s.put(1, .zergling, .{ .at = &.{at(1000, 2000)} });
    try beginHeroTurn(&s, raven, .movement);
    try expect(try listed(&s, raven, .anti_armour_missile));
    try s.apply(.{ .status_changed = .{ .unit = closest, .status = .hidden, .on = true } });
    try expect(!try listed(&s, raven, .anti_armour_missile));
}

test "R-139 Corvid Reactor: the first Special Ability of the Round spends it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{ .corvid_reactor, .seeker_missile },
    });
    const closest = try s.put(1, .zergling, .{ .at = &.{at(1600, 1000)} });
    const farther = try s.put(1, .zergling, .{ .at = &.{at(1000, 1900)} });
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(&s, raven, .movement);
    var first = GameScenario.Use{ .unit = raven, .ability = .anti_armour_missile };
    first.targets = &.{.{ .unit = farther }};
    first.payment = &.{0};
    try accept(&s, first);
    var second = GameScenario.Use{ .unit = raven, .ability = .seeker_missile };
    second.targets = &.{.{ .unit = closest }};
    try expect(try s.use(second) == .rejected);
}

test "Internal Tech Module: the Raven Deploys from a side edge, never Within 8\" of an enemy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    const raven = try s.unit(0, .raven, 1, &.{.internal_tech_module});
    const plain = try s.unit(0, .raven, 1, &.{});
    const raven_radius = engine.geometry.baseRadiusFromMillimetres(40);
    // 8 inches from the Raven's Base at (300, 1500).
    _ = try s.put(1, .marine, .{ .at = &.{at(300 + 800 + raven_radius + radius, 1500)} });
    var command = fromLeft(plain, at(299, 1500), .{ .unit = plain });
    command.deploy.from = at(-raven_radius, 1500);
    try expectEqual(.not_eligible_now, (try s.command(0, command)).rejected);
    command = fromLeft(raven, at(300, 1500), .{ .unit = raven });
    command.deploy.from = at(-raven_radius, 1500);
    try expectEqual(.deploy_refused, (try s.command(0, command)).rejected);
    command.deploy.to = at(299, 1500);
    try expect(try s.command(0, command) == .accepted);
    try expect(s.unitOf(raven).onBattlefield());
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
