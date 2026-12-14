//! Game tests: the abilities of `abilities/zerg/kerrigan.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const zerg_support = @import("zerg_support.zig");
const beginBileTurn = zerg_support.beginBileTurn;
const beginClawsTurn = zerg_support.beginClawsTurn;
const beginKitTurn = zerg_support.beginKitTurn;
const open_ground = zerg_support.open_ground;
const radius = zerg_support.radius;
const refusedBy = zerg_support.refusedBy;
const swarm = zerg_support.swarm;

fn evadeGranted(s: *GameScenario, defender: engine.UnitId, attacker: engine.UnitId) bool {
    const reader = s.reader();
    var question: engine.rules.question.Question = .{ .evade_granted = .{
        .defender = defender,
        .attacker = attacker,
        .attack_kind = .ranged,
    } };
    engine.rules.ask.ask(&reader, defender, &question);
    return question.evade_granted.granted;
}

fn evadeModifier(s: *GameScenario, defender: engine.UnitId, attacker: engine.UnitId) i16 {
    const reader = s.reader();
    var question: engine.rules.question.Question = .{ .evade_roll = .{
        .defender = defender,
        .attacker = attacker,
    } };
    engine.rules.ask.ask(&reader, defender, &question);
    return question.evade_roll.tally.modifier;
}

/// Kerrigan, and an enemy `gap` 1/100 inch from her Base.
fn grip(gap: i32) !?engine.Rejection {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    const x = 1000 + gap + radius(.kerrigan) + radius(.marine);
    const marine = try s.put(1, .marine, .{ .at = &.{at(x, 1000)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    const target: []const engine.Target = &.{.{ .unit = marine }};
    const refused = try refusedBy(&s, .{
        .unit = kerrigan,
        .ability = .crushing_grip,
        .targets = target,
        .payment = &.{0},
    });
    try expectEqual(refused == null, s.reader().activatedThisPhase(marine));
    return refused;
}

test "Mutating Carapace: Evade with +2 against the selected enemy alone" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    const chosen = try s.put(1, .marine, .{ .at = &.{at(1800, 1000)} });
    const other = try s.put(1, .marine, .{ .at = &.{at(1800, 1500)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    try beginClawsTurn(&s, .movement, 0);
    const use: engine.Command.UseAbility = .{
        .unit = kerrigan,
        .owner = .{ .unit = kerrigan },
        .ability = .mutating_carapace,
        .targets = &.{.{ .unit = far }},
        .payment = &.{swarm},
    };
    const refused = try s.command(0, .{ .use_ability = use });
    try expectEqual(.target_out_of_range, refused.rejected);

    var near = use;
    near.targets = &.{.{ .unit = chosen }};
    try expect((try s.command(0, .{ .use_ability = near })) == .accepted);
    try expect(evadeGranted(&s, kerrigan, chosen));
    try expectEqual(2, evadeModifier(&s, kerrigan, chosen));
    try expect(!evadeGranted(&s, kerrigan, other));
    try expectEqual(0, evadeModifier(&s, kerrigan, other));
}

test "Leaping Strike: an Unengaged Kerrigan is PLACED within 6 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try beginBileTurn(&s, .assault, 0);
    const owner: engine.AbilityOwner = .{ .unit = kerrigan };
    const far = try s.use(.{
        .unit = kerrigan,
        .owner = owner,
        .ability = .leaping_strike,
        .payment = if (owner == .unit) &.{swarm} else &.{},
        .path = .{ .to = at(1700, 1000) },
    });
    try expectEqual(.target_out_of_range, far.rejected);
    const leapt = try s.use(.{
        .unit = kerrigan,
        .owner = owner,
        .ability = .leaping_strike,
        .payment = if (owner == .unit) &.{swarm} else &.{},
        .path = .{ .to = at(1550, 1000) },
    });
    try expect(leapt == .accepted);
    try expectEqual(at(1550, 1000), s.unitOf(kerrigan).models[0].position);
}

test "Leaping Strike is not offered to an Engaged Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1180, 1000)} });
    try beginBileTurn(&s, .assault, 0);
    const listed = try engine.query.usableAbilities(
        s.arena.allocator(),
        s.view(),
        kerrigan,
    );
    for (listed) |option| try expect(option.ability != .leaping_strike);
}

test "Crushing Grip: an Enemy Unit within 12 inches counts as Activated this Phase" {
    try expectEqual(null, try grip(1200));
    try expectEqual(.target_out_of_range, try grip(1201));
}

test "Crushing Grip: refused for a friendly Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    const roach = try s.put(0, .roach, .{ .at = &.{at(1500, 1000)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    const target: []const engine.Target = &.{.{ .unit = roach }};
    const refused = try refusedBy(&s, .{
        .unit = kerrigan,
        .ability = .crushing_grip,
        .targets = target,
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, refused);
}

test "abilityTargets: Crushing Grip lists the enemy in range, and no one else" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    const near = try s.put(1, .marine, .{ .at = &.{at(1800, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    _ = try s.put(0, .roach, .{ .at = &.{at(1000, 1500)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    var aim: engine.query.PointAim = .{
        .unit = kerrigan,
        .owner = .{ .unit = kerrigan },
        .ability = .crushing_grip,
    };
    const found = try engine.query.abilityTargets(s.arena.allocator(), s.view(), aim);
    try std.testing.expectEqualSlices(engine.UnitId, &.{near}, found);
    // Not aimed at a Unit.
    aim.ability = .leaping_strike;
    const none = try engine.query.abilityTargets(s.arena.allocator(), s.view(), aim);
    try expectEqual(0, none.len);
}

test "an ability is listed only in its own Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1800, 1000)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    // Crushing Grip is a Movement Phase ability.
    for ([_]engine.Phase{ .movement, .assault }) |phase| {
        s.setPhase(phase);
        const listed = try engine.query.usableAbilities(s.arena.allocator(), s.view(), kerrigan);
        var found = false;
        for (listed) |option| found = found or option.ability == .crushing_grip;
        try expectEqual(phase == .movement, found);
    }
}
