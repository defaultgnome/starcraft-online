//! Game tests: the abilities of `abilities/zerg/roach.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const ravager_radius = engine.geometry.baseRadiusFromMillimetres(50);
const GameScenario = engine.GameScenario;
const zerg_support = @import("zerg_support.zig");
const Attacked = zerg_support.Attacked;
const beginClawsTurn = zerg_support.beginClawsTurn;
const beginCocoonTurn = zerg_support.beginCocoonTurn;
const beginKitTurn = zerg_support.beginKitTurn;
const beginSpeedTurn = zerg_support.beginSpeedTurn;
const beside = zerg_support.beside;
const burrowed = zerg_support.burrowed;
const carried = zerg_support.carried;
const expectAccepted = zerg_support.expectAccepted;
const forceField = zerg_support.forceField;
const listed = zerg_support.listed;
const morph = zerg_support.morph;
const move = zerg_support.move;
const moveRules = zerg_support.moveRules;
const open_ground = zerg_support.open_ground;
const radius = zerg_support.radius;
const refusedBy = zerg_support.refusedBy;
const roach_radius = zerg_support.roach_radius;
const statsOf = zerg_support.statsOf;
const statuses = zerg_support.statuses;
const swarm = zerg_support.swarm;

/// The Roach's Damage after it is Activated with 3 on it.
fn activatedDamage(phase: engine.Phase, underground: bool) !u16 {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    if (underground) try s.apply(.{ .status_changed = .{
        .unit = roach,
        .status = .burrowed,
        .on = true,
    } });
    try s.apply(.{ .damage_added = .{ .unit = roach, .amount = 3, .non_lethal = true } });
    try beginClawsTurn(&s, phase, 0);
    const result = try s.command(0, .{ .hold = .{ .unit = roach } });
    try expect(result == .accepted);
    return s.unitOf(roach).damage;
}

test "Debilitating Saliva: DEBUFF Hit (1) on the shooting Unit's Ranged Weapons" {
    var a = try Attacked.init(.assault, .zergling, &.{}, .marine);
    defer a.s.deinit();
    try a.hold(swarm);
    const vile = try a.s.put(0, .vile, .{ .at = &.{at(1700, 1500)} });
    const ranged = (try statsOf(&a.s, Attacked.attacker, .assault, Attacked.victim)).hit;
    const melee = (try statsOf(&a.s, Attacked.attacker, .combat, Attacked.victim)).hit;
    _ = try a.attack(0);
    try expect(a.window() != null);

    try expect((try a.react(vile, .debilitating_saliva, &.{swarm})) == .accepted);
    const after = try statsOf(&a.s, Attacked.attacker, .assault, Attacked.victim);
    try expectEqual(ranged + 1, after.hit);
    const claws = try statsOf(&a.s, Attacked.attacker, .combat, Attacked.victim);
    try expectEqual(melee, claws.hit);
}

test "Debilitating Saliva does not answer a shooter beyond 8 inches" {
    var a = try Attacked.init(.assault, .zergling, &.{}, .marine);
    defer a.s.deinit();
    try a.hold(swarm);
    _ = try a.s.put(0, .vile, .{ .at = &.{at(3000, 1000)} });
    _ = try a.attack(0);
    try expectEqual(null, a.window());
}

test "Regeneration: HEAL (2) when a Burrowed Unit becomes Activated" {
    try expectEqual(1, try activatedDamage(.assault, true));
    try expectEqual(3, try activatedDamage(.assault, false));
    // The card prints it in the Assault Phase.
    try expectEqual(3, try activatedDamage(.movement, true));
}

test "R-165 every variant of the Roach is a Roach Unit, and no other Unit is" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const viles = try s.put(0, .vile, .{ .at = &.{ at(2000, 1500), at(2000, 1630) } });
    const marines = try s.put(0, .marine, .{ .at = &.{ at(1000, 500), at(1000, 630) } });
    try beginCocoonTurn(&s);
    try expect(try listed(&s, viles));
    try expect(!try listed(&s, marines));
    const refused = try morph(&s, marines, 1, at(1000 - roach_radius - ravager_radius, 500));
    try expectEqual(.target_illegal, refused.rejected);
    try expectAccepted(try morph(&s, viles, 1, beside));
}

test "Tunneling Claws: BURROWED, it keeps the Status and passes through bases" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.unit(0, .roach, 1, &.{.tunneling_claws});
    try s.place(roach, &.{at(1000, 1000)});
    try expect(!moveRules(&s, roach).through_units);
    try s.apply(.{ .status_changed = .{ .unit = roach, .status = .burrowed, .on = true } });
    try expect(moveRules(&s, roach).through_units);
    try expect(moveRules(&s, roach).keeps_burrowed);
}

test "Tunneling Claws: a BURROWED Roach moves through bases and stays BURROWED" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.unit(0, .roach, 1, &.{.tunneling_claws});
    try s.place(roach, &.{at(1000, 1000)});
    _ = try s.put(1, .marine, .{ .at = &.{ at(1000, 1250), at(870, 1250), at(1130, 1250) } });
    try s.apply(.{ .status_changed = .{ .unit = roach, .status = .burrowed, .on = true } });
    try forceField(&s, at(700, 1000));
    try beginSpeedTurn(&s, .movement);
    // FAQ: a Force Field is terrain, and the way round it is longer than 7 inches.
    try expectEqual(.path_blocked, (try move(&s, roach, at(350, 1000))).rejected);
    try expect((try move(&s, roach, at(1000, 1500))) == .accepted);
    try expectEqual(at(1000, 1500), s.reader().unit(roach).models[0].position);
    try expect(s.reader().unit(roach).statuses.burrowed);
}

test "Burrow: an Unengaged Unit gains the Burrowed Status, and HIDDEN with it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    try expectEqual(null, try refusedBy(&s, .{
        .unit = roach,
        .ability = .burrow,
        .payment = &.{ 0, 1 },
    }));
    try expect(statuses(&s, roach).burrowed);
    try expect(statuses(&s, roach).hidden);
}

test "Burrow: a Burrowed Unit loses the Status" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    try burrowed(&s, roach);
    try beginKitTurn(&s, .movement, .roach_warren);
    try expectEqual(null, try refusedBy(&s, .{
        .unit = roach,
        .ability = .burrow,
        .payment = &.{ 0, 1 },
    }));
    try expect(!statuses(&s, roach).burrowed);
    try expect(!statuses(&s, roach).hidden);
}

test "Burrow: refused while Engaged, and with a target" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const marine = try s.put(1, .marine, .{
        .at = &.{at(1000 + radius(.roach) + radius(.marine), 1000)},
    });
    try beginKitTurn(&s, .movement, .roach_warren);
    const aimed: []const engine.Target = &.{.{ .unit = marine }};
    try expectEqual(
        .target_illegal,
        try refusedBy(&s, .{
            .unit = roach,
            .ability = .burrow,
            .targets = aimed,
            .payment = &.{ 0, 1 },
        }),
    );
    try expectEqual(
        .unit_engaged,
        try refusedBy(&s, .{ .unit = roach, .ability = .burrow, .payment = &.{ 0, 1 } }),
    );
    try expect(!statuses(&s, roach).burrowed);
}

test "Hydriodic Bile: Acid Saliva gains Surge Type Light and S Dice D3+1" {
    const slot = carried(.roach, .hydriodic_bile, .acid_saliva);
    try std.testing.expectEqualSlices(data.CombatTag, &.{.light}, slot.weapon.surge_tags);
    try expectEqual(.d3_plus_1, slot.weapon.surge_dice.?);
}
