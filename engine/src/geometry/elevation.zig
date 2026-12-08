//! Where a base stands. Elevation is derived from the position, never stored.

const TerrainId = @import("../ids.zig").TerrainId;
const board_types = @import("board.zig");
const limits = @import("limits.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Board = board_types.Board;

/// An Effective Size from which a platform is HIGH GROUND rather than MID.
const high_ground_size_min = 3;

pub const Elevation = enum { ground, mid, high };

pub const Standing = struct {
    /// Null at GROUND LEVEL.
    piece: ?TerrainId,
    elevation: Elevation,
    /// Of `piece`; 0 at GROUND LEVEL.
    effective_size: u8,
};

pub const EffectiveSize = union(enum) {
    finite: u16,
    /// Above every piece.
    flying,
};

/// The highest present platform or ramp the base overlaps; ties go to the lowest id (R-020).
/// A Flying model is never elevated (R-019).
pub fn standing(board: *const Board, circle: shapes.Circle, flying: bool) Standing {
    var found: Standing = .{ .piece = null, .elevation = .ground, .effective_size = 0 };
    if (flying) return found;
    const terrain = board.battlefield.terrain;
    for (terrain, 0..) |piece, index| {
        const id: TerrainId = @intCast(index);
        if (!terrain_rules.isStandable(piece)) continue;
        if (!board.isPresent(id)) continue;
        if (!polygon.circleOverlaps(piece.footprint, circle)) continue;
        const size = terrain_rules.effectiveSize(terrain, id);
        if (found.piece != null and size <= found.effective_size) continue;
        const high = piece.kind == .platform and size >= high_ground_size_min;
        const level: Elevation = if (high) .high else .mid;
        found = .{ .piece = id, .elevation = level, .effective_size = size };
    }
    return found;
}

/// The model's Size plus the Effective Size of the piece it stands on.
pub fn effectiveSizeOf(board: *const Board, viewpoint: board_types.Viewpoint) EffectiveSize {
    if (viewpoint.flying) return .flying;
    const under = standing(board, viewpoint.standingCircle(), false).effective_size;
    return .{ .finite = @as(u16, viewpoint.size) + under };
}

/// `id` is the piece stood on, one under it, or part of the same group as one of those.
pub fn supports(board: *const Board, stand: Standing, id: TerrainId) bool {
    const terrain = board.battlefield.terrain;
    var current = stand.piece;
    // A loaded stack ends within the limit.
    for (0..limits.terrain_stack_depth_max) |_| {
        const piece = current orelse return false;
        if (terrain_rules.sameGroup(terrain, piece, id)) return true;
        current = terrain[piece].on;
    }
    return false;
}
