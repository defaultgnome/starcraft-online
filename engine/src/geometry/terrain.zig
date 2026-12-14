//! Terrain pieces: how they stack, group and obstruct.

const std = @import("std");
const assert = std.debug.assert;
const TerrainId = @import("../ids.zig").TerrainId;
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const shapes = @import("shapes.zig");

pub const Terrain = struct {
    /// Convex polygon with positive winding.
    footprint: []const shapes.Point,
    size: u8,
    kind: Kind,
    /// Stacked on another piece: Effective Size adds the parent's.
    on: ?TerrainId = null,
    /// Where elevation changes. On a ramp; maps stored before #86 also have them on platforms.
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

/// R-034: a platform no access point leads onto. A ramp's access point along one of its sides
/// leads onto it; its own (stored maps) still count.
pub fn isImpassable(terrain: []const Terrain, id: TerrainId) bool {
    const piece = terrain[id];
    if (piece.kind != .platform or piece.access_points.len > 0) return false;
    for (terrain) |other| {
        if (other.kind != .ramp) continue;
        for (other.access_points) |access| {
            if (liesAlong(piece.footprint, access)) return false;
        }
    }
    return true;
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

/// Part of `access`, of positive length, runs along a side of `footprint`.
fn liesAlong(footprint: []const shapes.Point, access: shapes.Segment) bool {
    for (footprint, 0..) |a, corner| {
        const b = footprint[(corner + 1) % footprint.len];
        if (int_math.cross(a, b, access.a) != 0) continue;
        if (int_math.cross(a, b, access.b) != 0) continue;
        const from = int_math.dot(a, b, access.a);
        const to = int_math.dot(a, b, access.b);
        const low = @max(0, @min(from, to));
        if (low < @min(int_math.distanceSquared(a, b), @max(from, to))) return true;
    }
    return false;
}
