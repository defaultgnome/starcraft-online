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
    /// What a path keeps from walls and gaps: `Base.pathRadius`.
    radius: i32,
    /// The Base when it is not round; null is a round Base of `radius`.
    base: ?shapes.Base = null,
    /// The way the Base faces where it ends: the Leading Model's own, as no command names one yet.
    facing: shapes.Facing = 0,
    size: u8,
    flying: bool,
    /// Holo Decoy: Engagement Range keeps no model from it (R-197).
    decoy: bool = false,
    /// Its own Gap Clearance (Large); null goes by its Size.
    gap_clearance: ?i32 = null,
    /// Walls, platforms and ramps up to this Effective Size are passed through (Raptor Strain).
    passes_size_max: ?u8 = null,
    /// Climbs onto and off any platform or ramp with a way in, away from its access points.
    ignores_access_points: bool = false,
    /// Set down (PLACE): the Base ends wholly on one elevation, not hanging over a platform edge.
    ends_level: bool = false,
    /// Moves through other Units' bases (Tunneling Claws).
    through_units: bool = false,
    /// Its Unit's Horizontal Coherency (Squadron).
    coherency_distance: i32 = limits.coherency_distance,

    /// The Base set at `centre`, facing as given.
    pub fn baseAt(mover: Mover, centre: Point, facing: shapes.Facing) shapes.Circle {
        const base = mover.base orelse return .{ .centre = centre, .radius = mover.radius };
        return base.at(centre, facing);
    }

    /// The Base set at `centre`, facing as the mover does.
    pub fn at(mover: Mover, centre: Point) shapes.Circle {
        return mover.baseAt(centre, mover.facing);
    }

    /// The facing a command naming `asked` gives the Base (R-192): a round Base has none to turn.
    pub fn facingFor(mover: Mover, asked: ?shapes.Facing) shapes.Facing {
        if (mover.base == null) return mover.facing;
        return asked orelse mover.facing;
    }

    /// From the centre to the farthest point of the Base, whichever way it faces.
    pub fn reach(mover: Mover) i32 {
        const base = mover.base orelse return mover.radius;
        return base.reach();
    }

    /// As Coherency Links see it: moving through other Units' bases is for the move only.
    pub fn linking(mover: Mover) Mover {
        var links = mover;
        links.through_units = false;
        return links;
    }
};

/// R-028: the narrowest gap the mover goes through, its Gap Clearance or its Base if wider.
pub fn gapWidthMin(mover: Mover) i32 {
    const by_size =
        if (mover.size <= 2) limits.gap_clearance_small else limits.gap_clearance_large;
    return @max(mover.gap_clearance orelse by_size, 2 * mover.radius);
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
    /// Pieces the mover goes through or over as if they were not there; it still cannot end
    /// inside a wall.
    passable: board_types.TerrainMask,
    /// Ends of access points a leg's centre may not cross, where half the gap exceeds the radius.
    guards: []const Segment,

    /// The same obstacles for a mover ending its move facing `asked`. Nothing built here depends
    /// on the facing, since a path keeps only half the Base's width.
    pub fn faced(obstacles: Obstacles, asked: ?shapes.Facing) Obstacles {
        var copy = obstacles;
        copy.mover.facing = obstacles.mover.facingFor(asked);
        return copy;
    }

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
        .passable = passablePieces(board, mover),
    };
    // A Flying move is point to point: only its end is checked.
    if (mover.flying) return result;
    result.portals = try openings.portals(arena, board, mover);
    const cut = try openings.solidEdges(arena, board, result.portals, entry_edge);
    const climbable = result.passable | climbablePieces(board, mover);
    result.edges = try edgesOutside(arena, cut.edges, climbable);
    result.open = cut.open | climbable;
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
        roomy |= board_types.terrainBit(@intCast(index));
    }
    return roomy;
}

/// Present pieces up to the mover's `passes_size_max`.
fn passablePieces(board: *const Board, mover: Mover) board_types.TerrainMask {
    const size_max = mover.passes_size_max orelse return 0;
    var passable: board_types.TerrainMask = 0;
    const terrain = board.battlefield.terrain;
    for (terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (piece.kind == .grass or !board.isPresent(id)) continue;
        if (terrain_rules.effectiveSize(terrain, id) > size_max) continue;
        passable |= board_types.terrainBit(id);
    }
    return passable;
}

/// With `ignores_access_points`: every platform and ramp that is not IMPASSABLE.
fn climbablePieces(board: *const Board, mover: Mover) board_types.TerrainMask {
    if (!mover.ignores_access_points) return 0;
    var climbable: board_types.TerrainMask = 0;
    for (board.battlefield.terrain, 0..) |piece, index| {
        if (!terrain_rules.isStandable(piece)) continue;
        if (terrain_rules.isImpassable(board.battlefield.terrain, @intCast(index))) continue;
        climbable |= board_types.terrainBit(@intCast(index));
    }
    return climbable;
}

fn edgesOutside(
    arena: Allocator,
    edges: []const Edge,
    pieces: board_types.TerrainMask,
) Allocator.Error![]const Edge {
    if (pieces == 0) return edges;
    var kept: std.ArrayList(Edge) = .empty;
    for (edges) |edge| {
        if (pieces & board_types.terrainBit(edge.piece) != 0) continue;
        try kept.append(arena, edge);
    }
    return kept.items;
}

/// Other Units' ground Models, and the Force Fields and Walls the mover is too small to cross.
fn solidModels(
    arena: Allocator,
    board: *const Board,
    mover: Mover,
    pass_through: []const ids.UnitId,
) Allocator.Error![]const shapes.Circle {
    var models: std.ArrayList(shapes.Circle) = .empty;
    for (board.bodies) |body| {
        if (mover.through_units) break;
        if (body.unit == mover.unit) continue;
        if (body.flying or body.burrowed) continue;
        if (std.mem.findScalar(ids.UnitId, pass_through, body.unit) != null) continue;
        try models.append(arena, body.circle);
    }
    for (board.tokens) |token| {
        if (!token.force_field or mover.size >= limits.force_field_crossing_size_min) continue;
        try models.append(arena, token.circle);
    }
    return models.items;
}
