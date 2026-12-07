//! Game tests: the abilities of batch C1.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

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

/// One Model of `profile`, its Base `gap` to the right of `from`'s first Model.
fn beside(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    from: engine.UnitId,
    gap: i32,
) !engine.UnitId {
    const id = try s.unit(owner, profile, 1, &.{});
    const other = unitOf(s, from).models[0];
    const radii = other.base.circle.radius + unitOf(s, id).models[0].base.circle.radius;
    try s.place(id, &.{at(other.position.x + radii + gap, other.position.y)});
    return id;
}

fn unitOf(s: *GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.state.public.findUnit(id).?;
}

fn turn(s: *GameScenario, player: engine.PlayerId, phase: engine.Phase) !void {
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = player } });
}

test "Commander: Supply counts 1 higher for Mission Markers" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try put(&s, 0, .jim_raynor, &.{at(2000, 1500)});
    try s.apply(.{ .marker_changed = .{
        .marker = 0,
        .value = .{ .on_battlefield = true, .position = at(2150, 1500) },
    } });
    const current = engine.supply.currentSupply(&s.reader(), raynor);
    try expectEqual(current + 1, engine.scoring.markerControl(&s.reader(), 0).supply[0]);
}

test "Commander: Supply counts 1 higher for the Disengage check" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try put(&s, 0, .kerrigan, &.{at(2000, 1500)});
    const enemy = try beside(&s, 1, .hydralisk, kerrigan, 50);
    const mine = engine.supply.currentSupply(&s.reader(), kerrigan);
    try expectEqual(mine, engine.supply.currentSupply(&s.reader(), enemy));
    try expect(engine.supply.tacticalMass(&s.reader(), kerrigan));
}

test "Squadron: this Unit's Horizontal Coherency is 4 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zerglings = try put(&s, 0, .zergling, &.{ at(1000, 1000), at(1350, 1000) });
    try turn(&s, 0, .movement);
    const moved = try s.command(0, .{ .move = .{
        .unit = zerglings,
        .to = at(1000, 1300),
        .followers = &.{at(1350, 1300)},
    } });
    try expect(moved == .accepted);
    try expect(unitOf(&s, zerglings).in_coherency);
}

test "Detection: Enemy Units within 6 inches lose HIDDEN, not at 6.01" {
    for ([_]data.UnitProfileId{ .raven, .bile_launcher }) |detector| {
        for ([_]i32{ 600, 601 }) |gap| {
            var s = GameScenario.init(open_ground);
            defer s.deinit();
            const source = try put(&s, 0, detector, &.{at(1000, 1000)});
            const stalker = try beside(&s, 1, .stalker, source, gap);
            try s.apply(.{ .status_changed = .{ .unit = stalker, .status = .hidden, .on = true } });
            try turn(&s, 0, .movement);
            try expect((try s.command(0, .{ .hold = .{ .unit = source } })) == .accepted);
            try expectEqual(gap > 600, unitOf(&s, stalker).statuses.hidden);
        }
    }
}

/// The refusal of `attacker`'s first weapon aimed at `target`, or null.
fn aimRefusal(s: *GameScenario, attacker: engine.UnitId, target: engine.UnitId) !?engine.Rejection {
    const reader = s.reader();
    const lookup = engine.abilities.ability;
    const result = try engine.targeting.aimAs(lookup, &reader, attacker, 0, target, null, .{});
    return switch (result) {
        .refused => |why| why,
        .aimed => null,
    };
}

fn evadeGranted(s: *GameScenario, attacker: engine.UnitId, defender: engine.UnitId) bool {
    var question: engine.characteristics.Question = .{ .evade_granted = .{
        .defender = defender,
        .attacker = attacker,
        .attack_kind = .ranged,
    } };
    engine.characteristics.ask(&s.reader(), defender, &question);
    return question.evade_granted.granted;
}

test "Indomitable: while Engaged it targets Unengaged enemies, which gain an Evade Roll" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try put(&s, 0, .goliath, &.{at(1000, 1000)});
    const far = try put(&s, 1, .marine, &.{at(1000, 1600)});
    try expect(!evadeGranted(&s, goliath, far));
    const fighting = try beside(&s, 1, .marine, goliath, 50);
    try expectEqual(null, try aimRefusal(&s, goliath, far));
    try expect(evadeGranted(&s, goliath, far));
    // Its own engagement is shot as usual.
    try expect(!evadeGranted(&s, goliath, fighting));
}

test "Indomitable: while Engaged it is targeted by Unengaged enemies" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try put(&s, 0, .goliath, &.{at(1000, 1000)});
    _ = try beside(&s, 1, .marine, goliath, 50);
    const shooter = try put(&s, 1, .marine, &.{at(1000, 1600)});
    try expectEqual(null, try aimRefusal(&s, shooter, goliath));
}

test "Indomitable: it gains an Evade Roll against an Unengaged enemy's shot" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zagara = try put(&s, 0, .zagara, &.{at(1000, 1000)});
    _ = try beside(&s, 1, .marine, zagara, 50);
    const shooter = try put(&s, 1, .marine, &.{at(1000, 1600)});
    try turn(&s, 1, .assault);
    // Every die to hit succeeds, and every Armour Roll fails.
    try s.forceDice(&.{ 6, 6, 1, 1 });
    const shot = try s.command(1, .{ .ranged_attack = .{
        .unit = shooter,
        .weapon = 0,
        .target = zagara,
    } });
    var evaded = false;
    for (shot.accepted) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .evade) evaded = true;
    }
    try expect(evaded);
}

test "Indomitable: no targeting into a different engagement (FAQ)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try put(&s, 0, .goliath, &.{at(1000, 1000)});
    _ = try beside(&s, 1, .marine, goliath, 50);
    const other = try put(&s, 1, .goliath, &.{at(1000, 1700)});
    _ = try beside(&s, 0, .marine, other, 50);
    try expectEqual(.target_illegal, try aimRefusal(&s, goliath, other));
    try expectEqual(.target_illegal, try aimRefusal(&s, other, goliath));
}

/// A Raven's Anti-Armour Missile on a Marine `gap` from Medics of the same player.
fn debuffNearMedic(
    s: *GameScenario,
    gap: i32,
) !struct { medic: engine.UnitId, marine: engine.UnitId } {
    const medic = try put(s, 1, .medic, &.{at(2000, 1000)});
    const marine = try beside(s, 1, .marine, medic, gap);
    const raven = try put(s, 0, .raven, &.{at(2000, 1800)});
    for (0..2) |player| {
        s.state.public.players[player].cards = try s.arena.allocator().dupe(engine.CardState, &.{
            .{ .card = .{ .faction = .terran_armed_forces } },
        });
    }
    try turn(s, 0, .movement);
    const used = try s.command(0, .{ .use_ability = .{
        .unit = raven,
        .owner = .{ .unit = raven },
        .ability = .anti_armour_missile,
        .targets = &.{.{ .unit = marine }},
        .payment = &.{0},
    } });
    try expect(used == .accepted);
    return .{ .medic = medic, .marine = marine };
}

test "Restoration: a Friendly Unit within 4 inches loses all its DEBUFFS" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const found = try debuffNearMedic(&s, 400);
    // A second DEBUFF it already had, and an Effect that is none.
    try s.apply(.{ .effect_added = .{ .unit = found.marine, .effect = .{
        .source = .concussive_shells,
        .kind = .{ .debuff = .{ .characteristic = .speed, .amount = 2 } },
    } } });
    try s.apply(.{ .effect_added = .{ .unit = found.marine, .effect = .{
        .source = .stimpack,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = 2 } },
    } } });
    const answered = try s.command(1, .{ .react = .{
        .unit = found.medic,
        .ability = .restoration,
        .payment = &.{0},
    } });
    try expect(answered == .accepted);
    const effects = unitOf(&s, found.marine).effects;
    try expectEqual(1, effects.len);
    try expectEqual(.stimpack, effects[0].source);
}

test "Restoration: Optical Flare's denial of LONG RANGE stays, its Range DEBUFF goes" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const found = try debuffNearMedic(&s, 400);
    const reader = s.reader();
    const rifle = &engine.targeting.loadoutOf(&reader, found.marine).weapons[0];
    const printed = try engine.characteristics.weapon(&reader, found.marine, rifle, null);
    try s.apply(.{ .effect_added = .{ .unit = found.marine, .effect = .{
        .source = .optical_flare,
        .kind = .{ .weapon_debuff = .{
            .weapon = null,
            .phase = .assault,
            .change = .{ .characteristic = .range, .amount = 4 },
        } },
    } } });
    const answered = try s.command(1, .{ .react = .{
        .unit = found.medic,
        .ability = .restoration,
        .payment = &.{0},
    } });
    try expect(answered == .accepted);
    const after = try engine.characteristics.weapon(&s.reader(), found.marine, rifle, null);
    try expectEqual(printed.range, after.range);
    try expect(after.long_range_denied);
}

test "R-138 Restoration is not offered past a wall that blocks Line of Sight" {
    for ([_]bool{ true, false }) |walled| {
        const wall: []const Point = &.{
            at(2150, 800), at(2170, 800), at(2170, 1200), at(2150, 1200),
        };
        var map = open_ground;
        if (walled) map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
        var s = GameScenario.init(map);
        defer s.deinit();
        _ = try debuffNearMedic(&s, 300);
        const top = s.state.public.decisionTop().?;
        try expectEqual(!walled, top == .reaction_window);
    }
}

test "Restoration: not offered at 4.01 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try debuffNearMedic(&s, 401);
    const top = s.state.public.decisionTop().?;
    try expect(top != .reaction_window);
}
