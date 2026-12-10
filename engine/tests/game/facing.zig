//! Game tests: the way a Model ends its move facing (R-192), on hand-made oval and cross Bases.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Facing = engine.geometry.Facing;
const Point = engine.geometry.Point;
const Rejection = engine.Rejection;

const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

/// 100 wide and 300 long, like a Hydralisk's Base before the data has one.
const oval: engine.geometry.Base = .{ .oval = .{ .radius = 50, .half_spine = 100 } };
/// Two arms 40 wide and 280 long, crossed.
const cross: engine.geometry.Base = .{ .cross = .{ .radius = 20, .half_spine = 120 } };

const east: Facing = 0;
/// A quarter turn: the long way along +y.
const south: Facing = 16;
const half_south: Facing = 8;

const start: Point = at(1000, 1000);
const goal: Point = at(1350, 1000);

/// A Unit of player 0 shaped as `shape`, and one more of player 0 standing at each of `blockers`.
fn begin(
    scenario: *GameScenario,
    profile: data.UnitProfileId,
    shape: engine.GameScenario.Shape,
    positions: []const Point,
    blockers: []const Point,
) !engine.UnitId {
    const shaped = try scenario.putShaped(0, profile, shape, positions);
    for (blockers) |point| _ = try scenario.put(0, .marine, .{ .at = &.{point} });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(5000, 3300)} });
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    return shaped;
}

fn beginOval(
    scenario: *GameScenario,
    facing: Facing,
    positions: []const Point,
    blockers: []const Point,
) !engine.UnitId {
    return begin(scenario, .marine, .{ .base = oval, .facing = facing }, positions, blockers);
}

fn move(
    scenario: *GameScenario,
    unit: engine.UnitId,
    path: engine.Command.UnitPath,
) !engine.StepResult {
    var named = path;
    named.unit = unit;
    return scenario.command(0, .{ .move = named });
}

fn facingOf(scenario: *const GameScenario, unit: engine.UnitId, model: usize) Facing {
    return scenario.unitOf(unit).models[model].facing;
}

fn leaderEvent(events: []const engine.Event) engine.Event.LeadingModelMoved {
    for (events) |event| {
        if (event == .leading_model_moved) return event.leading_model_moved;
    }
    unreachable;
}

/// The radius of a Marine's Base in the fixtures.
fn marineRadius() i32 {
    return engine.base_size.fixtureRadius(.marine);
}

test "R-192 an oval fits between two Models only turned along them, and keeps its facing" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    // Its Base stands upright, 300 long on y. The gap leaves 5 on each side of its width.
    const gap = marineRadius() + 55;
    const above: Point = .{ .x = goal.x, .y = goal.y - gap };
    const below: Point = .{ .x = goal.x, .y = goal.y + gap };
    const unit = try beginOval(&scenario, south, &.{start}, &.{ above, below });

    // No facing named: it ends as it stands, and its tips are on the Models.
    const kept = try move(&scenario, unit, .{ .unit = unit, .to = goal });
    try expectEqual(Rejection.end_illegal, kept.rejected);
    try expectEqual(south, facingOf(&scenario, unit, 0));

    const turned = try move(&scenario, unit, .{ .unit = unit, .to = goal, .facing = east });
    const events = turned.accepted;
    try expectEqual(east, leaderEvent(events).facing);
    try expectEqual(goal, scenario.unitOf(unit).models[0].position);
    try expectEqual(east, facingOf(&scenario, unit, 0));
}

test "R-192 an oval turned lengthwise ends where its side would not fit, and it stays turned" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const radius = marineRadius();
    // A Model whose edge is 100 from the centre: the tip (150) is on it, the side (50) is not.
    const blocker: Point = .{ .x = goal.x + radius + 100, .y = goal.y };
    const unit = try beginOval(&scenario, east, &.{start}, &.{blocker});

    const refused = try move(&scenario, unit, .{ .unit = unit, .to = goal });
    try expectEqual(Rejection.end_illegal, refused.rejected);
    const sent = try move(&scenario, unit, .{ .unit = unit, .to = goal, .facing = south });
    try expect(sent == .accepted);
    try expectEqual(south, facingOf(&scenario, unit, 0));
}

test "R-192 a cross turned by an eighth of a turn clears a Model its arm tip was on" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    // A flier's way ignores Models, so only its end is judged. Upright, the arm tip reaches 140
    // along x, past the blocker's near edge at 150 - 63 = 87. Turned an eighth, the arm's axis
    // passes 150 * sin 45 = 106 from the blocker's centre, and with the arm's own 20 that is
    // 86 clear of its centre, over the blocker's radius of 63.
    const blocker: Point = .{ .x = goal.x + 150, .y = goal.y };
    const unit = try begin(&scenario, .raven, .{ .base = cross }, &.{start}, &.{blocker});

    const upright = try move(&scenario, unit, .{ .unit = unit, .to = goal });
    try expectEqual(Rejection.end_illegal, upright.rejected);
    const turned = try move(&scenario, unit, .{ .unit = unit, .to = goal, .facing = half_south });
    try expect(turned == .accepted);
    try expectEqual(half_south, facingOf(&scenario, unit, 0));
}

test "R-192 a Follower with no facing of its own takes the Leading Model's" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try beginOval(&scenario, east, &.{ start, at(1000, 1250) }, &.{});

    const result = try move(&scenario, unit, .{ .unit = unit, .to = goal, .facing = south });
    const events = result.accepted;
    try expectEqual(south, leaderEvent(events).facing);
    try expectEqual(south, facingOf(&scenario, unit, 0));
    try expectEqual(south, facingOf(&scenario, unit, 1));
    try expect(scenario.unitOf(unit).in_coherency);
}

test "R-192 a Follower placed by hand is judged and ends with the facing named for it" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try beginOval(&scenario, east, &.{ start, at(1000, 1250) }, &.{});

    // Its tip is in the Leading Model's side.
    const near = try move(&scenario, unit, .{
        .unit = unit,
        .to = goal,
        .facing = south,
        .followers = &.{at(1530, 1000)},
        .follower_facings = &.{east},
    });
    try expectEqual(Rejection.end_illegal, near.rejected);
    const apart = try move(&scenario, unit, .{
        .unit = unit,
        .to = goal,
        .facing = south,
        .followers = &.{at(1530, 1000)},
        .follower_facings = &.{half_south},
    });
    try expect(apart == .accepted);
    try expectEqual(south, facingOf(&scenario, unit, 0));
    try expectEqual(half_south, facingOf(&scenario, unit, 1));
}

test "R-192 facings for Followers must be one each" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try beginOval(&scenario, east, &.{ start, at(1000, 1250) }, &.{});

    const unplaced = try move(&scenario, unit, .{
        .unit = unit,
        .to = goal,
        .follower_facings = &.{south},
    });
    try expectEqual(Rejection.end_illegal, unplaced.rejected);
    const surplus = try move(&scenario, unit, .{
        .unit = unit,
        .to = goal,
        .followers = &.{at(1500, 1000)},
        .follower_facings = &.{ south, south },
    });
    try expectEqual(Rejection.end_illegal, surplus.rejected);
    // Nothing moved.
    try expectEqual(start, scenario.unitOf(unit).models[0].position);
}

test "R-192 a Base that is round has no facing to turn" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try scenario.put(0, .marine, .{ .at = &.{start} });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(5000, 3300)} });
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const result = try move(&scenario, unit, .{ .unit = unit, .to = goal, .facing = south });
    try expect(result == .accepted);
    try expectEqual(east, facingOf(&scenario, unit, 0));
}

test "R-192 a Charge ends with the Base turned as the charger names" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    try scenario.phase(1, .assault);
    const charger = try scenario.putShaped(0, .roach, .{ .base = oval }, &.{start});
    const marauder = try scenario.put(1, .marauder, .{ .at = &.{at(1600, 1000)} });
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    try scenario.forceDice(&.{3});
    _ = (try scenario.command(0, .{ .declare_charge = .{
        .unit = charger,
        .targets = &.{marauder},
    } })).accepted;
    // Side on, its Base is 80 from the Marauder's (63 wide): within 1 inch. Tip on, it overlaps.
    const to = at(1600 - 63 - 50 - 80, 1000);
    const lengthwise = try scenario.command(0, .{ .charge_move = .{ .to = to } });
    try expectEqual(Rejection.end_illegal, lengthwise.rejected);
    const sideways = try scenario.command(0, .{ .charge_move = .{ .to = to, .facing = south } });
    try expect(sideways == .accepted);
    try expectEqual(south, facingOf(&scenario, charger, 0));
    try expect(scenario.reader().engaged(charger));
}

test "a facing of 64 or more is not a facing" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const base = "{\"move\":{\"unit\":1,\"to\":{\"x\":1,\"y\":1},";
    const bad = [_][]const u8{
        base ++ "\"facing\":64}}",
        base ++ "\"follower_facings\":[3,64]}}",
        base ++ "\"facing\":-1}}",
    };
    for (bad) |sent| {
        const parsed = std.json.parseFromSliceLeaky(engine.Command, arena.allocator(), sent, .{});
        try std.testing.expect(std.meta.isError(parsed));
    }
    const good = try std.json.parseFromSliceLeaky(
        engine.Command,
        arena.allocator(),
        base ++ "\"facing\":63,\"follower_facings\":[0,63]}}",
        .{},
    );
    try expectEqual(63, good.move.facing.?);
    try expectEqual(2, good.move.follower_facings.len);
}

test "R-192 a Move that goes nowhere but turns is a Move of 0 inches" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try begin(&scenario, .raven, .{ .base = cross }, &.{start}, &.{});

    const turned = try move(&scenario, unit, .{ .unit = unit, .to = start, .facing = half_south });
    const event = leaderEvent(turned.accepted);
    try expectEqual(half_south, event.facing);
    try expectEqual(2, event.path.len);
    try expectEqual(start, scenario.unitOf(unit).models[0].position);
    try expectEqual(half_south, facingOf(&scenario, unit, 0));
}

test "R-052 a Move that goes nowhere and keeps its facing is still a Hold" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try begin(&scenario, .raven, .{ .base = cross }, &.{start}, &.{});

    const same = try move(&scenario, unit, .{ .unit = unit, .to = start, .facing = east });
    for (same.accepted) |event| try expect(event != .leading_model_moved);
}

test "R-192 the Leading Model's event names no facing for a round Base" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try scenario.put(0, .marine, .{ .at = &.{start} });
    _ = try scenario.put(1, .marine, .{ .at = &.{at(5000, 3300)} });
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const result = try move(&scenario, unit, .{ .unit = unit, .to = goal, .facing = south });
    try expectEqual(0, leaderEvent(result.accepted).facing);
}

test "R-192 a Disengage ends with the Base turned as named" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try beginOval(&scenario, east, &.{start}, &.{});
    // 50 from the oval's tip-on edge at 1150: within Engagement Range.
    const enemy = try scenario.put(1, .marine, .{ .at = &.{at(1263, 1000)} });
    try expect(scenario.reader().engaged(unit));
    _ = enemy;
    const result = try scenario.command(0, .{ .disengage = .{
        .unit = unit,
        .to = at(700, 1000),
        .facing = south,
    } });
    try expect(result == .accepted);
    try expectEqual(south, facingOf(&scenario, unit, 0));
}

test "R-192 a Hydralisk Deploys from the Entry Edge touching it by its reach, turned or not" {
    // 100 mm long: a reach of 197 from the centre whichever way it faces (R-033).
    const reach = 197;
    for ([_]Facing{ east, south }) |facing| {
        var scenario = GameScenario.init(table);
        defer scenario.deinit();
        scenario.dataBaseSizes();
        try scenario.apply(.{ .deployment_set = .acropolis });
        try scenario.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
        try scenario.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
        const reserves = try scenario.unit(0, .hydralisk, 0, &.{});
        _ = try scenario.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
        var unplaced = scenario.unitOf(reserves).*;
        unplaced.model_count_starting = 2;
        try scenario.replaceUnit(unplaced);
        try scenario.decide(.{ .activation = .{ .player = 0 } });
        const result = try scenario.command(0, .{ .deploy = .{
            .unit = reserves,
            .from = .{ .x = 900, .y = -reach },
            .to = .{ .x = 900, .y = reach + 3 },
            .facing = facing,
        } });
        try expect(result == .accepted);
        try expectEqual(facing, facingOf(&scenario, reserves, 0));
        try expectEqual(facing, facingOf(&scenario, reserves, 1));
    }
}

test "R-192 PLACE judges its range with the Base turned as named" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try scenario.putShaped(0, .stalker, .{ .base = oval }, &.{start});
    var ctx = scenario.ctx(0, .blink);
    // Lengthwise, its far tip is past 6 inches; turned, it is not.
    const lengthwise = at(1000 + 601, 1000);
    const long = try GameScenario.refusal(&ctx, ctx.place(unit, .{ .to = lengthwise }, 600, .{}));
    try expectEqual(Rejection.target_out_of_range, long.?);
    const sideways: engine.LeaderPath = .{ .to = lengthwise, .facing = south };
    try expectEqual(null, try GameScenario.refusal(&ctx, ctx.place(unit, sideways, 600, .{})));
    try expectEqual(south, facingOf(&scenario, unit, 0));
}

test "R-192 a flying Leading Model sets oval Followers with the facing it ends on" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const unit = try scenario.putShaped(
        0,
        .raven,
        .{ .base = oval, .facing = east },
        &.{ start, at(1000, 1250) },
    );
    _ = try scenario.put(1, .marine, .{ .at = &.{at(5000, 3300)} });
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    const result = try move(&scenario, unit, .{ .unit = unit, .to = goal, .facing = south });
    try expect(result == .accepted);
    try expectEqual(south, facingOf(&scenario, unit, 1));
    try expect(scenario.unitOf(unit).in_coherency);
}

/// A Marauder at (1000, 1000), and `models` of player 0's ovals facing `facing`, in the Combat
/// Phase with player 0 to activate.
fn closing(
    scenario: *GameScenario,
    facing: Facing,
    positions: []const Point,
) !struct { unit: engine.UnitId, enemy: engine.UnitId } {
    const unit = try scenario.putShaped(0, .marine, .{ .base = oval, .facing = facing }, positions);
    const enemy = try scenario.put(1, .marauder, .{ .at = &.{at(1000, 1000)} });
    try scenario.phase(1, .combat);
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    return .{ .unit = unit, .enemy = enemy };
}

test "R-192 a Model pinned by Close Ranks keeps its own facing" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    // The pinned one stands tip on against the Marauder; the Leading Model comes in beside it.
    const set = try closing(&scenario, south, &.{ at(1270, 1213), at(1000, 1213) });
    // As far as the Leading Model: the Base is long side on to the Marauder.
    const to = at(1220, 1150);
    const attack: engine.Command.Attack = .{
        .unit = set.unit,
        .target = set.enemy,
        .weapon = 1,
        .close_ranks = .{ .to = to, .facing = east },
    };
    const sent = try scenario.command(0, .{ .close_combat_attack = attack });
    try expect(sent == .accepted);
    try expectEqual(east, facingOf(&scenario, set.unit, 0));
    try expectEqual(south, facingOf(&scenario, set.unit, 1));

    // And a facing named for the pinned one that differs is refused.
    var other = GameScenario.init(table);
    defer other.deinit();
    const again = try closing(&other, south, &.{ at(1270, 1213), at(1000, 1213) });
    var named = attack;
    named.unit = again.unit;
    named.target = again.enemy;
    named.close_ranks = .{
        .to = to,
        .facing = east,
        .followers = &.{at(1000, 1213)},
        .follower_facings = &.{east},
    };
    const refused = try other.command(0, .{ .close_combat_attack = named });
    try expectEqual(Rejection.end_illegal, refused.rejected);
}

test "R-085 Close Ranks is judged by where the Unit stands, so turning alone does not close" {
    var scenario = GameScenario.init(table);
    defer scenario.deinit();
    const set = try closing(&scenario, east, &.{ at(1000, 1213), at(1000, 1500) });
    // Turning on the spot, or edging away while turning, ends no closer than it began.
    for ([_]Point{ at(1000, 1213), at(1000, 1220) }) |to| {
        const result = try scenario.command(0, .{ .close_combat_attack = .{
            .unit = set.unit,
            .target = set.enemy,
            .weapon = 1,
            .close_ranks = .{ .to = to, .facing = half_south },
        } });
        try expectEqual(Rejection.end_illegal, result.rejected);
    }
}
