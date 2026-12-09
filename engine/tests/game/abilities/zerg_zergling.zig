//! Game tests: the abilities of `abilities/zerg/zergling.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const zerg_support = @import("zerg_support.zig");
const added = zerg_support.added;
const beginBileTurn = zerg_support.beginBileTurn;
const beginClawsTurn = zerg_support.beginClawsTurn;
const beginSpeedTurn = zerg_support.beginSpeedTurn;
const bile_cards = zerg_support.bile_cards;
const carried = zerg_support.carried;
const charging = zerg_support.charging;
const declare = zerg_support.declare;
const distance = zerg_support.distance;
const forceField = zerg_support.forceField;
const impactModifier = zerg_support.impactModifier;
const move = zerg_support.move;
const moveRules = zerg_support.moveRules;
const open_ground = zerg_support.open_ground;
const setToken = zerg_support.setToken;
const speed_chamber = zerg_support.speed_chamber;
const statsOf = zerg_support.statsOf;
const swarm = zerg_support.swarm;
const thinned = zerg_support.thinned;
const useOwn = zerg_support.useOwn;

const size_4_block: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{.{
    .kind = .platform,
    .size = 4,
    .footprint = &.{ at(1200, 500), at(1400, 500), at(1400, 1500), at(1200, 1500) },
}} };

/// Passes over Pneumatized Carapace, whose window every Charge Roll here opens.
fn declinePneumatized(s: *GameScenario) !void {
    while (s.view().decisionTop().? == .reaction_window) {
        try expect((try s.command(0, .decline_reaction)) == .accepted);
    }
}

test "Debilitating Claws: an enemy it damages gets DEBUFF Hit (1) on every weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const vileling = try s.put(0, .vileling, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1150, 1000)} });
    try beginClawsTurn(&s, .combat, 0);
    const ranged = (try statsOf(&s, enemy, .assault, vileling)).hit;
    const melee = (try statsOf(&s, enemy, .combat, vileling)).hit;
    const faces = try s.arena.allocator().alloc(engine.Event.DieFace, 40);
    @memset(faces, 1);
    // Both dice of the Claws hit; no save is made.
    @memset(faces[0..2], 6);
    try s.forceDice(faces);

    const result = try s.command(0, .{ .close_combat_attack = .{
        .unit = vileling,
        .target = enemy,
        .weapon = 0,
    } });
    try expect(result == .accepted);
    try expect(s.unitOf(enemy).damage > 0);
    try expectEqual(ranged + 1, (try statsOf(&s, enemy, .assault, vileling)).hit);
    try expectEqual(melee + 1, (try statsOf(&s, enemy, .combat, vileling)).hit);
}

test "Metabolic Boost: the Charge Roll is 2D6 and the higher counts" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const charge = try charging(&s, .zergling);
    try useOwn(&s, charge.charger, .metabolic_boost);
    try declare(&s, charge, &.{ 2, 5 });
    try declinePneumatized(&s);
    try expectEqual(900, distance(&s));
}

test "Leap: 2 is added to the Charge Distance" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const charge = try charging(&s, .kerrigan_swarm_raptor);
    try useOwn(&s, charge.charger, .leap);
    try declare(&s, charge, &.{3});
    try declinePneumatized(&s);
    try expectEqual(1000, distance(&s));
}

test "FAQ Adrenal Overload, Extended Claws and Malevolent Matriarch stack to +3" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const charge = try charging(&s, .raptor);
    // A Source of Creep within 6 inches.
    _ = try s.put(0, .bile_launcher, .{ .at = &.{at(1000, 1400)} });
    try useOwn(&s, charge.charger, .adrenal_overload);
    const claws = try s.use(.{
        .unit = charge.charger,
        .owner = .{ .card = speed_chamber },
        .ability = .extended_claws,
    });
    try expect(claws == .accepted);
    try expectEqual(2, impactModifier(&s, charge));
    try declare(&s, charge, &.{6});
    try declinePneumatized(&s);
    try expectEqual(3, impactModifier(&s, charge));
}

test "Raptor Strain: passes IMPASSABLE up to Size 4 and needs no ACCESS POINTS" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raptors = try s.put(0, .raptor, .{ .at = &.{at(1000, 1000)} });
    const rules = moveRules(&s, raptors);
    try expectEqual(4, rules.passes_size_max);
    try expect(rules.ignores_access_points);
    try expect(!rules.through_units);
}

test "Raptor Strain: a Raptor moves over a Size 4 block, not through a Force Field" {
    var s = GameScenario.init(size_4_block);
    defer s.deinit();
    const raptor = try s.put(0, .raptor, .{ .at = &.{at(1000, 1000)} });
    try forceField(&s, at(560, 1000));
    try beginSpeedTurn(&s, .movement);
    // FAQ: the way round the Force Field is longer than the lone Raptor's 9 inches.
    try expectEqual(.path_blocked, (try move(&s, raptor, at(120, 1000))).rejected);
    try expect((try move(&s, raptor, at(1600, 1000))) == .accepted);
    try expectEqual(at(1600, 1000), s.reader().unit(raptor).models[0].position);
}

test "Zergling Reconstitution: RESPAWN (2), or RESPAWN (3) ON CREEP" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const dry = try thinned(&s, .swarmling, 12, &.{ at(1000, 1000), at(1000, 1100) });
    const wet = try thinned(&s, .swarmling, 12, &.{ at(2500, 1000), at(2500, 1100) });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2500)} });
    _ = try setToken(&s, .creep_tumor, .spawn_creep_tumor, 0, null, at(2700, 1000));
    try beginBileTurn(&s, .movement, 0);
    const on_dry = try s.use(.{
        .unit = dry,
        .ability = .zergling_reconstitution,
        .payment = &.{swarm},
    });
    try expect(on_dry == .accepted);
    try expectEqual(4, s.unitOf(dry).models.len);
    try beginBileTurn(&s, .movement, 0);
    try s.deal(0, bile_cards);
    const on_wet = try s.use(.{
        .unit = wet,
        .ability = .zergling_reconstitution,
        .payment = &.{swarm},
    });
    try expect(on_wet == .accepted);
    try expectEqual(5, s.unitOf(wet).models.len);
}

test "Adrenal Glands: Claws and Shredding Claws gain PRECISION (2)" {
    const claws = carried(.zergling, .adrenal_glands, .claws);
    try expectEqual(1, added(claws).len);
    try expectEqual(2, added(claws)[0].precision);
}
