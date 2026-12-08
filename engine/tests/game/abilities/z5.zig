//! Game tests: the abilities of batch Z5.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const Question = engine.characteristics.Question;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Card 0 pays; the others own the abilities under test.
const zerg_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .zerg_swarm } },
    .{ .card = .{ .tactical = .evolution_chamber } },
    .{ .card = .{ .tactical = .overseer } },
    .{ .card = .{ .creep = .malignant_creep } },
};
const swarm = 0;
const chamber = 1;
const overseer = 2;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), &.{});
    try s.place(id, positions);
    return id;
}

fn turn(s: *GameScenario, phase: engine.Phase) !void {
    s.state.public.players[0].cards = zerg_cards;
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = 0 } });
}

fn use(
    s: *GameScenario,
    unit: engine.UnitId,
    owner: engine.AbilityOwner,
    ability: data.AbilityId,
    option: u8,
) !engine.StepResult {
    return s.command(0, .{ .use_ability = .{
        .unit = unit,
        .owner = owner,
        .ability = ability,
        .targets = &.{},
        .payment = if (owner == .unit) &.{swarm} else &.{},
        .option = option,
    } });
}

fn useOwn(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !void {
    try expect((try use(s, unit, .{ .unit = unit }, ability, 0)) == .accepted);
}

const Charge = struct { charger: engine.UnitId, target: engine.UnitId };

/// A two-Model charger and a Marauder 5 inches ahead, in the Assault Phase.
fn charging(s: *GameScenario, profile: data.UnitProfileId) !Charge {
    const charger = try put(s, 0, profile, &.{ at(1000, 1000), at(860, 1000) });
    const target = try put(s, 1, .marauder, &.{at(1500, 1000)});
    try turn(s, .assault);
    return .{ .charger = charger, .target = target };
}

fn declare(s: *GameScenario, charge: Charge, dice: []const engine.Event.DieFace) !void {
    try s.forceDice(dice);
    const declared = try s.command(0, .{ .declare_charge = .{
        .unit = charge.charger,
        .targets = &.{charge.target},
    } });
    try expect(declared == .accepted);
}

/// Passes over Pneumatized Carapace, whose window every Charge Roll here opens.
fn declinePneumatized(s: *GameScenario) !void {
    while (s.state.public.decisionTop().? == .reaction_window) {
        try expect((try s.command(0, .decline_reaction)) == .accepted);
    }
}

/// The Charge Roll Distance the charger is asked to move.
fn distance(s: *GameScenario) u32 {
    return s.state.public.decisionTop().?.charge_move.distance;
}

fn impactModifier(s: *GameScenario, charge: Charge) i16 {
    const reader = s.reader();
    var question: Question = .{ .impact = .{
        .attacker = charge.charger,
        .target = charge.target,
    } };
    engine.characteristics.ask(&reader, charge.charger, &question);
    return question.impact.hit.modifier;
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

test "FAQ Adrenal Overload, Extended Claws and Malevolent Matriarch stack to +3" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const charge = try charging(&s, .raptor);
    // A Source of Creep within 6 inches.
    _ = try put(&s, 0, .bile_launcher, &.{at(1000, 1400)});
    try useOwn(&s, charge.charger, .adrenal_overload);
    const claws = try use(&s, charge.charger, .{ .card = chamber }, .extended_claws, 0);
    try expect(claws == .accepted);
    try expectEqual(2, impactModifier(&s, charge));
    try declare(&s, charge, &.{6});
    try declinePneumatized(&s);
    try expectEqual(3, impactModifier(&s, charge));
}

test "Malevolent Matriarch gives nothing to a Charge declared off Creep" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const charge = try charging(&s, .raptor);
    try declare(&s, charge, &.{6});
    try expectEqual(0, impactModifier(&s, charge));
}

test "Extended Claws is refused for a Unit without IMPACT" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const launcher = try put(&s, 0, .bile_launcher, &.{at(1000, 1000)});
    try turn(&s, .assault);
    const refused = try use(&s, launcher, .{ .card = chamber }, .extended_claws, 0);
    try expectEqual(.target_illegal, refused.rejected);
}

fn moveRules(s: *GameScenario, unit: engine.UnitId) engine.characteristics.MovementRules {
    const reader = s.reader();
    var question: Question = .{ .movement_rules = .{ .unit = unit } };
    engine.characteristics.ask(&reader, unit, &question);
    return question.movement_rules;
}

test "Raptor Strain: passes IMPASSABLE up to Size 4 and needs no ACCESS POINTS" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raptors = try put(&s, 0, .raptor, &.{at(1000, 1000)});
    const rules = moveRules(&s, raptors);
    try expectEqual(4, rules.passes_size_max);
    try expect(rules.ignores_access_points);
    try expect(!rules.through_units);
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

const size_4_block: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{.{
    .kind = .platform,
    .size = 4,
    .footprint = &.{ at(1200, 500), at(1400, 500), at(1400, 1500), at(1200, 1500) },
}} };

fn forceField(s: *GameScenario, centre: Point) !void {
    try s.apply(.{ .token_added = .{
        .id = 1,
        .kind = .force_field,
        .owner = 1,
        .from_unit = null,
        .circle = .{ .centre = centre, .radius = 100 },
    } });
}

fn move(s: *GameScenario, unit: engine.UnitId, to: Point) !engine.StepResult {
    return s.command(0, .{ .move = .{ .unit = unit, .to = to } });
}

test "Raptor Strain: a Raptor moves over a Size 4 block, not through a Force Field" {
    var s = GameScenario.init(size_4_block);
    defer s.deinit();
    const raptor = try put(&s, 0, .raptor, &.{at(1000, 1000)});
    try forceField(&s, at(560, 1000));
    try turn(&s, .movement);
    // FAQ: the way round the Force Field is longer than the lone Raptor's 9 inches.
    try expectEqual(.path_blocked, (try move(&s, raptor, at(120, 1000))).rejected);
    try expect((try move(&s, raptor, at(1600, 1000))) == .accepted);
    try expectEqual(at(1600, 1000), s.reader().unit(raptor).models[0].position);
}

test "Tunneling Claws: a BURROWED Roach moves through bases and stays BURROWED" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.unit(0, .roach, 1, &.{.tunneling_claws});
    try s.place(roach, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{ at(1000, 1250), at(870, 1250), at(1130, 1250) });
    try s.apply(.{ .status_changed = .{ .unit = roach, .status = .burrowed, .on = true } });
    try forceField(&s, at(700, 1000));
    try turn(&s, .movement);
    // FAQ: a Force Field is terrain, and the way round it is longer than 7 inches.
    try expectEqual(.path_blocked, (try move(&s, roach, at(350, 1000))).rejected);
    try expect((try move(&s, roach, at(1000, 1500))) == .accepted);
    try expectEqual(at(1000, 1500), s.reader().unit(roach).models[0].position);
    try expect(s.reader().unit(roach).statuses.burrowed);
}

test "Biological Structure: immune to IMPACT" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{at(1000, 1000)});
    const launcher = try put(&s, 1, .bile_launcher, &.{at(1500, 1000)});
    const reader = s.reader();
    var question: Question = .{ .impact = .{ .attacker = roach, .target = launcher } };
    engine.characteristics.ask(&reader, launcher, &question);
    try expect(question.impact.immune);
}

const Brood = struct {
    zagara: engine.UnitId,
    ling: engine.UnitId,
    roach: engine.UnitId,
    enemy: engine.UnitId,
};

fn brood(s: *GameScenario) !Brood {
    const zagara = try put(s, 0, .zagara, &.{at(1000, 1000)});
    const ling = try put(s, 0, .zergling, &.{at(1000, 1600)});
    const roach = try put(s, 0, .roach, &.{at(1000, 2200)});
    const enemy = try put(s, 1, .marine, &.{at(3500, 1000)});
    try turn(s, .movement);
    return .{ .zagara = zagara, .ling = ling, .roach = roach, .enemy = enemy };
}

fn tough(s: *GameScenario, defender: engine.UnitId, attacker: engine.UnitId) u8 {
    const reader = s.reader();
    var question: Question = .{ .target_keywords = .{
        .defender = defender,
        .attacker = attacker,
    } };
    engine.characteristics.ask(&reader, defender, &question);
    return question.target_keywords.tough;
}

fn hasCritical(s: *GameScenario, attacker: engine.UnitId, target: engine.UnitId) !bool {
    const reader = s.reader();
    const carried = engine.targeting.loadoutOf(&reader, attacker);
    const stats = try engine.characteristics.weapon(&reader, attacker, &carried.slots()[0], target);
    for (stats.keywords) |keyword| {
        if (keyword == .critical_hit) return keyword.critical_hit == 1;
    }
    return false;
}

fn choose(s: *GameScenario, units: Brood, option: u8) !engine.StepResult {
    return use(s, units.zagara, .{ .unit = units.zagara }, .broodmother, option);
}

test "R-136 Broodmother reads the Size at each roll, not when used" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try brood(&s);
    const roach = units.roach;
    try s.apply(.{ .status_changed = .{ .unit = roach, .status = .burrowed, .on = true } });
    try expect((try choose(&s, units, 1)) == .accepted);
    try expect(!try hasCritical(&s, roach, units.enemy));
    try s.apply(.{ .status_changed = .{ .unit = roach, .status = .burrowed, .on = false } });
    try expect(try hasCritical(&s, roach, units.enemy));
}

test "Broodmother: the chosen effect reaches the friendly Units of its Size" {
    for (0..3) |option| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const units = try brood(&s);
        try expect((try choose(&s, units, @intCast(option))) == .accepted);
        const impact: Charge = .{ .charger = units.ling, .target = units.enemy };
        try expectEqual(@as(i16, if (option == 0) 1 else 0), impactModifier(&s, impact));
        try expectEqual(option == 1, try hasCritical(&s, units.roach, units.enemy));
        try expect(!try hasCritical(&s, units.zagara, units.enemy));
        try expectEqual(@as(u8, if (option == 2) 1 else 0), tough(&s, units.zagara, units.enemy));
        try expectEqual(0, tough(&s, units.roach, units.enemy));
    }
}

test "R-121 Broodmother refuses the effect of the previous Round, and ends with the Round" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try brood(&s);
    try expect((try choose(&s, units, 2)) == .accepted);
    try s.apply(.round_cleaned_up);
    try s.phase(2, .movement);
    try expectEqual(0, tough(&s, units.zagara, units.enemy));
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.target_illegal, (try choose(&s, units, 2)).rejected);
    try expect((try choose(&s, units, 0)) == .accepted);
}
