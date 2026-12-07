//! Distances between Units, terrain and zones. Everything is measured top-down: neither terrain
//! in the way nor elevation changes a distance.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const Battlefield = @import("../battlefield.zig").Battlefield;
const TerrainId = @import("../ids.zig").TerrainId;
const board_types = @import("board.zig");
const elevation = @import("elevation.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Board = board_types.Board;
const Circle = shapes.Circle;
const EntryEdge = data.DeploymentCard.EntryEdge;

const units_per_inch = 100;

/// A Zone of Influence: a closed rectangle.
pub const Zone = struct {
    box: shapes.Box,
};

/// Any of the Unit's models is within `distance` of `target`.
pub fn unitWithin(models: []const Circle, target: Circle, distance: i32) bool {
    assert(models.len > 0);
    for (models) |model| {
        if (shapes.circlesWithin(model, target, distance)) return true;
    }
    return false;
}

/// Every one of the Unit's models is Wholly Within `distance` of `target`.
pub fn unitWhollyWithin(models: []const Circle, target: Circle, distance: i32) bool {
    assert(models.len > 0);
    for (models) |model| {
        if (!shapes.circleWhollyWithin(model, target, distance)) return false;
    }
    return true;
}

/// Within `distance` of any present part of the piece `id` belongs to (R-022, R-023).
pub fn withinTerrain(board: *const Board, circle: Circle, id: TerrainId, distance: i32) bool {
    const terrain = board.battlefield.terrain;
    assert(id < terrain.len);
    for (terrain, 0..) |piece, index| {
        const part: TerrainId = @intCast(index);
        if (!terrain_rules.sameGroup(terrain, id, part)) continue;
        if (!board.isPresent(part)) continue;
        if (polygon.circleWithin(piece.footprint, circle, distance)) return true;
    }
    return false;
}

/// Bases never overlap, even across elevations (FAQ).
pub fn basesOverlap(a: Circle, b: Circle) bool {
    return shapes.circlesOverlap(a, b);
}

/// Any part of the base is over HIGH GROUND (R-038). A Flying model never is.
pub fn partlyOnHighGround(board: *const Board, body: board_types.Body) bool {
    if (body.flying) return false;
    for (0..board.battlefield.terrain.len) |index| {
        // `standing` reports only the highest piece, so ask about one piece at a time: a ramp may
        // be higher than the HIGH GROUND the base also overlaps.
        var alone = board.*;
        alone.present &= @as(board_types.TerrainMask, 1) << @intCast(index);
        if (elevation.standing(&alone, body.circle, false).elevation == .high) return true;
    }
    return false;
}

/// The stretch of `edge` reaching `depth_inches` into the battlefield.
pub fn zoneOfInfluence(battlefield: *const Battlefield, edge: EntryEdge, depth_inches: u8) Zone {
    assert(edge.from_inches < edge.to_inches);
    const from = @as(i32, edge.from_inches) * units_per_inch;
    const to = @as(i32, edge.to_inches) * units_per_inch;
    const depth = @as(i32, depth_inches) * units_per_inch;
    const width = battlefield.width;
    const height = battlefield.height;
    const along_x = edge.side == .top or edge.side == .bottom;
    assert(to <= if (along_x) width else height);
    assert(depth > 0);
    assert(depth <= if (along_x) height else width);
    return .{ .box = switch (edge.side) {
        .top => box(from, 0, to, depth),
        .bottom => box(from, height - depth, to, height),
        .left => box(0, from, depth, to),
        .right => box(width - depth, from, width, to),
    } };
}

/// Any part of the base is inside the zone; touching counts.
pub fn withinZone(zone: Zone, circle: Circle) bool {
    const min = zone.box.min;
    const max = zone.box.max;
    const corners = [_]shapes.Point{
        min, .{ .x = max.x, .y = min.y }, max, .{ .x = min.x, .y = max.y },
    };
    return polygon.circleWithin(&corners, circle, 0);
}

fn box(x0: i32, y0: i32, x1: i32, y1: i32) shapes.Box {
    return .{ .min = .{ .x = x0, .y = y0 }, .max = .{ .x = x1, .y = y1 } };
}
