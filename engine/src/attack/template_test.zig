//! Which Models a Blast Template covers.

const std = @import("std");
const engine = @import("../root.zig");
const template = @import("template.zig");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
const centre = at(2000, 1500);

fn wallBetween(comptime size: u8) engine.Battlefield {
    const wall: []const Point = &.{
        .{ .x = 2100, .y = 1000 }, .{ .x = 2140, .y = 1000 },
        .{ .x = 2140, .y = 2000 }, .{ .x = 2100, .y = 2000 },
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = size, .footprint = wall }};
    return map;
}

/// Where a Model's centre goes to overlap the template by `overlap`.
fn reaching(s: *GameScenario, unit: engine.UnitId, overlap: i32) Point {
    const radius = s.unitOf(unit).models[0].base.circle.radius;
    return at(centre.x + template.radius + radius - overlap, centre.y);
}

fn weapon(unit: engine.UnitId, target: anytype) template.Mode {
    return .{ .weapon = .{ .primary = .{ .unit = unit, .model = 0 }, .target = target } };
}

test "a base only touching the template is not covered, one overlapping it is" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const near = try s.unit(1, .zergling, 1, &.{});
    const far = try s.unit(1, .zergling, 1, &.{});
    try s.place(near, &.{reaching(&s, near, 1)});
    try s.place(far, &.{reaching(&s, far, 0)});
    const reader = s.reader();
    const found = try template.cover(&reader, centre, .ability);
    try expectEqual(1, found.len);
    try expectEqual(near, found[0].unit);
}

test "a Unit counts each Model under the template" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const swarm = try s.put(1, .zergling, .{ .at = &.{ centre, at(2100, 1500), at(3500, 1500) } });
    const reader = s.reader();
    const found = try template.cover(&reader, centre, .ability);
    try expectEqual(1, found.len);
    try expectEqual(swarm, found[0].unit);
    try expectEqual(2, found[0].count);
    try expectEqual(0b011, found[0].models);
}

test "Size 2 terrain between the Target Point and a Model blocks it, Size 1 does not" {
    inline for ([_]u8{ 2, 1 }) |size| {
        var s = GameScenario.init(wallBetween(size));
        defer s.deinit();
        _ = try s.put(1, .zergling, .{ .at = &.{at(2250, 1500)} });
        const reader = s.reader();
        const found = try template.cover(&reader, centre, .ability);
        try expectEqual(if (size == 2) @as(usize, 0) else 1, found.len);
    }
}

test "a Model at another elevation is not covered" {
    const block: []const Point = &.{
        .{ .x = 2100, .y = 1000 }, .{ .x = 2400, .y = 1000 },
        .{ .x = 2400, .y = 2000 }, .{ .x = 2100, .y = 2000 },
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .platform, .size = 2, .footprint = block }};
    var s = GameScenario.init(map);
    defer s.deinit();
    _ = try s.put(1, .zergling, .{ .at = &.{at(2200, 1500)} });
    const low = try s.put(1, .zergling, .{ .at = &.{at(1900, 1500)} });
    const reader = s.reader();
    const found = try template.cover(&reader, centre, .ability);
    try expectEqual(1, found.len);
    try expectEqual(low, found[0].unit);
}

test "a Ground weapon spares Flying Models, an ability does not" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const primary = try s.put(1, .zergling, .{ .at = &.{centre} });
    const flyer = try s.put(1, .raven, .{ .at = &.{at(2100, 1500)} });
    const reader = s.reader();
    const weapon_hits = try template.cover(&reader, centre, weapon(primary, .ground));
    try expectEqual(1, weapon_hits.len);
    const ability_hits = try template.cover(&reader, centre, .ability);
    try expectEqual(2, ability_hits.len);
    try expectEqual(flyer, ability_hits[1].unit);
}

test "Spillover needs a Combat Tag shared with the Primary, the Primary comes first" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try s.put(1, .roach, .{ .at = &.{at(1900, 1500)} });
    const primary = try s.put(1, .zergling, .{ .at = &.{centre} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(2000, 1650)} });
    _ = try s.put(1, .raven, .{ .at = &.{at(2000, 1350)} });
    const reader = s.reader();
    const found = try template.cover(&reader, centre, weapon(primary, .ground));
    try expectEqual(3, found.len);
    try expectEqual(primary, found[0].unit);
    var units: [2]engine.UnitId = .{ found[1].unit, found[2].unit };
    std.mem.sort(engine.UnitId, &units, {}, std.sort.asc(engine.UnitId));
    try expect(units[0] == roach and units[1] == marine);
}

test "coversMost: wholly inside when the template is wider, wholly within when it is smaller" {
    const at_origin = at(0, 0);
    const small: engine.geometry.Circle = .{ .centre = at_origin, .radius = template.radius - 50 };
    // Slack 50: the boundary is legal, one step beyond is not.
    try expect(template.coversMost(small, at(50, 0)));
    try expect(!template.coversMost(small, at(51, 0)));
    try expect(template.coversMost(small, at(0, -50)));
    try expect(!template.coversMost(small, at(0, -51)));
    const big: engine.geometry.Circle = .{ .centre = at_origin, .radius = template.radius + 50 };
    try expect(template.coversMost(big, at(50, 0)));
    try expect(!template.coversMost(big, at(51, 0)));
    // Equal radii: only the base's own centre.
    const equal: engine.geometry.Circle = .{ .centre = at_origin, .radius = template.radius };
    try expect(template.coversMost(equal, at_origin));
    try expect(!template.coversMost(equal, at(1, 0)));
    // A wild client value neither trips an assert nor overflows.
    const wild = std.math.maxInt(i32);
    try expect(!template.coversMost(small, at(wild, 0)));
    try expect(!template.coversMost(small, at(0, -wild)));
}

test "coversMost: an oval inside a wider template, a template within a longer oval" {
    const oval: engine.geometry.Base = .{ .oval = .{ .radius = 79, .half_spine = 118 } };
    // Reach 197 < 250: spine ends within 250 - 79 of the template's centre.
    const lying = oval.at(at(0, 0), 0);
    try expect(template.coversMost(lying, at(53, 0)));
    try expect(!template.coversMost(lying, at(54, 0)));
    try expect(template.coversMost(lying, at(0, 123)));
    try expect(!template.coversMost(lying, at(0, 124)));
    // As wide as the template but longer: it slides along the spine, centred across it.
    const long: engine.geometry.Base = .{
        .oval = .{ .radius = template.radius, .half_spine = 40 },
    };
    const standing = long.at(at(0, 0), 16);
    try expect(template.coversMost(standing, at(0, 0)));
    try expect(template.coversMost(standing, at(0, -40)));
    try expect(!template.coversMost(standing, at(0, -41)));
    try expect(!template.coversMost(standing, at(1, 0)));
}

test "placement: null centres on the base, a legal centre is kept, an illegal one is null" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const unit = try s.unit(1, .zergling, 1, &.{});
    try s.place(unit, &.{centre});
    const reader = s.reader();
    const primary: engine.Event.ModelRef = .{ .unit = unit, .model = 0 };
    try expectEqual(centre, template.placement(&reader, primary, null).?);
    try expectEqual(at(2100, 1500), template.placement(&reader, primary, at(2100, 1500)).?);
    try expectEqual(null, template.placement(&reader, primary, at(2400, 1500)));
}

test "a Blast Template covers a Hydralisk's whole oval Base where it wholly holds it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.dataBaseSizes();
    const hydralisk = try s.put(0, .hydralisk, .{ .at = &.{centre} });
    const model = s.unitOf(hydralisk).models[0];
    const oval = model.base.at(model.position, model.facing);
    // The template (250) is wider than the oval's reach (197): the oval stays wholly inside it.
    // Along its length it may be slid 250 - 197 = 53, across it 123 (123^2 + 118^2 < 171^2).
    try expect(template.coversMost(oval, at(centre.x + 53, centre.y)));
    try expect(!template.coversMost(oval, at(centre.x + 54, centre.y)));
    try expect(template.coversMost(oval, at(centre.x, centre.y + 123)));
    try expect(!template.coversMost(oval, at(centre.x, centre.y + 124)));
}

const polygon = engine.geometry.polygon;

test "a Flamer Template runs 8 inches from the attacker's edge, 1 inch wide growing to 3" {
    const attacker: engine.geometry.Circle = .{ .centre = at(0, 0), .radius = 50 };
    const quad = template.flamer(attacker, at(1000, 0)).?;
    try expect(polygon.hasPositiveWinding(&quad));
    try expect(polygon.containsPoint(&quad, at(450, 0)));
    try expect(polygon.containsPoint(&quad, at(850, 149)));
    try expect(polygon.containsPoint(&quad, at(50, -49)));
    try expect(!polygon.containsPoint(&quad, at(851, 0)));
    try expect(!polygon.containsPoint(&quad, at(850, 151)));
    try expect(!polygon.containsPoint(&quad, at(49, 0)));
    try expect(!polygon.containsPoint(&quad, at(50, 51)));
    // Aimed at its own centre it points nowhere.
    try expectEqual(null, template.flamer(attacker, at(0, 0)));
}

/// A Marine at (1000, 1500) aims at a Zergling (the primary) at (1400, 1500).
const Flame = struct {
    s: GameScenario,
    attacker: engine.UnitId,
    primary: engine.UnitId,

    fn init(map: engine.Battlefield) !Flame {
        var s = GameScenario.init(map);
        errdefer s.deinit();
        const attacker = try s.put(0, .marine, .{ .at = &.{at(1000, 1500)} });
        const primary = try s.put(1, .zergling, .{ .at = &.{at(1400, 1500)} });
        return .{ .s = s, .attacker = attacker, .primary = primary };
    }

    fn covered(f: *Flame) ![]const template.Covered {
        const reader = f.s.reader();
        const body = f.s.unitOf(f.attacker).models[0].base.circle;
        const from: engine.geometry.Circle = .{ .centre = at(1000, 1500), .radius = body.radius };
        const quad = template.flamer(from, at(1400, 1500)).?;
        return template.coverShape(&reader, .{ .flamer = quad }, .{ .weapon = .{
            .primary = .{ .unit = f.primary, .model = 0 },
            .target = .all,
            .from = .{ .unit = f.attacker, .model = 0 },
        } });
    }
};

test "a Flamer Template covers Models beside its axis, not those behind the attacker" {
    var f = try Flame.init(open_ground);
    defer f.s.deinit();
    const beside = try f.s.put(1, .zergling, .{ .at = &.{at(1400, 1600)} });
    _ = try f.s.put(1, .zergling, .{ .at = &.{at(900, 1500)} });
    _ = try f.s.put(1, .zergling, .{ .at = &.{at(1400, 1900)} });
    const found = try f.covered();
    try expectEqual(2, found.len);
    try expectEqual(f.primary, found[0].unit);
    try expectEqual(beside, found[1].unit);
}

test "Size 2 terrain between the attacker and a covered Model blocks it, beside it does not" {
    const between: []const Point = &.{
        .{ .x = 1200, .y = 1400 }, .{ .x = 1240, .y = 1400 },
        .{ .x = 1240, .y = 1700 }, .{ .x = 1200, .y = 1700 },
    };
    const beside_target: []const Point = &.{
        .{ .x = 1300, .y = 1540 }, .{ .x = 1500, .y = 1540 },
        .{ .x = 1500, .y = 1560 }, .{ .x = 1300, .y = 1560 },
    };
    for ([_]struct { wall: []const Point, found: usize }{
        .{ .wall = between, .found = 0 },
        .{ .wall = beside_target, .found = 2 },
    }) |case| {
        var map = open_ground;
        map.terrain = &.{.{ .kind = .wall, .size = 2, .footprint = case.wall }};
        var f = try Flame.init(map);
        defer f.s.deinit();
        _ = try f.s.put(1, .zergling, .{ .at = &.{at(1400, 1600)} });
        try expectEqual(case.found, (try f.covered()).len);
    }
}

test "a Flamer Template never covers its own Model, whichever way it points" {
    const aims = [_][2]i32{
        .{ 300, 300 },  .{ 300, 0 },    .{ 300, -300 }, .{ 0, -300 }, .{ -300, -300 },
        .{ -300, 0 },   .{ -300, 300 }, .{ 0, 300 },    .{ 300, 70 }, .{ 123, 291 },
        .{ -271, 133 }, .{ 77, -299 },  .{ 211, 211 },  .{ 53, 311 }, .{ -199, -233 },
    };
    for (aims) |aim| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const attacker = try s.put(0, .marine, .{ .at = &.{at(1000, 1500)} });
        const target = try s.put(1, .zergling, .{ .at = &.{at(1000 + aim[0], 1500 + aim[1])} });
        const reader = s.reader();
        const radius = s.unitOf(attacker).models[0].base.circle.radius;
        const from: engine.geometry.Circle = .{ .centre = at(1000, 1500), .radius = radius };
        const quad = template.flamer(from, at(1000 + aim[0], 1500 + aim[1])).?;
        const found = try template.coverShape(&reader, .{ .flamer = quad }, .{ .weapon = .{
            .primary = .{ .unit = target, .model = 0 },
            .target = .all,
            .from = .{ .unit = attacker, .model = 0 },
        } });
        for (found) |covered| try expect(covered.unit != attacker);
    }
}
