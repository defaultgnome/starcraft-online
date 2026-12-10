//! Who is within Engagement Range of whom.

const std = @import("std");
const assert = std.debug.assert;
const ids = @import("../ids.zig");
const board_types = @import("board.zig");
const elevation = @import("elevation.zig");
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const openings = @import("openings.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Board = board_types.Board;
const Body = board_types.Body;
const Circle = shapes.Circle;
const Segment = shapes.Segment;
const TerrainId = ids.TerrainId;
const UnitId = ids.UnitId;

/// Terrain of this Size or more between two models keeps them from Engaging (R-025).
const separating_size_min = 2;

/// A model's base and what is under it.
const Placed = struct {
    circle: Circle,
    standing: elevation.Standing,
    /// Every piece the base stands on, not only the highest, which `standing` names.
    underfoot: board_types.TerrainMask,
};

/// Distance only; `modelsEngaged` adds what else Engagement needs.
pub fn withinEngagementRange(a: Circle, b: Circle) bool {
    return shapes.circlesWithin(a, b, limits.engagement_range);
}

/// Enemy ground models within range, with no terrain between them and elevations that allow it.
pub fn modelsEngaged(board: *const Board, a: Body, b: Body) bool {
    if (a.owner == b.owner) return false;
    if (a.flying or b.flying) return false;
    if (a.decoy or b.decoy) return false; // R-197
    if (!withinEngagementRange(a.circle, b.circle)) return false;
    const first = place(board, a.circle);
    const second = place(board, b.circle);
    if (terrainBetween(board, first, second)) return false;
    const level_first = first.standing.elevation;
    const level_second = second.standing.elevation;
    // R-027: one level is enough, connected or not.
    if (level_first == level_second) return true;
    // GROUND LEVEL and HIGH GROUND never meet.
    if (level_first != .mid and level_second != .mid) return false;
    return shareAccessPoint(board, first, second);
}

pub fn unitsEngaged(board: *const Board, unit_a: UnitId, unit_b: UnitId) bool {
    for (board.bodies) |a| {
        if (a.unit != unit_a) continue;
        for (board.bodies) |b| {
            if (b.unit == unit_b and modelsEngaged(board, a, b)) return true;
        }
    }
    return false;
}

/// Each enemy Unit `unit` is Engaged with, once. `out` must hold them all.
pub fn engagedEnemyUnits(board: *const Board, unit: UnitId, out: []UnitId) []const UnitId {
    var count: usize = 0;
    for (board.bodies) |other| {
        if (other.unit == unit) continue;
        if (std.mem.findScalar(UnitId, out[0..count], other.unit) != null) continue;
        if (!unitsEngaged(board, unit, other.unit)) continue;
        assert(count < out.len);
        out[count] = other.unit;
        count += 1;
    }
    return out[0..count];
}

fn place(board: *const Board, circle: Circle) Placed {
    return .{
        .circle = circle,
        .standing = elevation.standing(board, circle, false),
        .underfoot = underfootMask(board, circle),
    };
}

/// Each platform or ramp the base overlaps, with the pieces `supports` counts along with it.
fn underfootMask(board: *const Board, circle: Circle) board_types.TerrainMask {
    const count = board.battlefield.terrain.len;
    var mask: board_types.TerrainMask = 0;
    for (0..count) |index| {
        var alone = board.*;
        alone.present &= bit(@intCast(index));
        const stand = elevation.standing(&alone, circle, false);
        if (stand.piece == null) continue;
        for (0..count) |other| {
            const id: TerrainId = @intCast(other);
            if (elevation.supports(board, stand, id)) mask |= bit(id);
        }
    }
    return mask;
}

fn bit(id: TerrainId) board_types.TerrainMask {
    return @as(board_types.TerrainMask, 1) << @intCast(id);
}

/// R-025: the centre line touches a separating piece that is under neither model.
fn terrainBetween(board: *const Board, a: Placed, b: Placed) bool {
    const line: Segment = .{ .a = a.circle.centre, .b = b.circle.centre };
    for (board.battlefield.terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (piece.size < separating_size_min) continue;
        if (!board.isPresent(id)) continue;
        if ((a.underfoot | b.underfoot) & bit(id) != 0) continue;
        if (polygon.segmentTouches(piece.footprint, line)) return true;
    }
    return false;
}

/// R-026: both bases are within 1 inch of one Access Point joining where they stand.
fn shareAccessPoint(board: *const Board, a: Placed, b: Placed) bool {
    for (board.battlefield.terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (!board.isPresent(id)) continue;
        for (piece.access_points) |access| {
            if (!nearSegment(a.circle, access)) continue;
            if (!nearSegment(b.circle, access)) continue;
            // `radius` is half the width on purpose, so a long oval does not reach further.
            const radius = @min(a.circle.radius, b.circle.radius);
            const beyond = openings.layerBeyond(board, piece.footprint, access, radius);
            if (joins(board, id, beyond, a.standing.piece, b.standing.piece)) return true;
        }
    }
    return false;
}

fn nearSegment(circle: Circle, segment: Segment) bool {
    // "Within 1 inch" is inclusive for a round base; an oval's spines are checked strictly.
    if (circle.half_spine != 0) return shapes.legNearBase(segment, circle, limits.engagement_range);
    const distance = circle.radius + limits.engagement_range;
    return int_math.pointSegmentWithin(circle.centre, segment, distance);
}

/// An Access Point from `owner` to `beyond` leads between `first` and `second` (null: the ground).
fn joins(
    board: *const Board,
    owner: TerrainId,
    beyond: ?TerrainId,
    first: ?TerrainId,
    second: ?TerrainId,
) bool {
    if (sameLayer(board, first, owner)) return sameLayer(board, second, beyond);
    if (sameLayer(board, second, owner)) return sameLayer(board, first, beyond);
    return false;
}

fn sameLayer(board: *const Board, a: ?TerrainId, b: ?TerrainId) bool {
    const first = a orelse return b == null;
    const second = b orelse return false;
    return terrain_rules.sameGroup(board.battlefield.terrain, first, second);
}
