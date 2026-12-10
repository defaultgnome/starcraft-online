//! What the geometry looks at: the battlefield, the terrain still on it and every model. The
//! caller builds it, resolving Statuses into each `Body`.

const std = @import("std");
const assert = std.debug.assert;
const Battlefield = @import("../battlefield.zig").Battlefield;
const ids = @import("../ids.zig");
const limits = @import("limits.zig");
const shapes = @import("shapes.zig");

/// One bit per `TerrainId`.
pub const TerrainMask = u64;

/// The bit of `id` in a `TerrainMask`.
pub fn terrainBit(id: ids.TerrainId) TerrainMask {
    return @as(TerrainMask, 1) << @intCast(id);
}

/// What a line of sight starts or ends at.
pub const Viewpoint = struct {
    circle: shapes.Circle,
    size: u8,
    flying: bool,
    /// Set when only this point, not the whole circle, says what it stands on (R-070). Distance
    /// and sight lines still use the circle.
    footing: ?shapes.Point = null,

    /// What elevation is read from.
    pub fn standingCircle(viewpoint: Viewpoint) shapes.Circle {
        const point = viewpoint.footing orelse return viewpoint.circle;
        return .{ .centre = point, .radius = 0 };
    }
};

pub const Body = struct {
    unit: ids.UnitId,
    owner: ids.PlayerId,
    model: ids.ModelIndex,
    circle: shapes.Circle,
    /// 0 when BURROWED. A card without a Size is only legal on a Flying Unit.
    size: u8,
    flying: bool,
    /// Other models may move through it.
    burrowed: bool = false,
    /// Holo Decoy (the Decoy ability): never Engaged, and no Engagement Range keeps a model from
    /// it (R-197).
    decoy: bool = false,
    /// DISPLACEMENT (Gliding): a Leading Model may end overlapping it (R-198).
    displacement: bool = false,

    pub fn viewpoint(body: Body) Viewpoint {
        return .{ .circle = body.circle, .size = body.size, .flying = body.flying };
    }
};

/// A token on the battlefield: Size 0 terrain with its own base, which a move crosses and no
/// Model ends on (rules 7.3.1).
pub const TokenBody = struct {
    id: u16,
    circle: shapes.Circle,
    /// A Force Field or Force Wall: a mover below `limits.force_field_crossing_size_min` cannot
    /// cross it, and one that does takes it away.
    force_field: bool = false,
    /// DISPLACEMENT: a Leading Model may end overlapping it.
    displacement: bool = false,
};

/// One bit per index into `Board.tokens`.
pub const TokenMask = u64;

pub const Board = struct {
    battlefield: *const Battlefield,
    /// Removed grass has its bit cleared.
    present: TerrainMask,
    /// Every model on the battlefield.
    bodies: []const Body,
    /// Every token on the battlefield.
    tokens: []const TokenBody = &.{},

    pub fn init(
        battlefield: *const Battlefield,
        present: TerrainMask,
        bodies: []const Body,
    ) Board {
        assert(bodies.len <= limits.board_model_count_max);
        for (bodies) |body| {
            assert(unitModelCount(bodies, body.unit) <= limits.unit_model_count_max);
        }
        return .{ .battlefield = battlefield, .present = present, .bodies = bodies };
    }

    /// The board with these tokens on it.
    pub fn withTokens(board: Board, tokens: []const TokenBody) Board {
        assert(tokens.len <= @bitSizeOf(TokenMask));
        for (tokens) |token| {
            assert(token.circle.base().valid());
        }
        var result = board;
        result.tokens = tokens;
        return result;
    }

    pub fn isPresent(board: *const Board, id: ids.TerrainId) bool {
        assert(id < board.battlefield.terrain.len);
        return board.present & terrainBit(id) != 0;
    }
};

pub fn allPresent(terrain_count: usize) TerrainMask {
    assert(terrain_count <= limits.terrain_count_max);
    if (terrain_count == 0) return 0;
    return @as(TerrainMask, std.math.maxInt(TerrainMask)) >>
        @intCast(@bitSizeOf(TerrainMask) - terrain_count);
}

fn unitModelCount(bodies: []const Body, unit: ids.UnitId) u32 {
    var count: u32 = 0;
    for (bodies) |body| {
        if (body.unit == unit) count += 1;
    }
    return count;
}
