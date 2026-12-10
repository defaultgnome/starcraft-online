//! Whether one Model sees another (ADR-0009): cover rules pick the terrain that can block this
//! pair, then lines between points of the two bases are tried against it. Models never block.

const std = @import("std");
const assert = std.debug.assert;
const TerrainId = @import("../ids.zig").TerrainId;
const board_types = @import("board.zig");
const directions = @import("directions.zig");
const elevation = @import("elevation.zig");
const limits = @import("limits.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Board = board_types.Board;
const Viewpoint = board_types.Viewpoint;
const TerrainMask = board_types.TerrainMask;
const terrainBit = board_types.terrainBit;
const Point = shapes.Point;
const Segment = shapes.Segment;

/// A base's centre and its edge samples.
const point_count_max = limits.sample_count_max + 1;

/// Mutual: swapping `a` and `b` asks the same question.
pub fn visible(board: *const Board, a: Viewpoint, b: Viewpoint) bool {
    if (inDeadZone(board, a, b)) return false;
    const blockers = coverBlockers(board, a, b);
    if (blockers == 0) return true;
    return clearLine(board, blockers, a.circle, b.circle) != null;
}

/// The present pieces whose cover applies between the two: a line through one of them is blocked.
pub fn coverBlockers(board: *const Board, a: Viewpoint, b: Viewpoint) TerrainMask {
    const terrain = board.battlefield.terrain;
    // One mask bit per piece.
    assert(terrain.len <= limits.terrain_count_max);
    const standing_a = elevation.standing(board, a.standingCircle(), a.flying);
    const standing_b = elevation.standing(board, b.standingCircle(), b.flying);
    const size_a = elevation.effectiveSizeOf(board, a);
    const size_b = elevation.effectiveSizeOf(board, b);
    var blockers: TerrainMask = 0;
    for (0..terrain.len) |index| {
        const id: TerrainId = @intCast(index);
        if (!board.isPresent(id)) continue;
        // R-018: what either model stands on never blocks this pair.
        if (elevation.supports(board, standing_a, id)) continue;
        if (elevation.supports(board, standing_b, id)) continue;
        const size = terrain_rules.effectiveSize(terrain, id);
        if (size == 0) continue;
        const full = covers(size, size_a) and covers(size, size_b);
        const near_a = nearPiece(board, id, a.circle);
        const near_b = nearPiece(board, id, b.circle);
        // R-036. R-017: Close Quarters removes Direct Cover, never Full Cover.
        const close = near_a and near_b and
            shapes.circlesWithin(a.circle, b.circle, limits.close_quarters_distance);
        const direct_a = near_a and covers(size, size_a);
        const direct_b = near_b and covers(size, size_b);
        const direct = (direct_a or direct_b) and !close;
        if (full or direct) blockers |= terrainBit(id);
    }
    assert(blockers & ~board.present == 0);
    return blockers;
}

/// One model is hidden at the foot of the HIGH GROUND the other stands on, more than Close
/// Quarters away.
pub fn inDeadZone(board: *const Board, a: Viewpoint, b: Viewpoint) bool {
    if (shapes.circlesWithin(a.circle, b.circle, limits.close_quarters_distance)) return false;
    return hiddenBelow(board, a, b) or hiddenBelow(board, b, a);
}

/// A Mission Marker is a Size 0 viewpoint on a 32 mm base, standing on what is under its centre
/// (R-070).
pub fn markerViewpoint(centre: Point) Viewpoint {
    const circle: shapes.Circle = .{ .centre = centre, .radius = limits.marker_radius };
    return .{ .circle = circle, .size = 0, .flying = false, .footing = centre };
}

/// The base is within 1 inch of any present part of `id`'s physical piece (R-022, R-023).
fn nearPiece(board: *const Board, id: TerrainId, circle: shapes.Circle) bool {
    const terrain = board.battlefield.terrain;
    for (terrain, 0..) |piece, index| {
        const part: TerrainId = @intCast(index);
        if (!terrain_rules.sameGroup(terrain, id, part)) continue;
        if (!board.isPresent(part)) continue;
        if (polygon.circleWithin(piece.footprint, circle, limits.cover_distance)) return true;
    }
    return false;
}

/// `low` is at GROUND LEVEL within 1 inch of the stack `high` stands on (R-039).
fn hiddenBelow(board: *const Board, high: Viewpoint, low: Viewpoint) bool {
    const standing_high = elevation.standing(board, high.standingCircle(), high.flying);
    if (standing_high.elevation != .high) return false;
    // R-019: a Flying model stands at GROUND LEVEL here.
    const standing_low = elevation.standing(board, low.standingCircle(), low.flying);
    if (standing_low.elevation != .ground) return false;
    // HIGH GROUND is always a piece, and a Flying model is never on it.
    assert(standing_high.piece != null);
    assert(!high.flying);
    const root = terrain_rules.stackRoot(board.battlefield.terrain, standing_high.piece.?);
    return nearPiece(board, root, low.circle);
}

/// A piece of Effective Size `piece_size` is at least as tall as the model. No piece covers a
/// Flying model by height.
fn covers(piece_size: u8, model: elevation.EffectiveSize) bool {
    return switch (model) {
        .finite => |size| piece_size >= size,
        .flying => false,
    };
}

/// A sight line between the bases that misses every piece in `blockers`; null when none does.
///
/// Centre to centre first, then every pair of points (ADR-0009).
pub fn clearLine(
    board: *const Board,
    blockers: TerrainMask,
    a: shapes.Circle,
    b: shapes.Circle,
) ?Segment {
    assert(blockers != 0);
    assert(board.battlefield.terrain.len <= limits.terrain_count_max);
    var boxes: [limits.terrain_count_max]shapes.Box = undefined;
    for (board.battlefield.terrain, 0..) |piece, index| {
        boxes[index] = polygon.boundingBox(piece.footprint);
    }
    var buffer_a: [point_count_max]Point = undefined;
    var buffer_b: [point_count_max]Point = undefined;
    const points_a = viewPoints(a, &buffer_a);
    const points_b = viewPoints(b, &buffer_b);
    for (points_a) |from| {
        for (points_b) |to| {
            const line: Segment = .{ .a = from, .b = to };
            if (lineClear(board, blockers, &boxes, line)) return line;
        }
    }
    return null;
}

fn viewPoints(circle: shapes.Circle, out: *[point_count_max]Point) []const Point {
    out[0] = circle.centre;
    const samples = directions.circleSamples(circle, out[1..]);
    return out[0 .. samples.len + 1];
}

fn lineClear(
    board: *const Board,
    blockers: TerrainMask,
    boxes: *const [limits.terrain_count_max]shapes.Box,
    line: Segment,
) bool {
    const low: Point = .{ .x = @min(line.a.x, line.b.x), .y = @min(line.a.y, line.b.y) };
    const high: Point = .{ .x = @max(line.a.x, line.b.x), .y = @max(line.a.y, line.b.y) };
    var left = blockers;
    // One turn per set bit.
    while (left != 0) : (left &= left - 1) {
        const index = @ctz(left);
        const box = boxes[index];
        if (high.x < box.min.x or low.x > box.max.x) continue;
        if (high.y < box.min.y or low.y > box.max.y) continue;
        if (polygon.segmentTouches(board.battlefield.terrain[index].footprint, line)) return false;
    }
    return true;
}
