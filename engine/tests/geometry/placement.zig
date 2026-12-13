//! Follower placement and composite endpoint rules (G0 §6).

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const geometry = engine.geometry;
const Scenario = @import("../scenario.zig").Scenario;
const Point = geometry.Point;
const Mover = geometry.obstacles.Mover;
const Obstacles = geometry.obstacles.Obstacles;
const rules = geometry.movement_rules;
const coherency = geometry.coherency;
const followers = geometry.place_followers;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

const zergling: Mover = .{ .unit = 1, .owner = 0, .radius = 49, .size = 1, .flying = false };
const marine: Mover = .{ .unit = 1, .owner = 0, .radius = 63, .size = 2, .flying = false };
const raven: Mover = .{ .unit = 1, .owner = 0, .radius = 79, .size = 2, .flying = true };

/// A board's obstacles, kept in an arena for the length of one test.
const Built = struct {
    arena: std.heap.ArenaAllocator,
    board: geometry.Board,

    fn init(s: *const Scenario) Built {
        return .{ .arena = .init(std.testing.allocator), .board = s.board() };
    }

    fn deinit(built: *Built) void {
        built.arena.deinit();
    }

    fn obstacles(built: *Built, mover: Mover, pass_through: []const engine.UnitId) !Obstacles {
        return .build(built.arena.allocator(), &built.board, mover, pass_through);
    }
};

/// Whether a Move may end at `end` beside one enemy model.
fn besideEnemy(mover: Mover, enemy_flying: bool, enemy_x: i32, end: Point) !bool {
    var s = Scenario.init(5400, 3600);
    _ = s.model(2, 1, enemy_x, 1000, 32, 2, enemy_flying);
    var built = Built.init(&s);
    defer built.deinit();
    return rules.moveEndpointLegal(&try built.obstacles(mover, &.{}), end);
}

test "R-042 N08 N09 a ground Model may not end within 1 inch of an enemy ground Model" {
    const end = at(1000, 1000);
    try expect(!try besideEnemy(marine, false, 1226, end));
    try expect(try besideEnemy(marine, false, 1227, end));
    try expect(try besideEnemy(marine, true, 1130, end));
}

test "R-197 a Holo Decoy keeps no Model from ending within 1 inch of it, and needs no space" {
    const end = at(1000, 1000);
    var s = Scenario.init(5400, 3600);
    _ = s.model(2, 1, 1226, 1000, 32, 2, false);
    s.bodies[0].decoy = true;
    var built = Built.init(&s);
    defer built.deinit();
    try expect(rules.moveEndpointLegal(&try built.obstacles(marine, &.{}), end));
    // A Decoy mover ends beside an ordinary enemy as well.
    var plain = Scenario.init(5400, 3600);
    _ = plain.model(2, 1, 1226, 1000, 32, 2, false);
    var built_plain = Built.init(&plain);
    defer built_plain.deinit();
    try expect(!rules.moveEndpointLegal(&try built_plain.obstacles(marine, &.{}), end));
    var decoy_mover = marine;
    decoy_mover.decoy = true;
    try expect(rules.moveEndpointLegal(&try built_plain.obstacles(decoy_mover, &.{}), end));
}

test "P06 a Flying Model ends at least 1 inch from enemy fliers only" {
    const end = at(1000, 1000);
    try expect(try besideEnemy(raven, false, 1142, end));
    try expect(!try besideEnemy(raven, true, 1241, end));
    try expect(try besideEnemy(raven, true, 1242, end));
}

test "R-032 P06 a Flying Model ends on grass but on no other terrain" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 900, 1100, 1100);
    _ = s.rectangle(.grass, 2, 2000, 900, 2300, 1100);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(raven, &.{});
    try expect(!rules.moveEndpointLegal(&obstacles, at(1050, 1000)));
    try expect(rules.moveEndpointLegal(&obstacles, at(2150, 1000)));
}

test "P05 the whole Base ends on the battlefield" {
    var s = Scenario.init(5400, 3600);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(!rules.moveEndpointLegal(&obstacles, at(62, 500)));
    try expect(rules.moveEndpointLegal(&obstacles, at(63, 500)));
}

test "E21b no Model ends under another's overhang" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 1000, 1000, 1200, 1100);
    _ = s.model(2, 0, 1100, 1050, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    try expect(!rules.moveEndpointLegal(&obstacles, at(1100, 930)));
}

test "R-037 N10 a charge ends within Engagement Range of every target and of no other enemy" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    _ = s.model(3, 1, 1180, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const end = at(1090, 1150);
    const obstacles = try built.obstacles(zergling, &.{});
    try expect(rules.chargeEndpointLegal(&obstacles, &.{end}, &.{ 2, 3 }));
    try expect(!rules.chargeEndpointLegal(&obstacles, &.{end}, &.{2}));
    try expect(!rules.chargeEndpointLegal(&obstacles, &.{at(1000, 1150)}, &.{ 2, 3 }));
    // The Charge Roll Distance is compared with the path's length.
    const path = geometry.traverse.checkPath(&obstacles, at(1000, 2000), &.{}, end);
    try expectEqual(854, path.ok);

    _ = s.model(4, 1, 1250, 1250, 25, 1, false);
    var crowded = Built.init(&s);
    defer crowded.deinit();
    const with_other = try crowded.obstacles(zergling, &.{});
    try expect(!rules.chargeEndpointLegal(&with_other, &.{end}, &.{ 2, 3 }));
}

test "P12b a Deploy may not end within the enemy's Zone of Influence" {
    var s = Scenario.init(5400, 3600);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    const edge: data.DeploymentCard.EntryEdge = .{
        .colour = .blue,
        .side = .bottom,
        .from_inches = 0,
        .to_inches = 54,
    };
    const zone = geometry.measure.zoneOfInfluence(built.board.battlefield, edge, 6);
    try expect(!rules.deployEndpointLegal(&obstacles, at(2000, 2937), &.{zone}));
    try expect(rules.deployEndpointLegal(&obstacles, at(2000, 2936), &.{zone}));
}

/// The p36 diagram: a wall between the Leading Model and the Marine on its left.
fn behindWall(s: *Scenario, with_go_between: bool) void {
    _ = s.rectangle(.wall, 2, 880, 800, 920, 1100);
    _ = s.model(1, 0, 1000, 1000, 32, 2, false);
    _ = s.model(1, 0, 800, 1000, 32, 2, false);
    if (with_go_between) _ = s.model(1, 0, 900, 1200, 32, 2, false);
}

fn inCoherency(s: *const Scenario, pass_through: []const engine.UnitId) !bool {
    var built = Built.init(s);
    defer built.deinit();
    var models: [8]geometry.Circle = undefined;
    var count: usize = 0;
    for (built.board.bodies) |body| {
        if (body.unit != 1) continue;
        models[count] = body.circle;
        count += 1;
    }
    const obstacles = try built.obstacles(marine, pass_through);
    return coherency.unitInCoherency(&obstacles, models[0..count], 0);
}

test "R-030 E07 E08 Coherency needs a chain of links to the Leading Model" {
    var linked = Scenario.init(5400, 3600);
    behindWall(&linked, true);
    try expect(try inCoherency(&linked, &.{}));
    var cut = Scenario.init(5400, 3600);
    behindWall(&cut, false);
    try expect(!try inCoherency(&cut, &.{}));
}

test "E09c a Model may be set on the far side of an engaged enemy" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1000, 32, 2, false);
    _ = s.model(1, 0, 1236, 1000, 32, 2, false);
    _ = s.model(2, 1, 1112, 1000, 25, 1, false);
    try expect(try inCoherency(&s, &.{2}));
    try expect(!try inCoherency(&s, &.{}));
}

test "a Model out of range, and one linked only through it, are out of Coherency" {
    var s = Scenario.init(5400, 3600);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(marine, &.{});
    const models = [_]geometry.Circle{
        baseAt(at(1000, 1000), marine),
        baseAt(at(1150, 1000), marine),
        baseAt(at(2000, 1000), marine),
        baseAt(at(2150, 1000), marine),
    };
    const linked = coherency.modelsInCoherency(&obstacles, &models, 0);
    try expectEqual(2, linked.count());
    try expect(linked.isSet(0));
    try expect(linked.isSet(1));
}

test "a held Model stays where it is put and the others are set around it" {
    var s = Scenario.init(5400, 3600);
    for (0..3) |i| _ = s.model(1, 0, 1000 + @as(i32, @intCast(i)) * 150, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const arena = built.arena.allocator();
    const obstacles = try built.obstacles(marine, &.{});
    const path = [_]Point{ at(1000, 1000), at(1000, 1400) };
    const held = [_]followers.Held{.{ .model = 2, .at = at(1000, 1550), .facing = 0 }};
    const found = try followers.placeFollowersHolding(
        arena,
        &obstacles,
        .move,
        .keep_shape,
        0,
        &path,
        &held,
    );
    try expectEqual(at(1000, 1550), found.spots[1].at.?);
    try expect(found.inCoherency());
    const moved = found.spots[0].at.?;
    try expect(!geometry.circlesOverlap(baseAt(moved, marine), baseAt(at(1000, 1550), marine)));
}

/// Places Unit 1, its first Model leading to `to`, and checks what must hold of any Placement.
fn place(built: *Built, mover: Mover, rule: rules.EndRule, to: Point) !followers.Placement {
    const from = built.board.bodies[0].circle.centre;
    return placeAlong(built, mover, rule, &.{ from, to });
}

/// As `place`, the Leading Model going along `path`.
fn placeAlong(
    built: *Built,
    mover: Mover,
    rule: rules.EndRule,
    path: []const Point,
) !followers.Placement {
    const arena = built.arena.allocator();
    const obstacles = try built.obstacles(mover, &.{});
    const found = try followers.placeFollowers(arena, &obstacles, rule, .keep_shape, 0, path);
    const to = path[path.len - 1];
    const leader: geometry.Circle = .{ .centre = to, .radius = mover.radius };
    for (found.spots, 0..) |spot, index| {
        const centre = spot.at orelse continue;
        const base: geometry.Circle = .{ .centre = centre, .radius = mover.radius };
        try expect(rules.modelEndpointLegal(&obstacles, rule, centre));
        try expect(!geometry.circlesOverlap(base, leader));
        const within = coherency.modelInCoherencyRange(leader, base, 300);
        try expectEqual(within, spot.in_coherency);
        for (found.spots[index + 1 ..]) |other| {
            const there = other.at orelse continue;
            const beside: geometry.Circle = .{ .centre = there, .radius = mover.radius };
            try expect(!geometry.circlesOverlap(base, beside));
        }
    }
    return found;
}

/// Unit 1 in rows of five, its Leading Model at (x, y).
fn marines(s: *Scenario, count: usize, x: i32, y: i32) void {
    for (0..count) |index| {
        const column: i32 = @intCast(index % 5);
        const row: i32 = @intCast(index / 5);
        _ = s.model(1, 0, x + 130 * column, y + 130 * row, 32, 2, false);
    }
}

test "followers keep their offsets where they may" {
    var s = Scenario.init(5400, 3600);
    marines(&s, 3, 1000, 1000);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try place(&built, marine, .move, at(2000, 2000));
    try expectEqual(2, found.spots.len);
    try expectEqual(1, found.spots[0].model);
    try expectEqual(at(2130, 2000), found.spots[0].at.?);
    try expectEqual(at(2260, 2000), found.spots[1].at.?);
    try expect(found.inCoherency());
}

test "a follower that cannot keep its offset takes a legal spot nearby" {
    var s = Scenario.init(5400, 3600);
    marines(&s, 2, 1000, 1000);
    _ = s.rectangle(.wall, 1, 2150, 1900, 2300, 2100);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try place(&built, marine, .move, at(2000, 2000));
    // The wall at x 2150 pushes x down to 2087, which the Leading Model's Base also covers.
    try expect(!std.meta.eql(at(2130, 2000), found.spots[0].at.?));
    try expect(found.inCoherency());
}

test "a follower behind a wall keeps its offset by linking through another" {
    var s = Scenario.init(5400, 3600);
    behindWall(&s, true);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try place(&built, marine, .move, at(1000, 1000));
    try expectEqual(at(800, 1000), found.spots[0].at.?);
    try expectEqual(at(900, 1200), found.spots[1].at.?);
}

test "a Deploying Unit, all on one point, is spread around the Leading Model" {
    var s = Scenario.init(5400, 3600);
    for (0..10) |_| _ = s.model(1, 0, 2000, 63, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try place(&built, marine, .move, at(2000, 600));
    try expect(found.inCoherency());
}

test "followers keep more than 1 inch from enemies, except charge targets" {
    var s = Scenario.init(5400, 3600);
    marines(&s, 3, 1000, 1000);
    _ = s.model(2, 1, 2130, 1800, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const moved = try place(&built, marine, .move, at(2000, 2000));
    try expect(!std.meta.eql(at(2130, 2000), moved.spots[0].at.?));
    const charged = try place(&built, marine, .{ .charge = &.{2} }, at(2000, 2000));
    try expectEqual(at(2130, 2000), charged.spots[0].at.?);
}

/// A closed room around y 2000, 1.28 inches high, between x0 and x1.
fn room(s: *Scenario, x0: i32, x1: i32) void {
    _ = s.rectangle(.wall, 2, x0 - 50, 1886, x1 + 50, 1936);
    _ = s.rectangle(.wall, 2, x0 - 50, 2064, x1 + 50, 2114);
    _ = s.rectangle(.wall, 2, x0 - 50, 1936, x0, 2064);
    _ = s.rectangle(.wall, 2, x1, 1936, x1 + 50, 2064);
}

test "R-001 a Model with no linked spot is a casualty, though it would fit elsewhere" {
    var s = Scenario.init(5400, 3600);
    marines(&s, 3, 500, 500);
    room(&s, 1937, 2200);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try place(&built, marine, .move, at(2000, 2000));
    try expect(found.spots[0].at != null);
    try expectEqual(null, found.spots[1].at);
    try expect(!found.spots[1].in_coherency);
    try expect(!found.inCoherency());
}

test "a Model with no room within 3 inches is set as close as it can be" {
    var s = Scenario.init(5400, 3600);
    marines(&s, 5, 500, 500);
    room(&s, 1937, 2700);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try place(&built, marine, .move, at(2000, 2000));
    var beyond: u32 = 0;
    for (found.spots) |spot| {
        try expect(spot.at != null);
        beyond += @intFromBool(!spot.in_coherency);
    }
    // Centres up to x 2300 are Wholly Within 3 inches: room for two Models after the leader.
    try expectEqual(2, beyond);
}

test "R-001 a linked spot far from the Leading Model still saves a Model" {
    var s = Scenario.init(5400, 3600);
    marines(&s, 12, 500, 500);
    room(&s, 1937, 4000);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try place(&built, marine, .move, at(2000, 2000));
    var farthest: i32 = 0;
    for (found.spots) |spot| farthest = @max(farthest, spot.at.?.x - 2000);
    // Eleven Models in single file, 1.26 inches or a little more apart.
    try expect(farthest > 1300);
}

/// A Zone of Influence far from where these tests deploy.
const far_zone: geometry.measure.Zone = .{ .box = .{ .min = at(0, 3000), .max = at(5400, 3600) } };

test "a Deploy sets every Model In Coherency" {
    var s = Scenario.init(5400, 3600);
    for (0..10) |_| _ = s.model(1, 0, 2000, 63, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try place(&built, marine, .{ .deploy = &.{far_zone} }, at(2000, 600));
    try expect(found.inCoherency());
}

/// A Deploy into a room from x 1937 to `x1`, which cannot hold the Unit within 3 inches.
fn deployIntoRoom(count: usize, x1: i32) !void {
    var s = Scenario.init(5400, 3600);
    for (0..count) |_| _ = s.model(1, 0, 500, 63, 32, 2, false);
    room(&s, 1937, x1);
    var built = Built.init(&s);
    defer built.deinit();
    const result = place(&built, marine, .{ .deploy = &.{far_zone} }, at(2000, 2000));
    try std.testing.expectError(error.DeployRefused, result);
}

test "a Deploy is refused rather than leave a Model out of Coherency or remove it" {
    // The last two would be set beyond 3 inches.
    try deployIntoRoom(5, 2700);
    // The last has nowhere to go.
    try deployIntoRoom(3, 2200);
}

test "R-044 a charge must Engage its target, not only come within 1 inch of it" {
    var walled = Scenario.init(5400, 3600);
    _ = walled.rectangle(.wall, 2, 1070, 900, 1100, 1100);
    _ = walled.model(2, 1, 1180, 1000, 32, 2, false);
    var behind = Built.init(&walled);
    defer behind.deinit();
    const blocked = try behind.obstacles(zergling, &.{});
    try expect(!rules.chargeEndpointLegal(&blocked, &.{at(1000, 1000)}, &.{2}));

    var raised = Scenario.init(5400, 3600);
    _ = raised.rectangle(.platform, 3, 0, 0, 1000, 2000);
    _ = raised.model(2, 1, 900, 1000, 32, 2, false);
    var below = Built.init(&raised);
    defer below.deinit();
    const ground = try below.obstacles(zergling, &.{});
    try expect(!rules.chargeEndpointLegal(&ground, &.{at(1060, 1000)}, &.{2}));
}

test "8.5.3 Grass the charger ends on is gone before Engagement is checked" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.grass, 2, 1000, 900, 1200, 1100);
    _ = s.model(2, 1, 1180, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(zergling, &.{});
    try expect(rules.chargeEndpointLegal(&obstacles, &.{at(1060, 1000)}, &.{2}));
}

test "8.5.3 Grass the charger's path crosses is gone before Engagement is checked" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.grass, 2, 1095, 800, 1110, 1200);
    _ = s.model(2, 1, 1180, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const obstacles = try built.obstacles(zergling, &.{});
    const end = at(1040, 1000);
    // The Base clips the top of the Grass, then goes round it.
    const through = [_]Point{ at(1102, 600), at(1102, 780), at(1040, 780), end };
    try expect(rules.chargeEndpointLegal(&obstacles, &through, &.{2}));
    try expect(!rules.chargeEndpointLegal(&obstacles, &.{ at(1040, 600), end }, &.{2}));
}

test "8.5.3 a follower links through an enemy the Leading Model engages once Grass is gone" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.grass, 2, 980, 900, 1050, 1100);
    _ = s.model(1, 0, 1000, 1500, 32, 2, false);
    _ = s.model(1, 0, 1236, 1500, 32, 2, false);
    _ = s.model(2, 1, 1112, 1000, 25, 1, false);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try place(&built, marine, .{ .charge = &.{2} }, at(1000, 1000));
    try expectEqual(at(1236, 1000), found.spots[0].at.?);
}

/// Places Unit 1 for a goal, its Leading Model going straight to `to`; Unit 2 may be engaged.
fn placeFor(built: *Built, mover: Mover, goal: followers.Goal, to: Point) !followers.Placement {
    const arena = built.arena.allocator();
    const obstacles = try built.obstacles(mover, &.{});
    const path = [_]Point{ built.board.bodies[0].circle.centre, to };
    const rule: rules.EndRule = .{ .charge = &.{2} };
    return followers.placeFollowers(arena, &obstacles, rule, goal, 0, &path);
}

fn baseAt(centre: Point, mover: Mover) geometry.Circle {
    return .{ .centre = centre, .radius = mover.radius };
}

/// Whether a Base at `centre` touches an enemy Model, and whether it is within 1 inch of one.
fn touches(board: *const geometry.Board, mover: Mover, centre: Point) struct { bool, bool } {
    var contact = false;
    var near = false;
    for (board.bodies) |body| {
        if (body.owner == mover.owner) continue;
        contact = contact or geometry.inBaseContact(baseAt(centre, mover), body.circle);
        near = near or geometry.circlesWithin(baseAt(centre, mover), body.circle, 100);
    }
    return .{ contact, near };
}

/// `count` Models of Unit 1 in a line at y 1700.
fn zerglings(s: *Scenario, count: usize) void {
    for (0..count) |index| {
        const x = 1000 + 110 * @as(i32, @intCast(index));
        _ = s.model(1, 0, x, 1700, 25, 1, false);
    }
}

test "8.7.7 charging followers take Base-to-Base contact with the targets" {
    var s = Scenario.init(5400, 3600);
    zerglings(&s, 3);
    for ([_]i32{ 1000, 1130, 1260 }) |x| _ = s.model(2, 1, x, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try placeFor(&built, zergling, .{ .charge = &.{2} }, at(1130, 1113));
    try expect(found.inCoherency());
    for (found.spots) |spot| {
        const contact, _ = touches(&built.board, zergling, spot.at.?);
        try expect(contact);
    }
}

test "8.7.7 followers with no room for contact end within 1 inch of the targets" {
    var s = Scenario.init(5400, 3600);
    zerglings(&s, 10);
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try placeFor(&built, zergling, .{ .charge = &.{2} }, at(1000, 1112));
    try expect(found.inCoherency());
    var in_contact: u32 = 0;
    for (found.spots) |spot| {
        const contact, const near = touches(&built.board, zergling, spot.at.?);
        in_contact += @intFromBool(contact);
        try expect(near);
    }
    // Seven 25 mm Bases fit round a 32 mm one, the Leading Model's among them.
    try expect(in_contact >= 5);
    try expect(in_contact <= 6);
}

/// Walls round three sides of an enemy at (1000, 1000), with a Unit of two below it.
fn pocket(s: *Scenario) void {
    zerglings(s, 2);
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    _ = s.rectangle(.wall, 2, 900, 800, 936, 1150);
    _ = s.rectangle(.wall, 2, 1064, 800, 1100, 1150);
    _ = s.rectangle(.wall, 2, 936, 900, 1064, 936);
}

test "8.7.7 a follower walled off from the targets stays close to the Leading Model" {
    var s = Scenario.init(5400, 3600);
    pocket(&s);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try placeFor(&built, zergling, .{ .charge = &.{2} }, at(1000, 1200));
    const centre = found.spots[0].at.?;
    var there = built.board.bodies[1];
    there.circle.centre = centre;
    try expect(!geometry.engagement.modelsEngaged(&built.board, there, built.board.bodies[2]));
    try expect(found.inCoherency());
    const leader = baseAt(at(1000, 1200), zergling);
    try expect(geometry.circlesWithin(baseAt(centre, zergling), leader, 25));
}

test "8.8.1 Close Ranks leaves a pinned Model and puts the others in contact" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1300, 32, 2, false);
    // In Base-to-Base contact with the second enemy.
    _ = s.model(1, 0, 1130, 1126, 32, 2, false);
    _ = s.model(1, 0, 1000, 1450, 32, 2, false);
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    _ = s.model(2, 1, 1130, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const goal: followers.Goal = .{ .close_ranks = .{ .engaged = &.{2}, .pinned = &.{1} } };
    const found = try placeFor(&built, marine, goal, at(1000, 1126));
    try expectEqual(at(1130, 1126), found.spots[0].at.?);
    const contact, _ = touches(&built.board, marine, found.spots[1].at.?);
    try expect(contact);
    try expect(found.inCoherency());
}

test "8.8.1 Close Ranks falls back to contact with a fighting friend" {
    var s = Scenario.init(5400, 3600);
    pocket(&s);
    var built = Built.init(&s);
    defer built.deinit();
    const goal: followers.Goal = .{ .close_ranks = .{ .engaged = &.{2}, .pinned = &.{} } };
    const found = try placeFor(&built, zergling, goal, at(1000, 1112));
    const base = baseAt(found.spots[0].at.?, zergling);
    try expect(geometry.inBaseContact(base, baseAt(at(1000, 1112), zergling)));
}

/// A Marine at (1000, 1000) charging Unit 2.
fn chargeFrom(built: *Built, distance: u32, prefer: Point) !?geometry.paths.Path {
    const arena = built.arena.allocator();
    const obstacles = try built.obstacles(marine, &.{});
    const start = at(1000, 1000);
    const find = geometry.charge_end.findChargeEnd;
    return find(arena, &obstacles, start, distance, &.{2}, prefer);
}

test "R-050 a Charge succeeds at exactly the distance needed, and not below" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1000, 32, 2, false);
    _ = s.model(2, 1, 1926, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const found = (try chargeFrom(&built, 700, at(1926, 1000))).?;
    try expectEqual(at(1700, 1000), found.points[found.points.len - 1]);
    try expectEqual(700, found.length);
    try expectEqual(null, try chargeFrom(&built, 699, at(1926, 1000)));
}

test "R-051 the Charge search misses an end narrower than its 0.25 inch grid" {
    // A corridor between two walls whose legal centre line is 10 wide: no grid point
    // from the start falls in it, and no contact spot either. Widening it takes in y = 1000.
    for ([_]struct { below_top: i32, found: bool }{
        .{ .below_top = 944, .found = false },
        .{ .below_top = 900, .found = true },
    }) |case| {
        var s = Scenario.init(5400, 3600);
        _ = s.model(1, 0, 1000, 1000, 32, 2, false);
        _ = s.model(2, 1, 1800, 1031, 32, 2, false);
        _ = s.rectangle(.wall, 2, 1300, 0, 2400, case.below_top);
        _ = s.rectangle(.wall, 2, 1300, 1080, 2400, 3600);
        var built = Built.init(&s);
        defer built.deinit();
        const result = try chargeFrom(&built, 900, at(1800, 1031));
        try expectEqual(case.found, result != null);
    }
}

test "R-050 the engine's Charge end is on the nominated model's side" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1000, 32, 2, false);
    _ = s.model(2, 1, 1500, 700, 32, 2, false);
    _ = s.model(2, 1, 1500, 1300, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const upper = (try chargeFrom(&built, 900, at(1500, 700))).?;
    try expect(upper.points[upper.points.len - 1].y < 1000);
    const lower = (try chargeFrom(&built, 900, at(1500, 1300))).?;
    try expect(lower.points[lower.points.len - 1].y > 1000);
}

test "R-037 R-050 the Charge path goes round a wall and is measured along it" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1000, 32, 2, false);
    _ = s.model(2, 1, 1600, 1000, 32, 2, false);
    _ = s.rectangle(.wall, 2, 1250, 800, 1300, 1200);
    var built = Built.init(&s);
    defer built.deinit();
    // 374 in a straight line, but the way round the wall is longer.
    try expectEqual(null, try chargeFrom(&built, 450, at(1600, 1000)));
    const found = (try chargeFrom(&built, 900, at(1600, 1000))).?;
    try expect(found.points.len > 2);
    const obstacles = try built.obstacles(marine, &.{});
    try expect(rules.chargeEndpointLegal(&obstacles, found.points, &.{2}));
}

test "8.8.1 Close Ranks does not Disengage the Unit from any enemy" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1200, 32, 2, false);
    _ = s.model(1, 0, 1180, 1300, 32, 2, false);
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    _ = s.model(3, 1, 1360, 1300, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const arena = built.arena.allocator();
    const obstacles = try built.obstacles(marine, &.{});
    const goal: followers.Goal = .{ .close_ranks = .{ .engaged = &.{ 2, 3 }, .pinned = &.{} } };
    const rule: rules.EndRule = .{ .charge = &.{ 2, 3 } };
    const path = [_]Point{ at(1000, 1200), at(1000, 1126) };
    const found = try followers.placeFollowers(arena, &obstacles, rule, goal, 0, &path);
    var there = built.board.bodies[1];
    there.circle.centre = found.spots[0].at.?;
    try expect(geometry.engagement.modelsEngaged(&built.board, there, built.board.bodies[3]));
    try expect(found.engagement_kept);
}

test "8.8.1 a Close Ranks that cannot stay Engaged says so" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1200, 32, 2, false);
    _ = s.model(1, 0, 1130, 1200, 32, 2, false);
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    _ = s.model(3, 1, 3000, 3000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const arena = built.arena.allocator();
    const obstacles = try built.obstacles(marine, &.{});
    const goal: followers.Goal = .{ .close_ranks = .{ .engaged = &.{ 2, 3 }, .pinned = &.{} } };
    const rule: rules.EndRule = .{ .charge = &.{ 2, 3 } };
    const path = [_]Point{ at(1000, 1200), at(1000, 1126) };
    const found = try followers.placeFollowers(arena, &obstacles, rule, goal, 0, &path);
    try expect(!found.engagement_kept);
}

test "8.7.7 five followers close the ring round one target" {
    var s = Scenario.init(5400, 3600);
    marines(&s, 6, 700, 1500);
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try placeFor(&built, marine, .{ .charge = &.{2} }, at(1000, 1127));
    for (found.spots) |spot| {
        const contact, _ = touches(&built.board, marine, spot.at.?);
        try expect(contact);
    }
}

test "8.7.7 the engine's Charge end is in Base-to-Base contact when it can be" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1000, 32, 2, false);
    _ = s.model(2, 1, 1910, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const found = (try chargeFrom(&built, 900, at(1910, 1000))).?;
    try expectEqual(at(1783, 1000), found.points[found.points.len - 1]);
}

test "8.8.1 Close Ranks keeps the one follower where it holds both enemies" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1300, 32, 2, false);
    _ = s.model(1, 0, 1000, 1000, 32, 2, false);
    _ = s.model(2, 1, 800, 1000, 32, 2, false);
    _ = s.model(3, 1, 1200, 1000, 32, 2, false);
    var built = Built.init(&s);
    defer built.deinit();
    const arena = built.arena.allocator();
    const obstacles = try built.obstacles(marine, &.{});
    const goal: followers.Goal = .{ .close_ranks = .{ .engaged = &.{ 2, 3 }, .pinned = &.{} } };
    const rule: rules.EndRule = .{ .charge = &.{ 2, 3 } };
    const path = [_]Point{ at(1000, 1300), at(1000, 1200) };
    const found = try followers.placeFollowers(arena, &obstacles, rule, goal, 0, &path);
    try expect(found.engagement_kept);
    var there = built.board.bodies[1];
    there.circle.centre = found.spots[0].at.?;
    try expect(geometry.engagement.modelsEngaged(&built.board, there, built.board.bodies[2]));
    try expect(geometry.engagement.modelsEngaged(&built.board, there, built.board.bodies[3]));
}

test "Squadron: Models set 4 inches apart are In Coherency" {
    var s = Scenario.init(5400, 3600);
    _ = s.model(1, 0, 1000, 1000, 25, 1, false);
    // Wholly Within 3.5 inches of the Leading Model.
    _ = s.model(1, 0, 1350, 1000, 25, 1, false);
    var built = Built.init(&s);
    defer built.deinit();
    const models = [_]geometry.Circle{ built.board.bodies[0].circle, built.board.bodies[1].circle };
    try expect(!coherency.unitInCoherency(&try built.obstacles(zergling, &.{}), &models, 0));
    var squadron = zergling;
    squadron.coherency_distance = 400;
    try expect(coherency.unitInCoherency(&try built.obstacles(squadron, &.{}), &models, 0));
    // The follower keeps its place 3.5 inches behind the Leading Model.
    const obstacles = try built.obstacles(squadron, &.{});
    const path: []const Point = &.{ at(1000, 1000), at(1000, 2000) };
    const arena = built.arena.allocator();
    const found = try followers.placeFollowers(arena, &obstacles, .move, .keep_shape, 0, path);
    try expectEqual(at(1350, 2000), found.spots[0].at.?);
    try expect(found.spots[0].in_coherency);
}

/// Gives every body of `unit` the Base `base`, turned to `facing`.
fn reshape(s: *Scenario, unit: engine.UnitId, base: geometry.Base, facing: geometry.Facing) void {
    for (s.bodies[0..s.body_count]) |*body| {
        if (body.unit == unit) body.circle = base.at(body.circle.centre, facing);
    }
}

test "R-192 oval and cross leaders in a Charge keep every follower in contact with the target" {
    const oval: geometry.Base = .{ .oval = .{ .radius = 40, .half_spine = 60 } };
    const cross: geometry.Base = .{ .cross = .{ .radius = 4, .half_spine = 100 } };
    for ([_]geometry.Base{ oval, cross }) |base| {
        var s = Scenario.init(5400, 3600);
        for (0..3) |index| {
            _ = s.model(1, 0, 1000 + 400 * @as(i32, @intCast(index)), 1700, 25, 1, false);
        }
        _ = s.model(2, 1, 1000, 1000, 32, 2, false);
        reshape(&s, 1, base, 0);
        var built = Built.init(&s);
        defer built.deinit();
        var mover = zergling;
        mover.radius = base.pathRadius();
        mover.base = base;
        const found = try placeFor(&built, mover, .{ .charge = &.{2} }, at(1000, 1200));
        for (found.spots) |spot| {
            const centre = spot.at orelse return error.TestUnexpectedResult;
            try expect(geometry.inBaseContact(base.at(centre, 0), built.board.bodies[3].circle));
        }
    }
}

test "R-192 a round leader charging an oval target keeps its followers in contact with it" {
    var s = Scenario.init(5400, 3600);
    for (0..3) |index| {
        _ = s.model(1, 0, 1000 + 300 * @as(i32, @intCast(index)), 1700, 25, 1, false);
    }
    _ = s.model(2, 1, 1000, 1000, 32, 2, false);
    reshape(&s, 2, .{ .oval = .{ .radius = 63, .half_spine = 100 } }, 0);
    var built = Built.init(&s);
    defer built.deinit();
    const found = try placeFor(&built, zergling, .{ .charge = &.{2} }, at(1000, 1200));
    const target = built.board.bodies[3].circle;
    for (found.spots) |spot| {
        const centre = spot.at orelse return error.TestUnexpectedResult;
        const base = baseAt(centre, zergling);
        try expect(geometry.inBaseContact(base, target));
    }
    try expect(found.inCoherency());
}
