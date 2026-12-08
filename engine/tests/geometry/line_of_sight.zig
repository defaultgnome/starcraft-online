//! Line of Sight, on the rulebook and FAQ examples (diagrams reconstructed from their captions).
//! Walls span y 500..1500 unless a case says otherwise.

const std = @import("std");
const engine = @import("engine");
const Scenario = @import("../scenario.zig").Scenario;
const geometry = engine.geometry;
const Viewpoint = geometry.Viewpoint;
const line_of_sight = geometry.line_of_sight;

/// Line of Sight is mutual, so every case is asked both ways.
fn expectVisible(s: *const Scenario, expected: bool, a: Viewpoint, b: Viewpoint) !void {
    const board = s.board();
    try std.testing.expectEqual(expected, line_of_sight.visible(&board, a, b));
    try std.testing.expectEqual(expected, line_of_sight.visible(&board, b, a));
}

fn viewer(x: i32, y: i32, base_mm: u8, size: u8, flying: bool) Viewpoint {
    const radius = geometry.baseRadiusFromMillimetres(base_mm);
    const centre: geometry.Point = .{ .x = x, .y = y };
    return .{ .circle = .{ .centre = centre, .radius = radius }, .size = size, .flying = flying };
}

/// Also the Marauder, Roach and Hydralisk.
fn marine(x: i32, y: i32) Viewpoint {
    return viewer(x, y, 32, 2, false);
}

fn goliath(x: i32, y: i32) Viewpoint {
    return viewer(x, y, 50, 3, false);
}

test "L01 a wall of the same Size is Full Cover" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 500, 1050, 1500);
    try expectVisible(&s, false, marine(500, 1000), marine(1600, 1000));
}

test "L02 a Goliath sees over the wall" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 500, 1050, 1500);
    try expectVisible(&s, true, goliath(500, 1000), marine(1600, 1000));
}

fn raven(x: i32, y: i32) Viewpoint {
    return viewer(x, y, 40, 0, true);
}

test "L03 R-022 Direct Cover hides the marines within 1 inch of the wall" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 500, 1050, 1500);
    const shooter = goliath(300, 1000);
    try expectVisible(&s, false, shooter, marine(1120, 900));
    try expectVisible(&s, false, shooter, marine(1140, 1100));
    try expectVisible(&s, true, shooter, marine(1400, 800));
    try expectVisible(&s, true, shooter, marine(1400, 1200));
}

test "L04 R-023 Direct Cover comes from any part of the piece" {
    var s = Scenario.init(5400, 3600);
    const upright = s.rectangle(.wall, 2, 1000, 500, 1050, 1500);
    const foot = s.rectangle(.wall, 2, 1050, 1450, 1600, 1500);
    try expectVisible(&s, true, goliath(300, 1000), marine(1400, 1380));
    s.group(upright, 1);
    s.group(foot, 1);
    try expectVisible(&s, false, goliath(300, 1000), marine(1400, 1380));
}

test "L08 R-036 Close Quarters removes Direct Cover" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 500, 1050, 1500);
    try expectVisible(&s, true, goliath(900, 1000), marine(1150, 1000));
    try expectVisible(&s, false, goliath(650, 1000), marine(1150, 1000));
}

test "L09 R-017 Full Cover survives Close Quarters" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 500, 1050, 1500);
    try expectVisible(&s, false, marine(930, 1000), marine(1120, 1000));
}

test "L12 a Flying model is above Full Cover" {
    var tall = Scenario.init(5400, 3600);
    _ = tall.rectangle(.wall, 5, 1000, 500, 1050, 1500);
    try expectVisible(&tall, true, marine(500, 1000), raven(1600, 1000));
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 2, 1000, 500, 1050, 1500);
    try expectVisible(&s, false, marine(930, 1000), raven(1600, 1000));
    try expectVisible(&s, true, marine(500, 1000), raven(1140, 1000));
}

test "L18 a Mission Marker is a Size 0 viewpoint" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 1, 1000, 500, 1050, 1500);
    const near = line_of_sight.markerViewpoint(.{ .x = 1120, .y = 1000 });
    const far = line_of_sight.markerViewpoint(.{ .x = 1300, .y = 1000 });
    try std.testing.expectEqual(63, near.circle.radius);
    try expectVisible(&s, false, marine(500, 1000), near);
    try expectVisible(&s, true, marine(500, 1000), far);
}

fn zergling(x: i32, y: i32) Viewpoint {
    return viewer(x, y, 25, 1, false);
}

test "L05 L06 L07 the Dead Zone at the foot of HIGH GROUND" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    try expectVisible(&s, false, marine(500, 500), zergling(1100, 500));
    // Close Quarters overrides it.
    try expectVisible(&s, true, marine(900, 500), zergling(1100, 500));
    // More than 1 inch from the platform.
    try expectVisible(&s, true, marine(500, 500), zergling(1200, 500));
}

test "L13 R-019 a Flying model is at GROUND LEVEL for the Dead Zone" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    try expectVisible(&s, false, marine(500, 500), raven(1130, 500));
}

test "R-039 the Dead Zone is at the base of the whole stack" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    _ = s.rectangleOn(platform, .platform, 1, 200, 200, 800, 800);
    const board = s.board();
    const above = marine(500, 500);
    const below = zergling(1100, 500);
    try std.testing.expect(line_of_sight.inDeadZone(&board, above, below));
    try std.testing.expect(line_of_sight.inDeadZone(&board, below, above));
    try expectVisible(&s, false, above, below);
}

test "L10 from a Size 4 platform a Marine sees over a Size 5 wall" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 4, 0, 0, 1000, 1000);
    _ = s.rectangle(.wall, 5, 1500, 0, 1550, 1000);
    try expectVisible(&s, true, marine(500, 500), marine(2000, 500));
    try expectVisible(&s, false, marine(1300, 500), marine(2000, 500));
}

test "L11 R-018 a wall on HIGH GROUND, and the platform under the viewer" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 3, 0, 0, 1500, 2000);
    _ = s.rectangleOn(platform, .wall, 2, 1300, 200, 1350, 1000);
    const marauder = marine(1000, 600);
    try expectVisible(&s, false, marauder, marine(1900, 600));
    try expectVisible(&s, true, marauder, marine(1700, 2300));
}

test "L14 lower pieces do not add up to cover" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 1, 900, 500, 950, 1500);
    _ = s.rectangle(.wall, 1, 1200, 500, 1250, 1500);
    try expectVisible(&s, true, marine(500, 1000), marine(1600, 1000));
}

test "L15 R-021 sight passes a gap between pieces, not the seam of touching ones" {
    var gap = Scenario.init(5400, 3600);
    _ = gap.rectangle(.wall, 2, 1000, 0, 1050, 985);
    _ = gap.rectangle(.wall, 2, 1000, 1015, 1050, 2000);
    try expectVisible(&gap, true, marine(500, 1000), marine(1600, 1000));
    var seam = Scenario.init(5400, 3600);
    _ = seam.rectangle(.wall, 2, 1000, 0, 1050, 1000);
    _ = seam.rectangle(.wall, 2, 1000, 1000, 1050, 2000);
    try expectVisible(&seam, false, marine(500, 1000), marine(1600, 1000));
}

test "L17 grass blocks until it is removed" {
    var s = Scenario.init(5400, 3600);
    const grass = s.rectangle(.grass, 2, 1000, 500, 1300, 1500);
    const a = marine(500, 1000);
    const b = marine(1800, 1000);
    try expectVisible(&s, false, a, b);
    var board = s.board();
    board.present &= ~(@as(geometry.TerrainMask, 1) << @intCast(grass));
    try std.testing.expect(line_of_sight.visible(&board, a, b));
    try std.testing.expectEqual(0, line_of_sight.coverBlockers(&board, a, b));
}

test "L19 R-018 what a model stands on never blocks, and MID has no Dead Zone" {
    var high = Scenario.init(5400, 3600);
    _ = high.rectangle(.platform, 3, 0, 0, 1000, 1000);
    try expectVisible(&high, true, marine(500, 500), marine(2000, 500));
    var mid = Scenario.init(5400, 3600);
    _ = mid.rectangle(.platform, 1, 0, 0, 1000, 1000);
    try expectVisible(&mid, true, marine(500, 500), zergling(1100, 500));
}

test "coverBlockers names the pieces whose cover applies" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.wall, 1, 800, 500, 850, 1500);
    const full = s.rectangle(.wall, 2, 1000, 500, 1050, 1500);
    const board = s.board();
    const blockers = line_of_sight.coverBlockers(&board, marine(500, 1000), marine(1600, 1000));
    try std.testing.expectEqual(@as(geometry.TerrainMask, 1) << @intCast(full), blockers);
}

test "L16 Line of Sight is mutual" {
    var prng = std.Random.DefaultPrng.init(0x105);
    const random = prng.random();
    const board_count = 8;
    const pair_count = 200;
    var seen_count: u32 = 0;
    for (0..board_count) |_| {
        var s = Scenario.init(2400, 2400);
        const removed = randomPieces(&s, random);
        var board = s.board();
        board.present &= ~(@as(geometry.TerrainMask, 1) << @intCast(removed));
        for (0..pair_count) |_| {
            const a = randomViewpoint(random);
            const b = randomViewpoint(random);
            const seen = line_of_sight.visible(&board, a, b);
            try std.testing.expectEqual(seen, line_of_sight.visible(&board, b, a));
            seen_count += @intFromBool(seen);
        }
    }
    // Both answers occur, so the comparison above means something.
    try std.testing.expect(seen_count > 0);
    try std.testing.expect(seen_count < board_count * pair_count);
}

/// A platform with a wall on it, a ramp, an L-shaped group, a low wall and two patches of grass.
/// Returns the patch the caller removes.
fn randomPieces(s: *Scenario, random: std.Random) engine.TerrainId {
    const high = randomCorner(random);
    const platform = s.rectangle(.platform, 3, high.x, high.y, high.x + 700, high.y + 700);
    _ = s.rectangleOn(platform, .wall, 2, high.x + 500, high.y + 100, high.x + 550, high.y + 600);
    const slope = randomCorner(random);
    _ = s.rectangle(.ramp, 1, slope.x, slope.y, slope.x + 300, slope.y + 600);
    const bend = randomCorner(random);
    const upright = s.rectangle(.wall, 2, bend.x, bend.y, bend.x + 50, bend.y + 600);
    const foot = s.rectangle(.wall, 2, bend.x + 50, bend.y + 550, bend.x + 600, bend.y + 600);
    s.group(upright, 1);
    s.group(foot, 1);
    const low = randomCorner(random);
    _ = s.rectangle(.wall, 1, low.x, low.y, low.x + 600, low.y + 50);
    const kept = randomCorner(random);
    _ = s.rectangle(.grass, 2, kept.x, kept.y, kept.x + 300, kept.y + 300);
    const removed = randomCorner(random);
    return s.rectangle(.grass, 2, removed.x, removed.y, removed.x + 300, removed.y + 300);
}

fn randomCorner(random: std.Random) geometry.Point {
    return .{
        .x = random.intRangeAtMost(i32, 100, 1600),
        .y = random.intRangeAtMost(i32, 100, 1600),
    };
}

fn randomViewpoint(random: std.Random) Viewpoint {
    const x = random.intRangeAtMost(i32, 100, 2300);
    const y = random.intRangeAtMost(i32, 100, 2300);
    const flying = random.uintLessThan(u8, 8) == 0;
    const size = random.intRangeAtMost(u8, 0, 3);
    const base_mm: u8 = if (random.boolean()) 32 else 50;
    return viewer(x, y, base_mm, size, flying);
}

test "R-070 a platform clipping a Marker's disc but not its centre is not under the Marker" {
    const marker = line_of_sight.markerViewpoint(.{ .x = 2700, .y = 1800 });
    // MID: it stands between the Marker and a Model beyond it, so it blocks.
    var mid = Scenario.init(5400, 3600);
    _ = mid.rectangle(.platform, 2, 2740, 1700, 2900, 1900);
    try expectVisible(&mid, false, marine(3000, 1800), marker);
    // HIGH GROUND: no Dead Zone for a Model at its foot whose lines miss it.
    var high = Scenario.init(5400, 3600);
    _ = high.rectangle(.platform, 3, 2740, 1700, 2900, 1900);
    try expectVisible(&high, true, marine(2700, 1560), marker);
}
