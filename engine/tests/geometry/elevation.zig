//! Stacks, groups, Effective Size and where a base stands.

const std = @import("std");
const engine = @import("engine");
const geometry = engine.geometry;
const Scenario = @import("../scenario.zig").Scenario;

fn marineAt(x: i32, y: i32) geometry.Circle {
    return .{ .centre = .{ .x = x, .y = y }, .radius = 63 };
}

test "Effective Size adds up the stack" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    const wall = s.rectangleOn(platform, .wall, 2, 100, 100, 200, 200);
    const top = s.rectangleOn(wall, .wall, 1, 100, 100, 200, 200);
    const terrain = s.board().battlefield.terrain;
    try std.testing.expectEqual(3, geometry.effectiveSize(terrain, platform));
    try std.testing.expectEqual(5, geometry.effectiveSize(terrain, wall));
    try std.testing.expectEqual(6, geometry.effectiveSize(terrain, top));
    try std.testing.expectEqual(platform, geometry.stackRoot(terrain, top));
    try std.testing.expectEqual(platform, geometry.stackRoot(terrain, platform));
}

test "what a piece does to movement" {
    var s = Scenario.init(5400, 3600);
    const low_wall = s.rectangle(.wall, 1, 0, 0, 100, 100);
    const wall = s.rectangle(.wall, 2, 200, 0, 300, 100);
    const grass = s.rectangle(.grass, 2, 400, 0, 500, 100);
    const block = s.rectangle(.platform, 3, 600, 0, 700, 100);
    const ramp = s.rectangle(.ramp, 1, 800, 0, 900, 100);
    s.accessPoint(ramp, .{ .x = 800, .y = 0 }, .{ .x = 900, .y = 0 });
    const t = s.board().battlefield.terrain;

    try std.testing.expect(!geometry.blocksPassage(t[low_wall]));
    try std.testing.expect(geometry.blocksPassage(t[wall]));
    try std.testing.expect(!geometry.blocksPassage(t[grass]));
    try std.testing.expect(geometry.blocksPassage(t[block]));
    try std.testing.expect(geometry.blocksPassage(t[ramp]));
    try std.testing.expect(geometry.isStandable(t[block]));
    try std.testing.expect(geometry.isStandable(t[ramp]));
    try std.testing.expect(!geometry.isStandable(t[wall]));
    try std.testing.expect(geometry.isImpassable(t, block));
    try std.testing.expect(!geometry.isImpassable(t, ramp));
    // R-034: only platforms can be IMPASSABLE.
    try std.testing.expect(!geometry.isImpassable(t, wall));
}

test "R-034 a ramp's Access Point along a platform's edge leads onto it" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 2, 1000, 1000, 2000, 2000);
    const ramp = s.rectangle(.ramp, 1, 700, 1000, 1000, 1500);
    // The far side of the ramp leads to the ground only.
    s.accessPoint(ramp, .{ .x = 700, .y = 1100 }, .{ .x = 700, .y = 1400 });
    try std.testing.expect(geometry.isImpassable(s.board().battlefield.terrain, platform));
    s.accessPoint(ramp, .{ .x = 1000, .y = 1100 }, .{ .x = 1000, .y = 1400 });
    try std.testing.expect(!geometry.isImpassable(s.board().battlefield.terrain, platform));
}

test "pieces of one group are the same piece" {
    var s = Scenario.init(5400, 3600);
    const a = s.rectangle(.wall, 2, 0, 0, 100, 100);
    const b = s.rectangle(.wall, 2, 100, 0, 200, 100);
    const c = s.rectangle(.wall, 2, 200, 0, 300, 100);
    s.group(a, 7);
    s.group(b, 7);
    const t = s.board().battlefield.terrain;
    try std.testing.expect(geometry.sameGroup(t, a, b));
    try std.testing.expect(geometry.sameGroup(t, c, c));
    try std.testing.expect(!geometry.sameGroup(t, a, c));
}

test "presence is a mask" {
    try std.testing.expectEqual(0, geometry.allPresent(0));
    try std.testing.expectEqual(0b111, geometry.allPresent(3));
    try std.testing.expectEqual(std.math.maxInt(u64), geometry.allPresent(64));
    var s = Scenario.init(5400, 3600);
    const grass = s.rectangle(.grass, 2, 0, 0, 100, 100);
    var board = s.board();
    board.present = 0;
    try std.testing.expect(!board.isPresent(grass));
}

test "R-020 a base stands on the highest piece it overlaps" {
    var s = Scenario.init(5400, 3600);
    const mid = s.rectangle(.platform, 1, 0, 0, 1000, 1000);
    const high = s.rectangleOn(mid, .platform, 2, 0, 0, 500, 500);
    const ramp = s.rectangle(.ramp, 3, 2000, 0, 2500, 500);
    const board = s.board();

    const on_both = geometry.standing(&board, marineAt(540, 250), false);
    try std.testing.expectEqual(high, on_both.piece.?);
    try std.testing.expectEqual(.high, on_both.elevation);
    try std.testing.expectEqual(3, on_both.effective_size);

    const on_mid = geometry.standing(&board, marineAt(563, 250), false);
    try std.testing.expectEqual(mid, on_mid.piece.?);
    try std.testing.expectEqual(.mid, on_mid.elevation);

    const on_ramp = geometry.standing(&board, marineAt(2250, 250), false);
    try std.testing.expectEqual(ramp, on_ramp.piece.?);
    try std.testing.expectEqual(.mid, on_ramp.elevation);

    const on_ground = geometry.standing(&board, marineAt(1063, 250), false);
    try std.testing.expectEqual(null, on_ground.piece);
    try std.testing.expectEqual(.ground, on_ground.elevation);
    try std.testing.expectEqual(0, on_ground.effective_size);
}

test "R-020 equally high pieces: the lowest id" {
    var s = Scenario.init(5400, 3600);
    const first = s.rectangle(.platform, 1, 0, 0, 500, 500);
    _ = s.rectangle(.platform, 1, 500, 0, 1000, 500);
    const board = s.board();
    try std.testing.expectEqual(first, geometry.standing(&board, marineAt(500, 250), false).piece);
}

test "R-019 a Flying model is never elevated" {
    var s = Scenario.init(5400, 3600);
    _ = s.rectangle(.platform, 3, 0, 0, 1000, 1000);
    const board = s.board();
    const found = geometry.standing(&board, marineAt(500, 500), true);
    try std.testing.expectEqual(null, found.piece);
    try std.testing.expectEqual(.ground, found.elevation);

    const flier: geometry.Viewpoint = .{ .circle = marineAt(500, 500), .size = 2, .flying = true };
    try std.testing.expectEqual(.flying, geometry.effectiveSizeOf(&board, flier));
    var marine = flier;
    marine.flying = false;
    try std.testing.expectEqual(5, geometry.effectiveSizeOf(&board, marine).finite);
}

test "a base is supported by its piece, the pieces under it and their groups" {
    var s = Scenario.init(5400, 3600);
    const ground = s.rectangle(.platform, 1, 0, 0, 1000, 1000);
    const sibling = s.rectangle(.platform, 1, 1000, 0, 2000, 1000);
    const top = s.rectangleOn(ground, .platform, 2, 0, 0, 500, 500);
    const wall = s.rectangle(.wall, 2, 3000, 0, 3100, 100);
    s.group(ground, 1);
    s.group(sibling, 1);
    const board = s.board();

    const found = geometry.standing(&board, marineAt(250, 250), false);
    try std.testing.expect(geometry.supports(&board, found, top));
    try std.testing.expect(geometry.supports(&board, found, ground));
    try std.testing.expect(geometry.supports(&board, found, sibling));
    try std.testing.expect(!geometry.supports(&board, found, wall));
    const on_the_ground = geometry.standing(&board, marineAt(4000, 500), false);
    try std.testing.expect(!geometry.supports(&board, on_the_ground, ground));
}
