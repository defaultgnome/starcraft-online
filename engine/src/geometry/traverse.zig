//! Exact checks of legs, links and paths against `Obstacles`.

const std = @import("std");
const assert = std.debug.assert;
const TerrainId = @import("../ids.zig").TerrainId;
const board_types = @import("board.zig");
const closures = @import("closures.zig");
const elevation = @import("elevation.zig");
const int_math = @import("int_math.zig");
const obstacle_types = @import("obstacles.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Board = board_types.Board;
const TerrainMask = board_types.TerrainMask;
const Mover = obstacle_types.Mover;
const Obstacles = obstacle_types.Obstacles;
const Point = shapes.Point;
const Segment = shapes.Segment;
const Circle = shapes.Circle;

pub const PathCheck = union(enum) {
    /// The path's length, each leg rounded down.
    ok: u32,
    /// The first leg that cannot be walked; the last one also when the move cannot end there.
    blocked_leg: u8,
};

/// The mover's Base can travel straight from `from` to `to`. A platform's edge may be hung over
/// from on top all along the leg (R-035); `positionClear` is what a point on the way needs.
pub fn legClear(obstacles: *const Obstacles, from: Point, to: Point) bool {
    if (obstacles.mover.flying) return true;
    if (!onBattlefield(obstacles, from) or !onBattlefield(obstacles, to)) return false;
    const radius = obstacles.mover.radius;
    const leg: Segment = .{ .a = from, .b = to };
    const terrain = obstacles.board.battlefield.terrain;
    for (terrain, 0..) |piece, index| {
        if (!isBarrier(obstacles, @intCast(index))) continue;
        const box = polygon.boundingBox(piece.footprint);
        if (!closures.near(leg, .{ .a = box.min, .b = box.max }, radius)) continue;
        if (!polygon.segmentClearBy(piece.footprint, leg, radius)) return false;
    }
    for (obstacles.edges) |edge| {
        if (!closures.near(leg, edge.segment, radius)) continue;
        if (!clearOfEdge(terrain[edge.piece].footprint, leg, edge.segment, radius)) return false;
    }
    for (obstacles.models) |model| {
        const centre: Segment = .{ .a = model.centre, .b = model.centre };
        if (!closures.near(leg, centre, model.radius + radius)) continue;
        if (int_math.pointSegmentCloser(model.centre, leg, model.radius + radius)) return false;
    }
    if (touchesAny(leg, obstacles.closure_edge_ends)) return false;
    return !crossesAny(leg, obstacles.closures) and !crossesAny(leg, obstacles.guards);
}

/// A Coherency Link can run from `a` to `b` (R-030): the line between the centres, which needs no
/// room for a Base but crosses no solid terrain edge, other model or narrow gap.
pub fn linkClear(obstacles: *const Obstacles, a: Point, b: Point) bool {
    if (obstacles.mover.flying) return true;
    const link: Segment = .{ .a = a, .b = b };
    for (obstacles.board.battlefield.terrain, 0..) |piece, index| {
        if (!isBarrier(obstacles, @intCast(index))) continue;
        if (polygon.segmentTouches(piece.footprint, link)) return false;
    }
    const terrain = obstacles.board.battlefield.terrain;
    for (obstacles.edges) |edge| {
        if (!polygon.segmentsIntersect(link, edge.segment)) continue;
        // A centre on the edge is on the piece.
        const footprint = terrain[edge.piece].footprint;
        if (!polygon.containsPoint(footprint, a)) return false;
        if (!polygon.containsPoint(footprint, b)) return false;
    }
    for (obstacles.models) |model| {
        if (int_math.pointSegmentCloser(model.centre, link, model.radius)) return false;
    }
    if (touchesAny(link, obstacles.closure_edge_ends)) return false;
    return !crossesAny(link, obstacles.closures);
}

/// The Base can be at `point` in the middle of a move: hanging over a platform's edge only from on
/// top (R-035). Not on a closure or guard either, which two legs meeting there would get past
/// uncrossed.
pub fn positionClear(obstacles: *const Obstacles, point: Point) bool {
    if (obstacles.mover.flying) return true;
    const terrain = obstacles.board.battlefield.terrain;
    for (obstacles.edges) |edge| {
        const radius = obstacles.mover.radius;
        if (!int_math.pointSegmentCloser(point, edge.segment, radius)) continue;
        if (!polygon.containsPoint(terrain[edge.piece].footprint, point)) return false;
    }
    if (liesWithin(point, obstacles.closures)) return false;
    if (touchesAny(.{ .a = point, .b = point }, obstacles.closure_edge_ends)) return false;
    if (liesWithin(point, obstacles.guards)) return false;
    return legClear(obstacles, point, point);
}

/// The Leading Model's path: straight legs from `start` through `waypoints` to `end`.
pub fn checkPath(
    obstacles: *const Obstacles,
    start: Point,
    waypoints: []const Point,
    end: Point,
) PathCheck {
    assert(waypoints.len < std.math.maxInt(u8));
    var from = start;
    var length: u32 = 0;
    for (0..waypoints.len + 1) |leg| {
        const last = leg == waypoints.len;
        const to = if (last) end else waypoints[leg];
        const stands = if (last) endpointFits(obstacles, to) else positionClear(obstacles, to);
        if (!stands or !legClear(obstacles, from, to)) return .{ .blocked_leg = @intCast(leg) };
        length += int_math.lengthFloor(from, to);
        from = to;
    }
    return .{ .ok = length };
}

/// The mover may end here: whole Base on the battlefield, on no other Unit's model, and over no
/// terrain except grass and what it stands on. It hangs over no edge of a platform or ramp that
/// could hold it; on one too narrow only the centre needs to be on it (R-035). The mover's own
/// Unit is ignored: its other models are placed afterwards. It overlaps no token or Model but one
/// with DISPLACEMENT, which only the Leading Model may end on: see `onAnyToken` and
/// `onDisplacementBody`.
pub fn endpointFits(obstacles: *const Obstacles, end: Point) bool {
    const board = obstacles.board;
    const mover = obstacles.mover;
    // R-029: no Gap Clearance here; stopping needs room for the Base only.
    if (!insideBy(board, end, mover.radius)) return false;
    const base: Circle = .{ .centre = end, .radius = mover.radius };
    for (board.bodies) |body| {
        if (body.unit == mover.unit or body.displacement) continue;
        if (shapes.circlesOverlap(base, body.circle)) return false;
    }
    if (onToken(board, base)) return false;
    const stand = elevation.standing(board, base, mover.flying);
    if (stand.piece) |id| {
        const on_it = polygon.containsPoint(board.battlefield.terrain[id].footprint, end);
        if (!on_it and !atJunction(obstacles, base, id)) return false;
        if (!enterable(obstacles, id)) return false;
    }
    if (hangsOver(obstacles, base)) return false;
    return clearOfTerrain(board, base, stand);
}

/// The Base overlaps a Model with DISPLACEMENT (Gliding).
pub fn onDisplacementBody(board: *const Board, base: Circle) bool {
    for (board.bodies) |body| {
        if (body.displacement and shapes.circlesOverlap(base, body.circle)) return true;
    }
    return false;
}

/// The Base overlaps a token, DISPLACEMENT or not.
pub fn onAnyToken(board: *const Board, base: Circle) bool {
    for (board.tokens) |token| {
        if (shapes.circlesOverlap(base, token.circle)) return true;
    }
    return false;
}

/// The centre is on a platform or ramp that could hold the whole Base, and the Base reaches over
/// a solid stretch of its edge. Over an access point it stands on both sides instead (R-020).
fn hangsOver(obstacles: *const Obstacles, base: Circle) bool {
    const terrain = obstacles.board.battlefield.terrain;
    for (obstacles.edges) |edge| {
        if (obstacles.roomy & bit(edge.piece) == 0) continue;
        if (!int_math.pointSegmentCloser(base.centre, edge.segment, base.radius)) continue;
        if (polygon.containsPoint(terrain[edge.piece].footprint, base.centre)) return true;
    }
    return false;
}

/// Grass the moving Base passes over (R-031); a Flying mover passes over none.
pub fn grassCrossed(board: *const Board, mover: Mover, points: []const Point) TerrainMask {
    assert(points.len > 0);
    var crossed: TerrainMask = 0;
    if (mover.flying) return crossed;
    for (board.battlefield.terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (piece.kind != .grass or !board.isPresent(id)) continue;
        for (points[0 .. points.len - 1], points[1..]) |a, b| {
            const leg: Segment = .{ .a = a, .b = b };
            if (polygon.segmentClearBy(piece.footprint, leg, mover.radius)) continue;
            crossed |= bit(id);
        }
    }
    return crossed;
}

/// Grass a Base overlaps where it is.
pub fn grassUnder(board: *const Board, circle: Circle) TerrainMask {
    var under: TerrainMask = 0;
    for (board.battlefield.terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (piece.kind != .grass or !board.isPresent(id)) continue;
        if (polygon.circleOverlaps(piece.footprint, circle)) under |= bit(id);
    }
    return under;
}

fn bit(id: TerrainId) TerrainMask {
    return @as(TerrainMask, 1) << @intCast(id);
}

/// A wall too tall for this mover to cross.
fn isBarrier(obstacles: *const Obstacles, id: TerrainId) bool {
    if (obstacles.passable & bit(id) != 0) return false;
    const board = obstacles.board;
    const piece = board.battlefield.terrain[id];
    return piece.kind == .wall and terrain_rules.blocksPassage(piece) and board.isPresent(id);
}

/// The Base overlaps a token it may not end on.
fn onToken(board: *const Board, base: Circle) bool {
    for (board.tokens) |token| {
        if (token.displacement) continue;
        if (shapes.circlesOverlap(base, token.circle)) return true;
    }
    return false;
}

fn insideBy(board: *const Board, p: Point, margin: i32) bool {
    const battlefield = board.battlefield;
    if (p.x < margin or p.x > battlefield.width - margin) return false;
    return p.y >= margin and p.y <= battlefield.height - margin;
}

/// On the battlefield, or on its way in over the entry edge (R-033).
fn onBattlefield(obstacles: *const Obstacles, centre: Point) bool {
    const radius = obstacles.mover.radius;
    if (insideBy(obstacles.board, centre, radius)) return true;
    const entry = obstacles.entry_edge orelse return false;
    return int_math.pointSegmentWithin(centre, entry, radius);
}

/// False only for an IMPASSABLE platform that no access point, ramp or entry edge leads onto.
fn enterable(obstacles: *const Obstacles, id: TerrainId) bool {
    if (obstacles.mover.flying) return true;
    const terrain = obstacles.board.battlefield.terrain;
    if (!terrain_rules.isImpassable(terrain[id])) return true;
    for (0..terrain.len) |other| {
        if (obstacles.open & bit(@intCast(other)) == 0) continue;
        if (terrain_rules.sameGroup(terrain, id, @intCast(other))) return true;
    }
    return false;
}

/// The centre is on a ramp or platform and the Base reaches over an access point from it to
/// `higher`, which it then stands on (R-020).
fn atJunction(obstacles: *const Obstacles, base: Circle, higher: TerrainId) bool {
    const lower = obstacles.layerAt(base.centre) orelse return false;
    for (obstacles.portals) |portal| {
        if (!portal.usable) continue;
        const up = portal.inner == lower and portal.outer == higher;
        const down = portal.inner == higher and portal.outer == lower;
        if (!up and !down) continue;
        if (int_math.pointSegmentCloser(base.centre, portal.segment, base.radius)) return true;
    }
    return false;
}

/// The Base overlaps no terrain but grass, what it stands on and lower platforms it hangs over.
fn clearOfTerrain(board: *const Board, base: Circle, stand: elevation.Standing) bool {
    const terrain = board.battlefield.terrain;
    for (terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        // R-032: a Flying Model, like any other, may end over grass and no other terrain.
        if (piece.kind == .grass or !board.isPresent(id)) continue;
        if (!polygon.circleOverlaps(piece.footprint, base)) continue;
        if (elevation.supports(board, stand, id)) continue;
        const size = terrain_rules.effectiveSize(terrain, id);
        if (terrain_rules.isStandable(piece) and size < stand.effective_size) continue;
        return false;
    }
    return true;
}

/// The parts of the leg outside the piece keep the Base's radius from its solid edge. Inside, the
/// Base may hang over the edge anywhere (R-035): the convex footprint keeps the centre on it. A
/// leg cannot leave without a part outside that touches the edge.
fn clearOfEdge(footprint: []const Point, leg: Segment, edge: Segment, radius: i32) bool {
    const from_inside = polygon.containsPoint(footprint, leg.a);
    const to_inside = polygon.containsPoint(footprint, leg.b);
    if (from_inside and to_inside) return true;
    if (!from_inside and !to_inside and !polygon.segmentTouches(footprint, leg)) {
        return segmentClearOf(leg, edge, radius);
    }
    if (!from_inside) {
        const part: Segment = .{ .a = leg.a, .b = entryPoint(footprint, leg.a, leg.b) };
        if (!segmentClearOf(part, edge, radius)) return false;
    }
    if (!to_inside) {
        const part: Segment = .{ .a = leg.b, .b = entryPoint(footprint, leg.b, leg.a) };
        if (!segmentClearOf(part, edge, radius)) return false;
    }
    return true;
}

/// Where the segment from `outside` towards `to`, which meets the footprint, first does so,
/// rounded to the grid.
fn entryPoint(footprint: []const Point, outside: Point, to: Point) Point {
    // The latest crossing into the half plane of an edge the start is beyond.
    var numerator: i64 = 0;
    var denominator: i64 = 1;
    for (footprint, 0..) |a, corner| {
        const b = footprint[(corner + 1) % footprint.len];
        const start = int_math.cross(a, b, outside);
        if (start >= 0) continue;
        const rise = int_math.cross(a, b, to) - start;
        assert(rise > 0);
        if (!int_math.fractionLess(numerator, denominator, -start, rise)) continue;
        numerator = -start;
        denominator = rise;
    }
    return .{
        .x = outside.x + rounded(@as(i64, to.x - outside.x) * numerator, denominator),
        .y = outside.y + rounded(@as(i64, to.y - outside.y) * numerator, denominator),
    };
}

fn rounded(numerator: i64, denominator: i64) i32 {
    return @intCast(@divFloor(2 * numerator + denominator, 2 * denominator));
}

/// The segments do not meet and stay at least `distance` apart.
fn segmentClearOf(a: Segment, b: Segment, distance: i32) bool {
    if (polygon.segmentsIntersect(a, b)) return false;
    if (int_math.pointSegmentCloser(a.a, b, distance)) return false;
    if (int_math.pointSegmentCloser(a.b, b, distance)) return false;
    if (int_math.pointSegmentCloser(b.a, a, distance)) return false;
    return !int_math.pointSegmentCloser(b.b, a, distance);
}

/// `point` is on one of the segments, between its ends.
fn liesWithin(point: Point, segments: []const Segment) bool {
    for (segments) |s| {
        if (std.meta.eql(point, s.a) or std.meta.eql(point, s.b)) continue;
        if (int_math.pointSegmentWithin(point, s, 0)) return true;
    }
    return false;
}

/// The segment passes within rounding of one of the points: closure ends are rounded to the grid.
fn touchesAny(segment: Segment, points: []const Point) bool {
    const rounding = 2;
    for (points) |p| {
        if (!closures.near(segment, .{ .a = p, .b = p }, rounding)) continue;
        if (int_math.pointSegmentCloser(p, segment, rounding)) return true;
    }
    return false;
}

fn crossesAny(segment: Segment, others: []const Segment) bool {
    for (others) |other| {
        if (!closures.near(segment, other, 1)) continue;
        if (polygon.segmentsCross(segment, other)) return true;
    }
    return false;
}
