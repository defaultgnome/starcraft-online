//! Game tests: the abilities of `abilities/terran/tauren_marine.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");
const zerg_support = @import("zerg_support.zig");
const accept = terran_support.accept;
const accepted = terran_support.accepted;
const armed_forces = terran_support.armed_forces;
const beginHeroTurn = terran_support.beginHeroTurn;
const damageOf = terran_support.damageOf;
const listed = terran_support.listed;
const open_ground = terran_support.open_ground;
const refusal = terran_support.refusal;
const sixes = terran_support.sixes;
const windowOpen = terran_support.windowOpen;

/// The Damage Pool after the Armour Roll.
fn failedSaves(events: []const engine.Event) ?u8 {
    for (events) |event| {
        if (event == .attack_pools and event.attack_pools.stage == .armour) {
            return event.attack_pools.damage;
        }
    }
    return null;
}

/// Four Marines fire on a Tauren Marine, every die hitting and every save failing.
fn volley(ride: bool) !u8 {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{
        at(1000, 1000), at(1000, 1150), at(1000, 1300), at(1000, 1450),
    } });
    const tauren = try s.put(1, .tauren_marine, .{ .at = &.{at(1800, 1200)} });
    try s.deal(1, &.{armed_forces});
    try s.activation(.assault, 0);
    try s.forceDice(&sixes);
    _ = try accepted(&s, 0, .{ .ranged_attack = .{
        .unit = marines,
        .weapon = 0,
        .target = tauren,
    } });
    try expect(windowOpen(&s));
    try s.forceDice(&terran_support.ones);
    const sent: engine.Command = if (ride)
        .{ .react = .{ .unit = tauren, .ability = .ride_the_lightning, .payment = &.{0} } }
    else
        .decline_reaction;
    return failedSaves(try accepted(&s, 1, sent)).?;
}

test "Ride The Lightning: TOUGH (2) for the Armour Roll it is used before" {
    try expectEqual(2, try volley(false) - try volley(true));
}

test "Power of the Horde: no Special Ability targets it in the Movement Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try s.put(0, .kerrigan, .{ .at = &.{at(1000, 1000)} });
    const tauren = try s.put(1, .tauren_marine, .{ .at = &.{at(1500, 1000)} });
    const marine = try s.put(1, .marine, .{ .at = &.{at(1500, 1500)} });
    try zerg_support.beginKitTurn(&s, .movement, .roach_warren);
    const grip: GameScenario.Use = .{
        .unit = kerrigan,
        .ability = .crushing_grip,
        .targets = &.{.{ .unit = tauren }},
        .payment = &.{0},
    };
    const refused = try zerg_support.refusedBy(&s, grip);
    try expectEqual(.target_illegal, refused.?);
    var other = grip;
    other.targets = &.{.{ .unit = marine }};
    try expectEqual(null, try zerg_support.refusedBy(&s, other));
}

test "Power of the Horde: only in the Movement Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tauren = try s.put(1, .tauren_marine, .{ .at = &.{at(1500, 1000)} });
    try s.activation(.movement, 0);
    try expect(s.reader().untargetable(tauren));
    try s.activation(.assault, 0);
    try expect(!s.reader().untargetable(tauren));
}

test "Black Party: every Unit within 4 inches, friend or enemy, counts as Activated" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tauren = try s.put(0, .tauren_marine, .{ .at = &.{at(1000, 1000)} });
    const friend = try s.put(0, .marine, .{ .at = &.{at(1300, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1000, 1300)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(2500, 1000)} });
    const turret = try s.put(1, .auto_turret, .{ .at = &.{at(1300, 1300)} });
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(&s, tauren, .movement);
    try accept(&s, .{ .unit = tauren, .ability = .black_party, .payment = &.{0} });
    const reader = s.reader();
    try expect(reader.activatedThisPhase(turret));
    try expect(reader.activatedThisPhase(friend));
    try expect(reader.activatedThisPhase(enemy));
    try expect(!reader.activatedThisPhase(far));
}

test "Black Party leaves a Tauren Marine alone: Power of the Horde" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tauren = try s.put(0, .tauren_marine, .{ .at = &.{at(1000, 1000)} });
    const rival = try s.put(1, .tauren_marine, .{ .at = &.{at(1000, 1300)} });
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(&s, tauren, .movement);
    try accept(&s, .{ .unit = tauren, .ability = .black_party, .payment = &.{0} });
    try expect(!s.reader().activatedThisPhase(rival));
}

const Dive = struct { s: GameScenario, target: engine.UnitId, tauren: engine.UnitId };

fn dive(to: engine.geometry.Point) !Dive {
    var s = GameScenario.init(open_ground);
    errdefer s.deinit();
    const tauren = try s.put(0, .tauren_marine, .{ .at = &.{at(1000, 1000)} });
    const target = try s.put(1, .roach, .{ .at = &.{at(1800, 1000)} });
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(&s, tauren, .assault);
    // Ten Impact Dice hit, and every save after them fails.
    try s.forceDice(&(sixes[0..10].* ++ terran_support.ones));
    try accept(&s, .{
        .unit = tauren,
        .ability = .stage_dive,
        .payment = &.{0},
        .path = .{ .to = to },
    });
    return .{ .s = s, .target = target, .tauren = tauren };
}

test "Stage Dive: PLACE (6), and MRRGLRLRL! when it ends Engaged" {
    var hit = try dive(at(1590, 1000));
    defer hit.s.deinit();
    try expectEqual(1590, hit.s.unitOf(hit.tauren).models[0].position.x);
    // Ten dice of 1 Damage on a 4 Hit Point Roach.
    try expect(!hit.s.reader().onBattlefield(hit.target));
}

test "Stage Dive: no IMPACT when it ends Unengaged" {
    var miss = try dive(at(1300, 1000));
    defer miss.s.deinit();
    try expectEqual(0, damageOf(&miss.s, miss.target));
    try expect(miss.s.reader().onBattlefield(miss.target));
}

test "Stage Dive: refused beyond 6 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tauren = try s.put(0, .tauren_marine, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(&s, tauren, .assault);
    try expect(try listed(&s, tauren, .stage_dive));
    try expectEqual(.target_out_of_range, try refusal(&s, .{
        .unit = tauren,
        .ability = .stage_dive,
        .payment = &.{0},
        .path = .{ .to = at(1700, 1000) },
    }));
}
