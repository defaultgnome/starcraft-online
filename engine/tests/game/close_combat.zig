//! Game tests: the Close Combat Attack.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const Point = engine.geometry.Point;
const Command = engine.Command;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// The Combat Phase, player 0 to activate.
fn fight(s: *GameScenario) !void {
    try s.phase(1, .combat);
    try s.decide(.{ .activation = .{ .player = 0 } });
}

fn attack(s: *GameScenario, sent: Command.Attack) !engine.StepResult {
    return s.command(0, .{ .close_combat_attack = sent });
}

fn refused(s: *GameScenario, sent: Command.Attack) !engine.Rejection {
    return (try attack(s, sent)).rejected;
}

/// The number of dice of each roll to hit and Surge Die, in order.
fn attackRolls(s: *GameScenario, events: []const engine.Event) ![]const [2]usize {
    var found: std.ArrayList([2]usize) = .empty;
    for (events) |event| switch (event) {
        .dice_rolled => |rolled| switch (rolled.purpose) {
            .hit => try found.append(s.arena.allocator(), .{ 'h', rolled.results.len }),
            .surge => try found.append(s.arena.allocator(), .{ 's', rolled.results.len }),
            else => {},
        },
        else => {},
    };
    return found.items;
}

fn expectRolls(s: *GameScenario, result: engine.StepResult, rolls: []const [2]usize) !void {
    try expectEqualSlices([2]usize, rolls, try attackRolls(s, result.accepted));
}

/// Five Zerglings: three can strike the Marauder (one from the Supporting Rank), two the Marine.
const Melee = struct { zerglings: engine.UnitId, marauder: engine.UnitId, marine: engine.UnitId };

fn melee(s: *GameScenario) !Melee {
    // Shredding Claws (weapon 1) surge against both targets.
    const zerglings = try s.unit(0, .zergling, 5, &.{.shredding_claws});
    const marauder = try s.unit(1, .marauder, 1, &.{});
    const marine = try s.unit(1, .marine, 1, &.{});
    try s.place(marauder, &.{at(1000, 1000)});
    try s.place(marine, &.{at(1700, 1000)});
    try s.place(zerglings, &.{
        at(1000, 1150),
        at(1150, 1000),
        at(1000, 1249),
        at(1550, 1000),
        at(1451, 1000),
    });
    try fight(s);
    return .{ .zerglings = zerglings, .marauder = marauder, .marine = marine };
}

test "each Model strikes what its rank reaches, and one Surge Die goes to the primary target" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try melee(&s);
    const result = try attack(&s, .{ .unit = m.zerglings, .target = m.marauder, .weapon = 1 });
    // 3 Zerglings x RoA 2, the Surge Die, then 2 x RoA 2 at the Marine.
    try expectRolls(&s, result, &.{ .{ 'h', 6 }, .{ 's', 1 }, .{ 'h', 4 } });
}

test "validTargets lists each Engaged Unit with the dice it would take as the primary target" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try melee(&s);
    const options = try engine.query.validTargets(s.arena.allocator(), s.view(), m.zerglings, 1);
    try expectEqual(2, options.len);
    // Sorted by unit id.
    try expectEqual(m.marauder, options[0].unit);
    try expectEqual(6, options[0].dice);
    try expectEqual(m.marine, options[1].unit);
    try expectEqual(4, options[1].dice);
}

test "the primary target is the one named, and takes the first pool" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try melee(&s);
    const result = try attack(&s, .{ .unit = m.zerglings, .target = m.marine, .weapon = 1 });
    try expectRolls(&s, result, &.{ .{ 'h', 4 }, .{ 's', 1 }, .{ 'h', 6 } });
}

test "R-068 PRECISION reaches the primary target's pool first" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zerglings = try s.unit(0, .zergling, 2, &.{.adrenal_glands});
    const marauder = try s.unit(1, .marauder, 1, &.{});
    const marine = try s.unit(1, .marine, 1, &.{});
    try s.place(marauder, &.{at(850, 1000)});
    try s.place(marine, &.{at(1700, 1000)});
    try s.place(zerglings, &.{ at(1000, 1000), at(1550, 1000) });
    try fight(&s);
    // Every roll to hit misses.
    try s.forceDice(&.{ 1, 1, 1, 1, 1 });
    const result = try attack(&s, .{ .unit = zerglings, .target = marine, .weapon = 0 });
    var pools: std.ArrayList(u8) = .empty;
    for (result.accepted) |event| {
        if (event != .attack_pools or event.attack_pools.stage != .hit) continue;
        try pools.append(s.arena.allocator(), event.attack_pools.armour);
    }
    try expectEqualSlices(u8, &.{ 2, 0 }, pools.items);
}

test "R-064 Models that reach two Units follow the preference, but one stays on the primary" {
    for ([_]bool{ false, true }) |prefers_other| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const zerglings = try s.unit(0, .zergling, 2, &.{.shredding_claws});
        const marauder = try s.unit(1, .marauder, 1, &.{});
        const marine = try s.unit(1, .marine, 1, &.{});
        try s.place(zerglings, &.{ at(1000, 1000), at(1000, 1099) });
        try s.place(marauder, &.{at(850, 1050)});
        try s.place(marine, &.{at(1150, 1050)});
        try fight(&s);
        const result = try attack(&s, .{
            .unit = zerglings,
            .target = marauder,
            .weapon = 1,
            .targets = if (prefers_other) &.{marine} else &.{},
        });
        const both: []const [2]usize = &.{ .{ 'h', 4 }, .{ 's', 1 } };
        const split: []const [2]usize = &.{ .{ 'h', 2 }, .{ 's', 1 }, .{ 'h', 2 } };
        try expectRolls(&s, result, if (prefers_other) split else both);
    }
}

test "8.8.1 only a Model that fights nothing itself strikes from the Supporting Rank" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zerglings = try s.unit(0, .zergling, 2, &.{.shredding_claws});
    const marauder = try s.unit(1, .marauder, 1, &.{});
    const marine = try s.unit(1, .marine, 1, &.{});
    try s.place(zerglings, &.{ at(1000, 1000), at(1099, 1000) });
    try s.place(marauder, &.{at(850, 1000)});
    try s.place(marine, &.{at(1250, 1000)});
    try fight(&s);
    const result = try attack(&s, .{
        .unit = zerglings,
        .target = marauder,
        .weapon = 1,
        .targets = &.{marine},
    });
    try expectRolls(&s, result, &.{ .{ 'h', 2 }, .{ 's', 1 }, .{ 'h', 2 } });
}

test "Units past the pool limit get no dice" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zerglings = try s.unit(0, .zergling, 9, &.{});
    var places: [9]Point = undefined;
    var first: engine.UnitId = 0;
    for (&places, 0..) |*place, index| {
        const x: i32 = 300 + 450 * @as(i32, @intCast(index));
        place.* = at(x, 1000);
        const marine = try s.unit(1, .marine, 1, &.{});
        try s.place(marine, &.{at(x, 1150)});
        if (index == 0) first = marine;
    }
    try s.place(zerglings, &places);
    try fight(&s);
    const result = try attack(&s, .{ .unit = zerglings, .target = first, .weapon = 0 });
    var hit_rolls: usize = 0;
    for (try attackRolls(&s, result.accepted)) |roll| {
        if (roll[0] == 'h') hit_rolls += 1;
    }
    try expectEqual(8, hit_rolls);
}

/// A lone Unit of player 0 engaging a Marauder.
fn duel(s: *GameScenario, profile: @FieldType(engine.Unit, "profile")) !Command.Attack {
    const unit = try s.unit(0, profile, 1, &.{});
    const enemy = try s.unit(1, .marauder, 1, &.{});
    try s.place(unit, &.{at(1000, 1250)});
    try s.place(enemy, &.{at(1000, 1000)});
    const gap: i32 = s.unitOf(unit).models[0].base.circle.radius + 63 + 50;
    try s.place(unit, &.{at(1000, 1000 + gap)});
    try fight(s);
    return .{ .unit = unit, .target = enemy, .weapon = 0 };
}

fn expectNoAttack(s: *GameScenario, result: engine.StepResult, unit: engine.UnitId) !void {
    try expectRolls(s, result, &.{});
    try expectEqual(engine.Phase.combat, s.unitOf(unit).activated_in.?);
}

test "a Unit without a Combat weapon activates and makes no attack" {
    for ([_]bool{ false, true }) |clock| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const sent = try duel(&s, .bile_launcher);
        const actions = engine.legalActions(s.view(), sent.unit);
        try expect(std.mem.findScalar(@TypeOf(actions[0]), actions, .close_combat_attack) != null);
        const result = if (clock) try s.command(0, .timeout) else try attack(&s, sent);
        try expectNoAttack(&s, result, sent.unit);
    }
}

test "SIEGE MODE: no Close Ranks and no other weapon, yet the Activation ends" {
    for ([_]bool{ false, true }) |clock| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        var sent = try duel(&s, .siege_tank);
        try s.apply(.{ .status_changed = .{
            .unit = sent.unit,
            .status = .siege_mode,
            .on = true,
        } });
        const here = s.unitOf(sent.unit).models[0].position;
        sent.close_ranks = .{ .to = at(here.x, here.y - 20) };
        try expectEqual(engine.Rejection.not_eligible_now, try refused(&s, sent));
        sent.close_ranks = null;
        const result = if (clock) try s.command(0, .timeout) else try attack(&s, sent);
        try expectNoAttack(&s, result, sent.unit);
    }
}

test "hand placed followers off the battlefield are refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    var sent = try ranks(&s, at(1130, 1200));
    for ([_]Point{ at(100000, 1000), at(1000, -100000) }) |point| {
        sent.close_ranks = .{ .to = at(1000, 1127), .followers = &.{point} };
        try expectEqual(engine.Rejection.end_illegal, try refused(&s, sent));
    }
}

test "hand placement cannot Disengage behind a wall" {
    const wall: []const Point = &.{
        at(700, 1075), at(1000, 1075), at(1000, 1085), at(700, 1085),
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const zerglings = try s.unit(0, .zergling, 2, &.{});
    const enemy = try s.unit(1, .marine, 1, &.{});
    try s.place(enemy, &.{at(900, 1000)});
    try s.place(zerglings, &.{ at(1100, 1000), at(1199, 1000) });
    try fight(&s);
    const sent: Command.Attack = .{
        .unit = zerglings,
        .target = enemy,
        .weapon = 0,
        .close_ranks = .{ .to = at(900, 1180), .followers = &.{at(800, 1180)} },
    };
    try expectEqual(engine.Rejection.end_illegal, try refused(&s, sent));
}

test "a target or weapon the attack cannot use is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 1, &.{});
    const near = try s.unit(1, .marauder, 1, &.{});
    const far = try s.unit(1, .marauder, 1, &.{});
    try s.place(marines, &.{at(1000, 1000)});
    try s.place(near, &.{at(1150, 1000)});
    try s.place(far, &.{at(2000, 1000)});
    try fight(&s);
    const rejection = engine.Rejection;
    const strike: Command.Attack = .{ .unit = marines, .target = near, .weapon = 1 };
    var sent = strike;
    sent.target = far;
    try expectEqual(rejection.target_illegal, try refused(&s, sent));
    sent.target = 99;
    try expectEqual(rejection.target_illegal, try refused(&s, sent));
    sent = strike;
    sent.weapon = 0;
    try expectEqual(rejection.weapon_wrong_phase, try refused(&s, sent));
    sent.weapon = 7;
    try expectEqual(rejection.weapon_wrong_phase, try refused(&s, sent));
    sent = strike;
    sent.targets = &.{far};
    try expectEqual(rejection.target_illegal, try refused(&s, sent));
}

test "a Model without the chosen weapon strikes with the one it has" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 1, &.{.bayonet});
    const enemy = try s.unit(1, .marauder, 1, &.{});
    try s.place(marines, &.{at(1000, 1000)});
    try s.place(enemy, &.{at(1150, 1000)});
    try fight(&s);
    const result = try attack(&s, .{ .unit = marines, .target = enemy, .weapon = 1 });
    // The Bayonet has RoA 2.
    try expectRolls(&s, result, &.{.{ 'h', 2 }});
}

/// Two Marines facing a Marauder at (1000, 1000), neither in contact.
fn ranks(s: *GameScenario, second: Point) !Command.Attack {
    const marines = try s.unit(0, .marine, 2, &.{});
    const enemy = try s.unit(1, .marauder, 1, &.{});
    try s.place(marines, &.{ at(1000, 1200), second });
    try s.place(enemy, &.{at(1000, 1000)});
    try fight(s);
    return .{ .unit = marines, .target = enemy, .weapon = 1 };
}

fn positions(s: *GameScenario, id: engine.UnitId) []const engine.Model {
    return s.unitOf(id).models;
}

test "8.8.1 Close Ranks brings Models into contact before the attackers are declared" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // The follower starts out of both ranks.
    var sent = try ranks(&s, at(1000, 1450));
    sent.close_ranks = .{ .to = at(1000, 1127) };
    const result = try attack(&s, sent);
    try expectRolls(&s, result, &.{.{ 'h', 2 }});
    try expectEqual(at(1000, 1127), positions(&s, sent.unit)[0].position);
}

test "R-085 Close Ranks must end closer, within 3 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    var sent = try ranks(&s, at(1130, 1200));
    sent.close_ranks = .{ .to = at(1000, 1200) };
    try expectEqual(engine.Rejection.end_illegal, try refused(&s, sent));
    sent.close_ranks = .{ .to = at(1000, 1205) };
    try expectEqual(engine.Rejection.end_illegal, try refused(&s, sent));
    // Round to the far side by a long way.
    sent.close_ranks = .{
        .to = at(1000, 1127),
        .waypoints = &.{ at(700, 1200), at(1000, 1300) },
    };
    try expectEqual(engine.Rejection.path_too_long, try refused(&s, sent));
}

test "Close Ranks may not engage a further Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    var sent = try ranks(&s, at(1130, 1200));
    const other = try s.unit(1, .marauder, 1, &.{});
    try s.place(other, &.{at(750, 1100)});
    sent.close_ranks = .{ .to = at(920, 1100) };
    try expectEqual(engine.Rejection.end_illegal, try refused(&s, sent));
}

test "FAQ: a Model in contact is pinned, so a Unit all in contact cannot Close Ranks" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const enemy = try s.unit(1, .marauder, 1, &.{});
    try s.place(enemy, &.{at(1000, 1000)});
    try s.place(marines, &.{ at(1000, 1128), at(1000, 872) });
    try fight(&s);
    var sent: Command.Attack = .{ .unit = marines, .target = enemy, .weapon = 1 };
    for (0..2) |leader| {
        sent.close_ranks = .{ .leader = @intCast(leader), .to = at(1127, 1000) };
        try expectEqual(engine.Rejection.end_illegal, try refused(&s, sent));
    }
}

test "a pinned follower cannot be placed elsewhere by hand" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    var sent = try ranks(&s, at(1127, 1000));
    sent.close_ranks = .{ .to = at(1000, 1127), .followers = &.{at(1090, 1090)} };
    try expectEqual(engine.Rejection.end_illegal, try refused(&s, sent));
    sent.close_ranks.?.followers = &.{at(1127, 1000)};
    _ = (try attack(&s, sent)).accepted;
}

fn closing(unit: engine.UnitId, to: Point) engine.query.Move {
    return .{ .kind = .close_ranks, .unit = unit, .leader = 0, .to = to };
}

fn problemOf(s: *GameScenario, move: engine.query.Move) !?engine.query.MoveCheck.Problem {
    return (try engine.query.checkMove(s.arena.allocator(), s.view(), move)).problem;
}

test "a Close Ranks preview ends closer, within 3 inches, and never with a pinned leader" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sent = try ranks(&s, at(1127, 1000));
    try expectEqual(.end_illegal, (try problemOf(&s, closing(sent.unit, at(1000, 1205)))).?);
    try expectEqual(null, try problemOf(&s, closing(sent.unit, at(1000, 1150))));
    try expectEqual(.no_way, (try problemOf(&s, closing(sent.unit, at(1000, 805)))).?);
    var pinned = closing(sent.unit, at(1100, 1100));
    pinned.leader = 1;
    try expectEqual(.end_illegal, (try problemOf(&s, pinned)).?);
}

test "a Close Ranks preview snaps to a legal end and leaves pinned Models" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sent = try ranks(&s, at(1127, 1000));
    const arena = s.arena.allocator();
    const asked = closing(sent.unit, at(1000, 1600));
    const preview = try engine.query.previewMove(arena, s.view(), asked, &.{}, null);
    try expectEqual(null, preview.check.problem);
    try expectEqual(300, preview.reach.?);
    try expectEqual(null, try problemOf(&s, closing(sent.unit, preview.snapped.?)));
    try expectEqual(at(1127, 1000), preview.spots[0].at.?);
}

test "a Close Ranks is shaded to 3 inches, closer only, and clear of a further Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sent = try ranks(&s, at(1127, 1000));
    const other = try s.unit(1, .marauder, 1, &.{});
    try s.place(other, &.{at(750, 1100)});
    const arena = s.arena.allocator();
    const reach: engine.query.Reach = .{ .unit = sent.unit, .leader = 0, .close_ranks = true };
    const shading = try engine.query.moveReach(arena, s.view(), reach);
    for (shading.cells, 0..) |cell, index| {
        if (cell != '#') continue;
        const column: i32 = @intCast(index % shading.columns);
        const row: i32 = @intCast(index / shading.columns);
        const x = shading.first.x + column * @as(i32, @intCast(shading.step)) - 1000;
        const y = shading.first.y + row * @as(i32, @intCast(shading.step)) - 1200;
        try expect(x * x + y * y <= 300 * 300);
        // Short of the enemy at (1000, 1000), and clear of the one at (750, 1100).
        try expect(y < 0 or x != 0);
        try expect(x != -75 or y != -100);
    }
    try expect(std.mem.findScalar(u8, shading.cells, '#') != null);
    // A pinned Model leads nowhere.
    var pinned = reach;
    pinned.leader = 1;
    const none = try engine.query.moveReach(arena, s.view(), pinned);
    try expectEqual(null, std.mem.findScalar(u8, none.cells, '#'));
}

test "a Close Ranks preview refuses an end that would leave a Unit no longer Engaged" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // Only the leader is Engaged with the second enemy; its follower is pinned on the first.
    var sent = try ranks(&s, at(1127, 1000));
    const behind = try s.unit(1, .marauder, 1, &.{});
    try s.place(behind, &.{at(1000, 1400)});
    const to = at(1000, 1127);
    try expectEqual(.end_illegal, (try problemOf(&s, closing(sent.unit, to))).?);
    const arena = s.arena.allocator();
    const move = closing(sent.unit, to);
    const preview = try engine.query.previewMove(arena, s.view(), move, &.{}, null);
    if (preview.snapped) |end| {
        sent.close_ranks = .{ .to = end };
        _ = (try attack(&s, sent)).accepted;
    } else try expectEqual(.end_illegal, preview.check.problem.?);
}

test "Close Ranks is offered unless every Model is pinned or the Unit is in SIEGE MODE" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sent = try ranks(&s, at(1127, 1000));
    const both: []const engine.ActionKind = &.{ .close_combat_attack, .close_ranks };
    const only: []const engine.ActionKind = &.{.close_combat_attack};
    try expectEqualSlices(engine.ActionKind, both, engine.legalActions(s.view(), sent.unit));
    try s.apply(.{ .status_changed = .{ .unit = sent.unit, .status = .siege_mode, .on = true } });
    try expectEqualSlices(engine.ActionKind, only, engine.legalActions(s.view(), sent.unit));

    var t = GameScenario.init(open_ground);
    defer t.deinit();
    const all = try ranks(&t, at(1127, 1000));
    try t.place(all.unit, &.{ at(1000, 1127), at(1127, 1000) });
    try expectEqualSlices(engine.ActionKind, only, engine.legalActions(t.view(), all.unit));
}

test "a BURROWED Unit attacks only after Close Ranks removes the status" {
    for ([_]bool{ false, true }) |closes| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        var sent = try ranks(&s, at(1130, 1200));
        const burrowed: engine.Event = .{ .status_changed = .{
            .unit = sent.unit,
            .status = .burrowed,
            .on = true,
        } };
        try s.apply(burrowed);
        if (closes) sent.close_ranks = .{ .to = at(1000, 1127) };
        const result = try attack(&s, sent);
        try expectEqual(closes, (try attackRolls(&s, result.accepted)).len > 0);
        const unit = s.unitOf(sent.unit);
        try expectEqual(!closes, unit.statuses.burrowed);
        try expectEqual(engine.Phase.combat, unit.activated_in.?);
    }
}

test "a Unit freed by casualties before activating does not activate" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 1, &.{.bayonet});
    const zergling = try s.unit(1, .zergling, 1, &.{});
    try s.place(marines, &.{at(1000, 1000)});
    try s.place(zergling, &.{at(1130, 1000)});
    try fight(&s);
    // Both Bayonet dice hit and the Armour Roll fails.
    try s.forceDice(&.{ 6, 6, 1, 1 });
    _ = (try attack(&s, .{ .unit = marines, .target = zergling, .weapon = 1 })).accepted;
    try expect(s.unitOf(zergling).destroyed);
    try expect(s.view().phase != .combat);
}

test "the clock attacks with the first Combat weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sent = try ranks(&s, at(1130, 1200));
    const result = try s.command(0, .timeout);
    try expectRolls(&s, result, &.{.{ 'h', 1 }});
    try expectEqual(engine.Phase.combat, s.unitOf(sent.unit).activated_in.?);
}

/// Player 0's Unit of two Models, each striking its own Unit of player 1: the primary to the
/// west, the secondary to the east.
const Split = struct {
    attacker: engine.UnitId,
    primary: engine.UnitId,
    secondary: engine.UnitId,

    fn init(s: *GameScenario, attacker: data.UnitProfileId, enemy: data.UnitProfileId) !Split {
        const split: Split = .{
            .attacker = try s.unit(0, attacker, 2, &.{}),
            .primary = try s.unit(1, enemy, 1, &.{}),
            .secondary = try s.unit(1, enemy, 1, &.{}),
        };
        try s.place(split.attacker, &.{ at(1000, 1000), at(1550, 1000) });
        try s.place(split.primary, &.{at(850, 1000)});
        try s.place(split.secondary, &.{at(1700, 1000)});
        try fight(s);
        return split;
    }

    fn strike(split: Split, s: *GameScenario, weapon: u8) !void {
        const result = try attack(s, .{
            .unit = split.attacker,
            .target = split.primary,
            .weapon = weapon,
        });
        try expect(result == .accepted);
    }
};

fn debuffed(s: *const GameScenario, unit: engine.UnitId) bool {
    for (s.unitOf(unit).effects) |held| {
        if (held.source == .debilitating_claws) return true;
    }
    return false;
}

test "Debilitating Claws: a damaged secondary target is debuffed, an unhurt primary is not" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const split = try Split.init(&s, .vileling, .marauder);
    // The primary's two dice miss; the secondary's two hit, unsaved.
    try s.forceDice(&.{ 1, 1, 6, 6, 1, 1 });
    try split.strike(&s, 0);
    try expect(s.unitOf(split.secondary).damage > 0);
    try expect(debuffed(&s, split.secondary));
    try expect(!debuffed(&s, split.primary));
}

fn window(s: *const GameScenario) ?engine.Decision.ReactionWindow {
    const top = s.view().decisionTop() orelse return null;
    return if (top == .reaction_window) top.reaction_window else null;
}

/// The Unit the open window says was declared as a target; null at any other window.
fn declaredTarget(s: *const GameScenario) ?engine.UnitId {
    const open = window(s) orelse return null;
    return if (open.trigger == .attack_declared) open.trigger.attack_declared.target else null;
}

fn react(
    s: *GameScenario,
    unit: engine.UnitId,
    ability: data.AbilityId,
) !engine.StepResult {
    return s.command(1, .{ .react = .{ .unit = unit, .ability = ability, .payment = &.{} } });
}

fn evadeRolls(events: []const engine.Event) usize {
    var count: usize = 0;
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .evade) count += 1;
    }
    return count;
}

const zagaras: []const engine.CardState = &.{.{ .card = .{ .faction = .zagaras_swarm } }};

test "R-135 Instinctive Reaction: each target is offered in turn, the secondary gets the Evade" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.deal(1, zagaras);
    const split = try Split.init(&s, .marine, .zergling);
    // Both Marines hit and both saves fail; the Evade Roll succeeds.
    try s.forceDice(&.{ 6, 6, 1, 1, 6 });
    try split.strike(&s, 1);
    try expectEqual(split.primary, declaredTarget(&s));
    try expect((try s.command(1, .decline_reaction)) == .accepted);
    try expectEqual(split.secondary, declaredTarget(&s));

    const result = try react(&s, split.secondary, .instinctive_reaction);
    try expectEqual(1, evadeRolls(result.accepted));
    try expectEqual(0, s.unitOf(split.secondary).damage);
    try expect(s.unitOf(split.primary).damage > 0 or
        s.unitOf(split.primary).destroyed);
}

test "one Reaction per Activation: used for the primary, none is offered for the secondary" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.deal(1, zagaras);
    const split = try Split.init(&s, .marine, .zergling);
    try s.forceDice(&.{ 6, 6, 1, 6, 1 });
    try split.strike(&s, 1);
    try expect((try react(&s, split.primary, .instinctive_reaction)) == .accepted);
    try expectEqual(null, window(&s));
}

test "Improved Barrier: a secondary target's maximum Damage is its own pool's" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const split = try Split.init(&s, .kerrigan, .immortal);
    try s.apply(.{ .status_changed = .{
        .unit = split.secondary,
        .status = .shielded,
        .on = true,
    } });
    // The primary's dice miss, so CRITICAL HIT has nothing; two hit the secondary, unsaved.
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1, 6, 6, 1, 1, 1, 1, 1, 1 });
    try split.strike(&s, 1);
    try expectEqual(split.secondary, declaredTarget(&s));

    try expect((try react(&s, split.secondary, .improved_barrier)) == .accepted);
    // Two dice of Damage 2, each counted as 1.
    try expectEqual(2, s.unitOf(split.secondary).damage);
}
