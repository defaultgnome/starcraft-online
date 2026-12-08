//! Game tests: the abilities of `abilities/zerg/hydralisk.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const zerg_support = @import("zerg_support.zig");
const Attacked = zerg_support.Attacked;
const added = zerg_support.added;
const beginBileTurn = zerg_support.beginBileTurn;
const beginClawsTurn = zerg_support.beginClawsTurn;
const carried = zerg_support.carried;
const open_ground = zerg_support.open_ground;
const swarm = zerg_support.swarm;

/// The Damage a Hydralisk takes from two failed saves, with or without the upgrade.
fn hydraliskDamage(upgrades: []const data.UpgradeId, instant: bool) !u16 {
    var a = try Attacked.init(.assault, .hydralisk, upgrades, .marine);
    defer a.s.deinit();
    try a.s.deal(0, &.{});
    if (instant) try a.s.apply(.{ .effect_added = .{
        .unit = Attacked.attacker,
        .effect = .{
            .source = .predation,
            .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .instant } },
        },
    } });
    try a.forceHits(2);
    _ = try a.attack(0);
    return a.damage();
}

/// The events of the Hydralisk's carapace being spent by an Armour Roll made now.
fn armourRoll(s: *GameScenario, unit: engine.UnitId) !usize {
    try s.notify(.{ .armour_roll = .{
        .unit = unit,
        .attacker = null,
        .amount = 2,
    } });
    return s.emitted().len;
}

test "Ancillary Carapace: TOUGH (1) on an Armour Roll, INSTANT or not" {
    for ([_]bool{ false, true }) |instant| {
        const plain = try hydraliskDamage(&.{}, instant);
        const hardened = try hydraliskDamage(&.{.ancillary_carapace}, instant);
        try expect(plain > 0);
        try expect(hardened < plain);
    }
}

test "R-118 Ancillary Carapace: once per Activation, once per Phase outside one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const hydra = try s.put(0, .hydralisk, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.ancillary_carapace},
    });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1700, 1000)} });
    try beginClawsTurn(&s, .assault, 1);
    try expectEqual(1, try armourRoll(&s, hydra));
    try expectEqual(0, try armourRoll(&s, hydra));
    // An Activation starts, of either player.
    try s.apply(.{ .unit_activated = .{ .unit = enemy } });
    try s.notify(.{ .activation_started = .{ .unit = enemy } });
    try expectEqual(1, try armourRoll(&s, hydra));
    try expectEqual(0, try armourRoll(&s, hydra));
    try s.apply(.{ .unit_activated = .{ .unit = hydra } });
    try s.notify(.{ .activation_started = .{ .unit = hydra } });
    try expectEqual(1, try armourRoll(&s, hydra));
    // Outside again, in the same Phase: already used there.
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(0, try armourRoll(&s, hydra));
}

test "R-123 R-142 Lunge: after a shot at a friend within 10 inches, Move Towards" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const hydralisk = try s.put(0, .hydralisk, .{ .at = &.{at(1000, 1500)} });
    const friend = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const attacker = try s.put(1, .marine, .{ .at = &.{at(2000, 1500)} });
    try beginBileTurn(&s, .assault, 1);
    const shot = try s.command(1, .{ .ranged_attack = .{
        .unit = attacker,
        .target = friend,
        .weapon = 0,
    } });
    try expect(shot == .accepted);
    const top = s.view().decisionTop().?;
    try expectEqual(.attack_resolved, std.meta.activeTag(top.reaction_window.trigger));
    const lunged = try s.command(0, .{ .react = .{
        .unit = hydralisk,
        .ability = .lunge,
        .payment = &.{swarm},
    } });
    try expect(lunged == .accepted);
    try expect(s.unitOf(hydralisk).models[0].position.x > 1000);
}

test "Grooved Spines: Needle Spines gains LONG RANGE (16 inches)" {
    const slot = carried(.hydralisk, .grooved_spines, .needle_spines);
    try expectEqual(1, added(slot).len);
    try expectEqual(16, added(slot)[0].long_range_inches);
}
