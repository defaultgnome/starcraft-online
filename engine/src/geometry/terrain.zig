//! Terrain pieces: how they stack, group and obstruct.

const std = @import("std");
const assert = std.debug.assert;
const TerrainId = @import("../ids.zig").TerrainId;
const limits = @import("limits.zig");
const shapes = @import("shapes.zig");

pub const Terrain = struct {
    /// Convex polygon with positive winding.
    footprint: []const shapes.Point,
    size: u8,
    kind: Kind,
    /// Stacked on another piece: Effective Size adds the parent's.
    on: ?TerrainId = null,
    /// Where elevation changes. A platform without any is IMPASSABLE.
    access_points: []const shapes.Segment = &.{},
    /// Shared by the convex parts of one physical piece (R-023).
    group: ?u16 = null,

    pub const Kind = enum { wall, platform, ramp, grass };
};

/// The piece's Size plus that of every piece under it. A loaded battlefield keeps it in a byte.
pub fn effectiveSize(terrain: []const Terrain, id: TerrainId) u8 {
    var total: u8 = 0;
    var current: ?TerrainId = id;
    for (0..limits.terrain_stack_depth_max) |_| {
        const piece = terrain[current orelse break];
        total += piece.size;
        current = piece.on;
    } else assert(current == null);
    return total;
}

/// The piece at the bottom of `id`'s stack.
pub fn stackRoot(terrain: []const Terrain, id: TerrainId) TerrainId {
    var current = id;
    for (0..limits.terrain_stack_depth_max) |_| {
        current = terrain[current].on orelse return current;
    }
    unreachable;
}

/// A model can stand on it.
pub fn isStandable(piece: Terrain) bool {
    return piece.kind == .platform or piece.kind == .ramp;
}

/// R-034: only a platform can be IMPASSABLE.
pub fn isImpassable(piece: Terrain) bool {
    return piece.kind == .platform and piece.access_points.len == 0;
}

/// A ground model cannot move across its edge other than at an Access Point.
pub fn blocksPassage(piece: Terrain) bool {
    return switch (piece.kind) {
        .wall => piece.size >= 2,
        .platform, .ramp => true,
        .grass => false,
    };
}

/// One physical piece: the same id, or parts sharing a group.
pub fn sameGroup(terrain: []const Terrain, a: TerrainId, b: TerrainId) bool {
    if (a == b) return true;
    const group = terrain[a].group orelse return false;
    return terrain[b].group == group;
}
