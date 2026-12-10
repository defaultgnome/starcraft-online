//! Distances between Units, terrain and zones. Everything is measured top-down: neither terrain
//! in the way nor elevation changes a distance.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const Battlefield = @import("../battlefield.zig").Battlefield;
const TerrainId = @import("../ids.zig").TerrainId;
const board_types = @import("board.zig");
const elevation = @import("elevation.zig");
const limits = @import("limits.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Board = board_types.Board;
const Circle = shapes.Circle;
const EntryEdge = data.DeploymentCard.EntryEdge;

const units_per_inch = limits.units_per_inch;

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
        alone.present &= board_types.terrainBit(@intCast(index));
        if (elevation.standing(&alone, body.circle, false).elevation == .high) return true;
    }
    return false;
}

/// Where `edge` runs on its side of the battlefield, from its lower coordinate to its higher.
pub fn entryStretch(battlefield: *const Battlefield, edge: EntryEdge) shapes.Segment {
    assert(edge.from_inches < edge.to_inches);
    const from = @as(i32, edge.from_inches) * units_per_inch;
    const to = @as(i32, edge.to_inches) * units_per_inch;
    const width = battlefield.width;
    const height = battlefield.height;
    assert(to <= if (edge.side == .top or edge.side == .bottom) width else height);
    return switch (edge.side) {
        .top => .{ .a = .{ .x = from, .y = 0 }, .b = .{ .x = to, .y = 0 } },
        .bottom => .{ .a = .{ .x = from, .y = height }, .b = .{ .x = to, .y = height } },
        .left => .{ .a = .{ .x = 0, .y = from }, .b = .{ .x = 0, .y = to } },
        .right => .{ .a = .{ .x = width, .y = from }, .b = .{ .x = width, .y = to } },
    };
}

/// Where the centre of a Base of `radius` touches `stretch` (an `entryStretch`) from outside the
/// battlefield (R-033): the stretch moved out by the radius.
pub fn startLine(stretch: shapes.Segment, radius: i32) shapes.Segment {
    var line = stretch;
    if (stretch.a.y == stretch.b.y) {
        const y = if (stretch.a.y == 0) -radius else stretch.a.y + radius;
        line.a.y = y;
        line.b.y = y;
    } else {
        const x = if (stretch.a.x == 0) -radius else stretch.a.x + radius;
        line.a.x = x;
        line.b.x = x;
    }
    return line;
}

/// The stretch of `edge` reaching `depth_inches` into the battlefield.
pub fn zoneOfInfluence(battlefield: *const Battlefield, edge: EntryEdge, depth_inches: u8) Zone {
    const stretch = entryStretch(battlefield, edge);
    const depth = @as(i32, depth_inches) * units_per_inch;
    const across = edge.side == .top or edge.side == .bottom;
    assert(depth > 0);
    assert(depth <= if (across) battlefield.height else battlefield.width);
    var zone: shapes.Box = .{ .min = stretch.a, .max = stretch.b };
    switch (edge.side) {
        .top => zone.max.y += depth,
        .bottom => zone.min.y -= depth,
        .left => zone.max.x += depth,
        .right => zone.min.x -= depth,
    }
    return .{ .box = zone };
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
