//! Game tests: targeting and the Ranged Attack.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const targeting = engine.targeting;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

const Dice = struct { hit: u32 = 0, long_range: u32 = 0 };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn assault(s: *GameScenario) !void {
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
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

fn fire(
    s: *GameScenario,
    unit: engine.UnitId,
    weapon: u8,
    target: engine.UnitId,
) !engine.StepResult {
    return s.command(0, .{ .ranged_attack = .{
        .unit = unit,
        .weapon = weapon,
        .target = target,
    } });
}

/// Attack Dice rolled by an accepted Batch; the defender then takes the default casualties.
fn batch(
    s: *GameScenario,
    unit: engine.UnitId,
    weapon: u8,
    target: engine.UnitId,
) !Dice {
    const result = try fire(s, unit, weapon, target);
    var rolled: Dice = .{};
    for (result.accepted) |event| {
        if (event != .dice_rolled) continue;
        const count: u32 = @intCast(event.dice_rolled.results.len);
        if (event.dice_rolled.purpose == .hit) rolled.hit += count;
        if (event.dice_rolled.purpose == .long_range_hit) rolled.long_range += count;
    }
    for (0..8) |_| {
        const top = s.state.public.decisionTop() orelse break;
        if (top != .casualties) break;
        _ = try s.command(1, .timeout);
    }
    return rolled;
}

fn check(
    s: *GameScenario,
    attacker: engine.UnitId,
    weapon: u8,
    target: engine.UnitId,
) !?engine.Rejection {
    const reader = s.reader();
    return targeting.checkTarget(&reader, attacker, weapon, target, null);
}

fn status(s: *GameScenario, unit: engine.UnitId, kind: engine.StatusKind) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = kind, .on = true } });
}

const Marines = struct {
    squad: engine.UnitId,
    queen: engine.UnitId,
    near: engine.UnitId,
    marker: engine.UnitId,
};

/// Rules p19-20: five C-14 Rifles, one of them out of Range of the last Zerglings, an AGG-12
/// (last Model) and a Rocket Launcher (the one before).
fn marinesOfPage19(s: *GameScenario) !Marines {
    const squad = try s.unit(0, .marine, 6, &.{ .agg_12, .rocket_launcher });
    try s.place(squad, &.{
        at(200, 1000),  at(1000, 1150), at(1000, 1300),
        at(1000, 1450), at(1000, 1600), at(1000, 1750),
    });
    const queen = try put(s, 1, .queen, &.{at(1800, 2000)});
    const near = try put(s, 1, .zergling, &.{ at(1800, 700), at(1900, 700), at(2000, 700) });
    const marker = try put(s, 1, .zergling, &.{ at(2200, 1300), at(2200, 1400) });
    try assault(s);
    return .{ .squad = squad, .queen = queen, .near = near, .marker = marker };
}

const c14 = 0;
const strike = 1;
const agg_12 = 2;
const rocket = 3;

test "p19 Marines fire three Batches at three targets, then the Activation ends" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try marinesOfPage19(&s);

    try expectEqual(Dice{ .hit = 2 }, try batch(&s, m.squad, agg_12, m.queen));
    try expectEqual(.in_action, s.state.public.decisionTop().?.unit_turn.stage);
    try expectEqual(Dice{ .hit = 4 }, try batch(&s, m.squad, rocket, m.near));
    // Only 4 of the 5 Marines with a C-14 are in Range.
    try expectEqual(Dice{ .hit = 8 }, try batch(&s, m.squad, c14, m.marker));

    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
    try expectEqual(.assault, s.state.public.findUnit(m.squad).?.activated_in.?);
    try expectEqual(0, s.state.resolving.len);
}

test "a weapon fires once, and the player may end the Ranged Attack early" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try marinesOfPage19(&s);
    _ = try batch(&s, m.squad, agg_12, m.queen);
    const again = try fire(&s, m.squad, agg_12, m.queen);
    try expectEqual(.weapon_already_fired, again.rejected);
    // R-060
    _ = try s.command(0, .end_activation);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "R-060 the Ranged Attack ends when no unfired weapon has a legal target" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, &.{at(1000, 1000)});
    const target = try put(&s, 1, .marauder, &.{at(1800, 1000)});
    try assault(&s);
    _ = try batch(&s, marines, c14, target);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "a weapon is refused out of its Phase, out of Range, unseen or against the wrong Tag" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, &.{at(1000, 1000)});
    const far = try put(&s, 1, .marauder, &.{at(2400, 1000)});
    const raven = try put(&s, 1, .raven, &.{at(1500, 1000)});
    const tank = try put(&s, 0, .siege_tank, &.{at(1000, 2000)});
    const friend = try put(&s, 0, .marine, &.{at(1000, 1500)});
    try assault(&s);
    try expectEqual(.weapon_wrong_phase, try check(&s, marines, strike, far));
    try expectEqual(.target_out_of_range, try check(&s, marines, c14, far));
    try expectEqual(.target_illegal, try check(&s, tank, 0, raven));
    try expectEqual(null, try check(&s, marines, c14, raven));
    try expectEqual(.target_illegal, try check(&s, marines, c14, friend));
    try expectEqual(.target_illegal, try check(&s, marines, c14, 99));
    try expectEqual(.not_eligible_now, try check(&s, marines, 7, far));
    const refused = try fire(&s, marines, c14, far);
    try expectEqual(.target_out_of_range, refused.rejected);
}

test "LONG RANGE Models roll apart, with their own Target Number" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const squad = try s.unit(0, .marine, 2, &.{.agg_12});
    try s.place(squad, &.{ at(1000, 1000), at(1000, 1200) });
    const target = try put(&s, 1, .marauder, &.{at(2700, 1200)});
    try assault(&s);
    try expectEqual(.target_out_of_range, try check(&s, squad, c14, target));
    try expectEqual(Dice{ .long_range = 2 }, try batch(&s, squad, 2, target));
}

test "HIDDEN Roaches are untargetable 5 inches away and targetable at 4" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, &.{at(1000, 1000)});
    const near = try put(&s, 1, .roach, &.{at(1500, 1000)});
    const far = try put(&s, 1, .roach, &.{at(1000, 1640)});
    try status(&s, near, .hidden);
    try status(&s, far, .hidden);
    try assault(&s);
    try expectEqual(null, try check(&s, marines, c14, near));
    try expectEqual(.target_not_visible, try check(&s, marines, c14, far));
}

test "engaged Marines only target the Zerglings they engage, PINPOINT or not" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, &.{at(1000, 1000)});
    const engaged = try put(&s, 1, .zergling, &.{at(1150, 1000)});
    const other = try put(&s, 1, .zergling, &.{at(1000, 1800)});
    const shooters = try put(&s, 0, .marine, &.{at(1600, 1000)});
    try assault(&s);
    try expectEqual(null, try check(&s, marines, c14, engaged));
    try expectEqual(.target_illegal, try check(&s, marines, c14, other));
    try expectEqual(.target_illegal, try check(&s, shooters, c14, engaged));
    for ([_]engine.UnitId{ marines, shooters }) |unit| {
        try s.apply(.{ .effect_added = .{ .unit = unit, .effect = .{
            .source = .stimpack,
            .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .pinpoint } },
        } } });
    }
    // R-084: PINPOINT shoots into combat, not out of it.
    try expectEqual(null, try check(&s, shooters, c14, engaged));
    try expectEqual(.target_illegal, try check(&s, marines, c14, other));
}

test "R-084 against an Engaged target only the Models in Range of a seen Model roll" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const shooters = try put(&s, 0, .marine, &.{ at(1600, 1000), at(3000, 1000) });
    const engaged = try put(&s, 1, .zergling, &.{at(1000, 1000)});
    _ = try put(&s, 0, .marine, &.{at(850, 1000)});
    try s.apply(.{ .effect_added = .{ .unit = shooters, .effect = .{
        .source = .stimpack,
        .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .pinpoint } },
    } } });
    try assault(&s);
    try expectEqual(Dice{ .hit = 2 }, try batch(&s, shooters, c14, engaged));
}

test "BULKY is refused while Engaged" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try put(&s, 0, .jim_raynor, &.{at(1000, 1000)});
    const engaged = try put(&s, 1, .zergling, &.{at(1150, 1000)});
    try assault(&s);
    try expectEqual(.unit_engaged, try check(&s, raynor, 0, engaged));
    try expectEqual(null, try check(&s, raynor, 1, engaged));
}

test "R-082 a Model that fired a weapon without SIDEARM fires no other such weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try put(&s, 0, .queen, &.{at(1000, 1000)});
    const ground = try put(&s, 1, .marauder, &.{at(1400, 1000)});
    const flyer = try put(&s, 1, .raven, &.{at(1000, 1500)});
    try assault(&s);
    try expectEqual(null, try check(&s, queen, 1, flyer));
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try exec.emit(.{ .attack_declared = .{
        .unit = queen,
        .weapon = 0,
        .target = ground,
        .spotter = null,
    } });
    try expectEqual(.weapon_already_fired, try check(&s, queen, 1, flyer));
}

test "the Disengage penalty and BURROWED forbid a Ranged Attack" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, &.{at(1000, 1000)});
    const roaches = try put(&s, 0, .roach, &.{at(1000, 1500)});
    const target = try put(&s, 1, .marauder, &.{at(1400, 1000)});
    try s.apply(.{ .disengaged = .{ .unit = marines, .penalty = true } });
    try status(&s, roaches, .burrowed);
    try assault(&s);
    try expectEqual(.not_eligible_now, try check(&s, marines, c14, target));
    try expectEqual(.not_eligible_now, try check(&s, roaches, 0, target));
}

const twin_cannon = 0;
const shock_cannon = 1;

test "SIEGE MODE swaps which Siege Tank cannon may be used" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try put(&s, 0, .siege_tank, &.{at(1000, 1000)});
    const target = try put(&s, 1, .marauder, &.{at(1800, 1000)});
    try assault(&s);
    try expectEqual(null, try check(&s, tank, twin_cannon, target));
    try expectEqual(.weapon_needs_siege_mode, try check(&s, tank, shock_cannon, target));
    try status(&s, tank, .siege_mode);
    try expectEqual(.not_eligible_now, try check(&s, tank, twin_cannon, target));
    try expectEqual(null, try check(&s, tank, shock_cannon, target));
    const refused = try fire(&s, tank, shock_cannon, target);
    try expectEqual(.template_not_supported, refused.rejected);
}

test "R-058 Coordinated Strike: Range, sight and casualties are measured from the spotter" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try put(&s, 0, .siege_tank, &.{at(200, 1000)});
    const spotters = try put(&s, 0, .marine, &.{ at(100, 2000), at(2800, 1000) });
    const target = try put(&s, 1, .marauder, &.{at(3600, 1000)});
    try status(&s, tank, .siege_mode);
    try assault(&s);
    const spotter: engine.Event.ModelRef = .{ .unit = spotters, .model = 1 };
    const reader = s.reader();
    const unmarked = try targeting.checkTarget(&reader, tank, shock_cannon, target, spotter);
    try expectEqual(.target_illegal, unmarked);
    try s.apply(.{ .effect_added = .{ .unit = spotters, .effect = .{
        .source = .coordinated_strike,
        .from_unit = tank,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    try expectEqual(.target_out_of_range, try check(&s, tank, shock_cannon, target));
    const aimed = try targeting.aim(&reader, tank, shock_cannon, target, spotter);
    try expect(std.meta.eql(aimed.aimed.acting_models[0], spotter));
    try expectEqual(1, aimed.aimed.acting_models.len);
    // Casualties are seen from the spotter alone, not from the tank.
    const attack: engine.Command.Attack = .{
        .unit = tank,
        .weapon = shock_cannon,
        .target = target,
        .spotter = spotter,
    };
    const resolution: engine.sequence.AttackResolution = .{
        .spec = engine.ranged_attack.specOf(attack, "Shock Cannon", aimed.aimed),
    };
    const removal = (try engine.sequence.casualtySpec(&reader, &resolution)).?;
    try expectEqual(1, removal.rule.visible_to.len);
    try expect(std.meta.eql(removal.rule.visible_to[0], spotter));
    // The other Model of the spotting Unit is too far from the target.
    const other: engine.Event.ModelRef = .{ .unit = spotters, .model = 0 };
    const away = try targeting.checkTarget(&reader, tank, shock_cannon, target, other);
    try expectEqual(.target_out_of_range, away);
    const absent: engine.Event.ModelRef = .{ .unit = spotters, .model = 9 };
    const none = try targeting.checkTarget(&reader, tank, shock_cannon, target, absent);
    try expectEqual(.target_illegal, none);
}

test "validTargets lists what may be shot, with the dice the Batch would roll" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try marinesOfPage19(&s);
    const arena = s.arena.allocator();
    const options = try engine.query.validTargets(arena, &s.state.public, m.squad, c14);
    for (options) |option| {
        if (option.unit == m.marker) try expectEqual(8, option.dice);
    }
    try expectEqual(3, options.len);
    const melee = try engine.query.validTargets(arena, &s.state.public, m.squad, strike);
    try expectEqual(0, melee.len);
    const upgraded = try engine.query.validTargets(arena, &s.state.public, m.squad, rocket);
    try expect(upgraded.len > 0);
}
