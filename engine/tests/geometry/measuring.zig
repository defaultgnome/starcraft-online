//! Measuring, engagement and Coherency distance. E, N, L and P numbers are the rulebook and FAQ
//! examples, rebuilt from their captions.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const geometry = engine.geometry;
const Body = geometry.Body;
const Circle = geometry.Circle;
const Scenario = @import("../scenario.zig").Scenario;
const measure = geometry.measure;
const coherency = geometry.coherency;
const engagement = geometry.engagement;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

test "E01 distance between models is edge to edge and ignores terrain" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1200, 500, 1300, 1500);
    const a = marine(&s, 1, 0, 1000, 1000).circle;
    const b = marine(&s, 2, 1, 1500, 1000).circle;
    try expectEqual(374, geometry.edgeDistanceFloor(a, b));
    try expect(measure.unitWithin(&.{a}, b, 374));
    try expect(!measure.unitWithin(&.{a}, b, 373));
}

test "R-022 E02 a model is within a distance of terrain by its edge" {
    var s = Scenario.init(5400, 3600);
    const wall = s.rectangle(.wall, 2, 1200, 800, 1300, 1200);
    const model = marine(&s, 1, 0, 1000, 1000);
    var board = s.board();
    try expect(measure.withinTerrain(&board, model.circle, wall, 137));
    try expect(!measure.withinTerrain(&board, model.circle, wall, 136));
    board.present = 0;
    try expect(!measure.withinTerrain(&board, model.circle, wall, 137));
}

test "R-023 within a terrain piece is within any of its parts" {
    var s = Scenario.init(5400, 3600);
    const far = s.rectangle(.wall, 2, 3000, 800, 3100, 1200);
    const near = s.rectangle(.wall, 2, 1200, 800, 1300, 1200);
    const model = marine(&s, 1, 0, 1000, 1000);
    try expect(!measure.withinTerrain(&s.board(), model.circle, far, 137));
    s.group(far, 1);
    s.group(near, 1);
    try expect(measure.withinTerrain(&s.board(), model.circle, far, 137));
}

test "E03 distance between elevations is horizontal" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 800, 800);
    const above = marine(&s, 1, 0, 700, 400);
    const below = marine(&s, 2, 1, 1000, 400);
    try expectEqual(174, geometry.edgeDistanceFloor(above.circle, below.circle));
}

test "R-024 E04 base contact" {
    var s = Scenario.init(5400, 3600);
    const a = marine(&s, 1, 0, 1000, 1000).circle;
    const touching = marine(&s, 2, 1, 1126, 1000).circle;
    const apart = marine(&s, 2, 1, 1129, 1000).circle;
    try expectEqual(0, geometry.edgeDistanceFloor(a, touching));
    try expect(geometry.inBaseContact(a, touching));
    try expect(!geometry.inBaseContact(a, apart));
}

test "E05 Within against Wholly Within" {
    var s = Scenario.init(5400, 3600);
    const target = marine(&s, 1, 0, 2000, 2000).circle;
    const a = zergling(&s, 2, 0, 2300, 2000).circle;
    const b = zergling(&s, 2, 0, 2380, 2000).circle;
    const c = zergling(&s, 2, 0, 2500, 2000).circle;
    try expect(measure.unitWhollyWithin(&.{a}, target, 300));
    try expect(measure.unitWithin(&.{b}, target, 300));
    try expect(!measure.unitWhollyWithin(&.{b}, target, 300));
    try expect(!measure.unitWithin(&.{c}, target, 300));
    try expect(measure.unitWithin(&.{ a, b, c }, target, 300));
    try expect(!measure.unitWhollyWithin(&.{ a, b, c }, target, 300));

    try expect(measure.unitWithin(&.{at(2412, 2000, 49)}, target, 300));
    try expect(!measure.unitWithin(&.{at(2413, 2000, 49)}, target, 300));
    try expect(measure.unitWhollyWithin(&.{at(2314, 2000, 49)}, target, 300));
    try expect(!measure.unitWhollyWithin(&.{at(2315, 2000, 49)}, target, 300));
}

test "E21a bases overlap across elevations" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 1000, 1000, 1200, 1100);
    const above = marine(&s, 1, 0, 1100, 1050).circle;
    try expect(measure.basesOverlap(above, at(1100, 930, 63)));
    try expect(!measure.basesOverlap(above, at(1100, 870, 63)));
}

test "R-038 L20 any part of a base on HIGH GROUND" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    const on = marine(&s, 1, 0, 500, 500);
    const overhanging = marine(&s, 1, 0, 990, 800);
    const ground = marine(&s, 1, 0, 1100, 500);
    const flier = s.model(2, 0, 500, 500, 40, 2, true);
    var board = s.board();
    try expect(measure.partlyOnHighGround(&board, on));
    try expect(measure.partlyOnHighGround(&board, overhanging));
    try expect(!measure.partlyOnHighGround(&board, ground));
    try expect(!measure.partlyOnHighGround(&board, flier));
    board.present = 0;
    try expect(!measure.partlyOnHighGround(&board, on));
}

test "MID platforms and ramps are not HIGH GROUND" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 2, 0, 0, 1000, 1000);
    _ = s.rectangle(.ramp, 3, 2000, 0, 3000, 1000);
    const mid = marine(&s, 1, 0, 500, 500);
    const ramp = marine(&s, 1, 0, 2500, 500);
    const board = s.board();
    try expect(!measure.partlyOnHighGround(&board, mid));
    try expect(!measure.partlyOnHighGround(&board, ramp));
}

test "P12a the Zone of Influence reaches in from its Entry Edge" {
    var s = Scenario.init(5400, 3600);
    const battlefield = s.board().battlefield;
    const bottom = measure.zoneOfInfluence(battlefield, edge(.bottom, 0, 54), 6);
    try expectEqual(geometry.Point{ .x = 0, .y = 3000 }, bottom.box.min);
    try expectEqual(geometry.Point{ .x = 5400, .y = 3600 }, bottom.box.max);
    try expect(measure.withinZone(bottom, at(2000, 2937, 63)));
    try expect(!measure.withinZone(bottom, at(2000, 2936, 63)));

    const top = measure.zoneOfInfluence(battlefield, edge(.top, 10, 20), 6);
    try expectEqual(geometry.Point{ .x = 1000, .y = 0 }, top.box.min);
    try expectEqual(geometry.Point{ .x = 2000, .y = 600 }, top.box.max);
    const left = measure.zoneOfInfluence(battlefield, edge(.left, 10, 20), 6);
    try expectEqual(geometry.Point{ .x = 0, .y = 1000 }, left.box.min);
    try expectEqual(geometry.Point{ .x = 600, .y = 2000 }, left.box.max);
    const right = measure.zoneOfInfluence(battlefield, edge(.right, 10, 20), 6);
    try expectEqual(geometry.Point{ .x = 4800, .y = 1000 }, right.box.min);
    try expectEqual(geometry.Point{ .x = 5400, .y = 2000 }, right.box.max);
}

test "N01 Engagement Range is 1 inch edge to edge" {
    var s = Scenario.init(5400, 3600);
    const a = marine(&s, 1, 0, 1000, 1000);
    const near = zergling(&s, 2, 1, 1212, 1000);
    const far = zergling(&s, 3, 1, 1213, 1000);
    const friend = zergling(&s, 4, 0, 1000, 1150);
    const board = s.board();
    try expect(engagement.withinEngagementRange(a.circle, near.circle));
    try expect(!engagement.withinEngagementRange(a.circle, far.circle));
    try expect(engaged(&board, a, near));
    try expect(!engaged(&board, a, far));
    try expect(!engaged(&board, a, friend));
}

test "N02 Flying models never Engage" {
    var s = Scenario.init(5400, 3600);
    const a = marine(&s, 1, 0, 1000, 1000);
    const raven = s.model(2, 1, 1240, 1000, 40, 2, true);
    const board = s.board();
    try expect(engagement.withinEngagementRange(a.circle, raven.circle));
    try expect(!engaged(&board, a, raven));
}

test "R-197 a Holo Decoy is never Engaged, and Engages no one" {
    var s = Scenario.init(5400, 3600);
    const a = marine(&s, 1, 0, 1000, 1000);
    var decoy = zergling(&s, 2, 1, 1212, 1000);
    const board = s.board();
    try expect(engaged(&board, a, decoy));
    decoy.decoy = true;
    try expect(!engaged(&board, a, decoy));
    try expect(!engaged(&board, decoy, a));
}

test "R-025 N03 terrain of Size 2 between two models stops Engagement" {
    const cases = [_]struct { kind: geometry.Terrain.Kind, size: u8, engaged: bool }{
        .{ .kind = .wall, .size = 1, .engaged = true },
        .{ .kind = .wall, .size = 2, .engaged = false },
        .{ .kind = .grass, .size = 2, .engaged = false },
    };
    for (cases) |case| {
        var s = Scenario.init(5400, 3600);
        _ = s.rectangle(case.kind, case.size, 1080, 900, 1140, 1100);
        const a = marine(&s, 1, 0, 1000, 1000);
        const b = zergling(&s, 2, 1, 1212, 1000);
        var board = s.board();
        try expectEqual(case.engaged, engaged(&board, a, b));
        board.present = 0;
        try expect(engaged(&board, a, b));
    }
}

test "N04 HIGH GROUND and GROUND LEVEL never Engage" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    s.accessPoint(platform, .{ .x = 1000, .y = 400 }, .{ .x = 1000, .y = 600 });
    const above = marine(&s, 1, 0, 937, 500);
    const below = zergling(&s, 2, 1, 1060, 500);
    const board = s.board();
    try expect(!engaged(&board, above, below));
    try expect(!engaged(&board, below, above));
}

test "R-026 N05 MID Engages GROUND LEVEL at an Access Point" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 1, 0, 0, 1000, 1000);
    s.accessPoint(platform, .{ .x = 1000, .y = 400 }, .{ .x = 1000, .y = 600 });
    const above = marine(&s, 1, 0, 937, 500);
    const below = zergling(&s, 2, 1, 1060, 500);
    const aside = marine(&s, 3, 0, 937, 900);
    const past = zergling(&s, 4, 1, 1060, 900);
    const board = s.board();
    try expect(engaged(&board, above, below));
    try expect(engaged(&board, below, above));
    try expect(!engaged(&board, aside, past));
}

test "R-026 an oval base Engages across an Access Point by its tip" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 1, 0, 0, 1000, 1000);
    s.accessPoint(platform, .{ .x = 1000, .y = 400 }, .{ .x = 1000, .y = 600 });
    const above = marine(&s, 1, 0, 937, 500);
    var hydralisk = zergling(&s, 2, 1, 1200, 500);
    // Its centre is beyond radius + 1 inch, its tip within.
    hydralisk.circle = (geometry.Base{ .oval = .{ .radius = 25, .half_spine = 100 } })
        .at(hydralisk.circle.centre, 0);
    try expect(!engaged(&s.board(), above, zergling(&s, 3, 1, 1200, 500)));
    try expect(engaged(&s.board(), above, hydralisk));
}

test "R-026 MID Engages only where the Access Point leads" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    const ramp = s.rectangle(.ramp, 1, 1000, 400, 1600, 600);
    s.accessPoint(ramp, .{ .x = 1000, .y = 400 }, .{ .x = 1000, .y = 600 });
    s.accessPoint(ramp, .{ .x = 1600, .y = 400 }, .{ .x = 1600, .y = 600 });
    const above = marine(&s, 1, 0, 937, 500);
    const ramp_top = zergling(&s, 2, 1, 1060, 450);
    const ramp_foot = marine(&s, 3, 0, 1540, 500);
    const below = zergling(&s, 4, 1, 1660, 500);
    const beside = zergling(&s, 5, 0, 1060, 340);
    const board = s.board();
    try expectEqual(platform, geometry.standing(&board, above.circle, false).piece);
    try expect(engaged(&board, above, ramp_top));
    try expect(engaged(&board, ramp_foot, below));
    // The ramp's top leads onto the platform, not to the ground beside it.
    try expect(!engaged(&board, ramp_top, beside));
}

test "R-025 no surface under either base is terrain between them" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 2, 0, 0, 1000, 1000);
    _ = s.rectangle(.platform, 2, 1000, 0, 2000, 1000);
    const left = zergling(&s, 1, 0, 930, 500);
    // On the right platform and still over the left one.
    const straddling = marine(&s, 2, 1, 1050, 500);
    const board = s.board();
    try expect(engaged(&board, left, straddling));
    try expect(engaged(&board, straddling, left));
}

test "R-026 an Access Point of a stack leads to the highest piece under it" {
    var s = Scenario.init(5400, 3600);
    const bottom = s.rectangle(.platform, 1, 0, 0, 2000, 1000);
    const middle = s.rectangleOn(bottom, .platform, 1, 0, 0, 1000, 1000);
    const top = s.rectangleOn(middle, .platform, 1, 0, 0, 500, 1000);
    s.accessPoint(top, .{ .x = 500, .y = 400 }, .{ .x = 500, .y = 600 });
    const above = marine(&s, 1, 0, 437, 500);
    const below = zergling(&s, 2, 1, 560, 500);
    const board = s.board();
    try expect(engaged(&board, above, below));
    try expect(engaged(&board, below, above));
}

test "R-027 unconnected platforms of one level Engage" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    _ = s.rectangle(.platform, 3, 1050, 0, 2000, 1000);
    const a = marine(&s, 1, 0, 937, 500);
    const b = marine(&s, 2, 1, 1113, 500);
    try expect(engaged(&s.board(), a, b));
}

test "N07 a Unit is Engaged when any of its models is" {
    var s = Scenario.init(5400, 3600);
    _ = marine(&s, 1, 0, 600, 1000);
    _ = marine(&s, 1, 0, 1000, 1000);
    _ = zergling(&s, 2, 1, 1212, 1000);
    _ = zergling(&s, 2, 1, 1000, 1180);
    _ = zergling(&s, 3, 1, 3000, 1000);
    const board = s.board();
    try expect(engagement.unitsEngaged(&board, 1, 2));
    try expect(engagement.unitsEngaged(&board, 2, 1));
    try expect(!engagement.unitsEngaged(&board, 1, 3));
    var out: [4]engine.UnitId = undefined;
    const found = engagement.engagedEnemyUnits(&board, 1, &out);
    try std.testing.expectEqualSlices(engine.UnitId, &.{2}, found);
    try expectEqual(0, engagement.engagedEnemyUnits(&board, 3, &out).len);
}

fn engaged(board: *const geometry.Board, a: Body, b: Body) bool {
    return engagement.modelsEngaged(board, a, b);
}

test "E06 Coherency distance reaches down from HIGH GROUND" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 800, 800);
    const leading = zergling(&s, 1, 0, 700, 500).circle;
    const below = zergling(&s, 1, 0, 900, 500).circle;
    try expect(coherency.modelInCoherencyRange(leading, below, 300));
}

test "a Unit is in range when every model is Wholly Within of the Leading Model" {
    const models = [_]Circle{ at(2314, 2000, 49), at(2000, 2000, 63), at(1800, 2000, 49) };
    try expect(coherency.unitInCoherencyRange(&models, 1, 300));
    const strayed = [_]Circle{ at(2315, 2000, 49), at(2000, 2000, 63) };
    try expect(!coherency.unitInCoherencyRange(&strayed, 1, 300));
    // An ability may grant a longer distance.
    try expect(coherency.unitInCoherencyRange(&strayed, 1, 400));
}

fn marine(s: *Scenario, unit: engine.UnitId, owner: engine.PlayerId, x: i32, y: i32) Body {
    return s.model(unit, owner, x, y, 32, 2, false);
}

fn zergling(s: *Scenario, unit: engine.UnitId, owner: engine.PlayerId, x: i32, y: i32) Body {
    return s.model(unit, owner, x, y, 25, 1, false);
}

fn at(x: i32, y: i32, radius: i32) Circle {
    return .{ .centre = .{ .x = x, .y = y }, .radius = radius };
}

fn edge(side: data.DeploymentCard.Side, from: u8, to: u8) data.DeploymentCard.EntryEdge {
    return .{ .colour = .blue, .side = side, .from_inches = from, .to_inches = to };
}
