//! What a mover cannot pass (ADR-0010): walls of Size 2 and above, the edges of platforms and
//! ramps away from their access points, other models, and gaps too narrow to go through. Nothing
//! is grown here: `traverse` keeps the Base's radius from each.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("../ids.zig");
const board_types = @import("board.zig");
const closures = @import("closures.zig");
const limits = @import("limits.zig");
const openings = @import("openings.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Board = board_types.Board;
const Point = shapes.Point;
const Segment = shapes.Segment;
const TerrainId = ids.TerrainId;

pub const Mover = struct {
    unit: ids.UnitId,
    owner: ids.PlayerId,
    radius: i32,
    size: u8,
    flying: bool,
};

/// R-028: the narrowest gap the mover goes through, its Gap Clearance or its Base if wider.
pub fn gapWidthMin(mover: Mover) i32 {
    const clearance =
        if (mover.size <= 2) limits.gap_clearance_small else limits.gap_clearance_large;
    return @max(clearance, 2 * mover.radius);
}

/// The platform or ramp a centre is over; null is GROUND LEVEL.
pub const Layer = ?TerrainId;

/// An access point as the mover sees it.
pub const Portal = struct {
    /// The piece that lists it.
    piece: TerrainId,
    segment: Segment,
    inner: Layer,
    outer: Layer,
    /// Wide enough for the mover. An unusable one is as solid as the rest of the edge.
    usable: bool,
};

/// A stretch of a platform's or ramp's edge with no way through.
pub const Edge = struct {
    piece: TerrainId,
    segment: Segment,
};

pub const Obstacles = struct {
    board: *const Board,
    mover: Mover,
    /// Deploy: the stretch of battlefield edge the mover comes in over (R-033).
    entry_edge: ?Segment,
    portals: []const Portal,
    edges: []const Edge,
    /// Pieces with a way in.
    open: board_types.TerrainMask,
    models: []const shapes.Circle,
    /// Segments across gaps narrower than `gapWidthMin`: no leg or link crosses one.
    closures: []const Segment,
    /// Ends of closures on a platform's edge, seen from on top: a centre on the edge keeps off.
    closure_edge_ends: []const Point,
    /// Platforms and ramps big enough to hold the mover's whole Base (R-035).
    roomy: board_types.TerrainMask,
    /// Ends of access points a leg's centre may not cross, where half the gap exceeds the radius.
    guards: []const Segment,

    /// `board` must outlive the result. `pass_through` are Units a Coherency Link may cross; a
    /// Leading Model's path takes none.
    pub fn build(
        arena: Allocator,
        board: *const Board,
        mover: Mover,
        pass_through: []const ids.UnitId,
    ) Allocator.Error!Obstacles {
        return assemble(arena, board, mover, pass_through, null);
    }

    /// For a Deploy: also lets the centre stand just outside `entry_edge`, and opens the platforms
    /// that touch it.
    pub fn buildFromEntryEdge(
        arena: Allocator,
        board: *const Board,
        mover: Mover,
        entry_edge: Segment,
    ) Allocator.Error!Obstacles {
        return assemble(arena, board, mover, &.{}, entry_edge);
    }

    /// The highest present platform or ramp holding `centre`. Unlike `elevation.standing` it
    /// ignores the Base, which hangs over a higher neighbour near the top of a ramp.
    pub fn layerAt(obstacles: *const Obstacles, centre: Point) Layer {
        if (obstacles.mover.flying) return null;
        return pieceUnder(obstacles.board, centre);
    }
};

/// The highest present platform or ramp holding `centre`, ties to the lowest id.
pub fn pieceUnder(board: *const Board, centre: Point) Layer {
    const terrain = board.battlefield.terrain;
    var found: Layer = null;
    var found_size: u8 = 0;
    for (terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (!terrain_rules.isStandable(piece)) continue;
        if (!board.isPresent(id)) continue;
        if (!polygon.containsPoint(piece.footprint, centre)) continue;
        const size = terrain_rules.effectiveSize(terrain, id);
        if (found != null and size <= found_size) continue;
        found = id;
        found_size = size;
    }
    return found;
}

fn assemble(
    arena: Allocator,
    board: *const Board,
    mover: Mover,
    pass_through: []const ids.UnitId,
    entry_edge: ?Segment,
) Allocator.Error!Obstacles {
    assert(mover.radius > 0);
    assert(mover.radius <= limits.base_radius_max);
    var result: Obstacles = .{
        .board = board,
        .mover = mover,
        .entry_edge = entry_edge,
        .portals = &.{},
        .edges = &.{},
        .open = 0,
        .models = &.{},
        .closures = &.{},
        .closure_edge_ends = &.{},
        .roomy = roomyPieces(board, mover.radius),
        .guards = &.{},
    };
    // A Flying move is point to point: only its end is checked.
    if (mover.flying) return result;
    result.portals = try openings.portals(arena, board, mover);
    const cut = try openings.solidEdges(arena, board, result.portals, entry_edge);
    result.edges = cut.edges;
    result.open = cut.open;
    result.guards = try openings.guards(arena, result.portals, mover);
    result.models = try solidModels(arena, board, mover, pass_through);
    const found = try closures.build(arena, &result);
    result.closures = found.segments;
    result.closure_edge_ends = found.edge_ends;
    return result;
}

fn roomyPieces(board: *const Board, radius: i32) board_types.TerrainMask {
    var roomy: board_types.TerrainMask = 0;
    for (board.battlefield.terrain, 0..) |piece, index| {
        if (!terrain_rules.isStandable(piece)) continue;
        if (!polygon.holdsCircle(piece.footprint, radius)) continue;
        roomy |= @as(board_types.TerrainMask, 1) << @intCast(index);
    }
    return roomy;
}

fn solidModels(
    arena: Allocator,
    board: *const Board,
    mover: Mover,
    pass_through: []const ids.UnitId,
) Allocator.Error![]const shapes.Circle {
    var models: std.ArrayList(shapes.Circle) = .empty;
    for (board.bodies) |body| {
        if (body.unit == mover.unit) continue;
        if (body.flying or body.burrowed) continue;
        if (std.mem.findScalar(ids.UnitId, pass_through, body.unit) != null) continue;
        try models.append(arena, body.circle);
    }
    return models.items;
}
