//! Where each movement Action may end.

const std = @import("std");
const assert = std.debug.assert;
const ids = @import("../ids.zig");
const board_types = @import("board.zig");
const terrainBit = board_types.terrainBit;
const elevation = @import("elevation.zig");
const directions = @import("directions.zig");
const engagement = @import("engagement.zig");
const int_math = @import("int_math.zig");
const limits = @import("limits.zig");
const measure = @import("measure.zig");
const obstacle_types = @import("obstacles.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const traverse = @import("traverse.zig");
const Battlefield = @import("../battlefield.zig").Battlefield;
const Board = board_types.Board;
const TerrainMask = board_types.TerrainMask;
const TokenMask = board_types.TokenMask;
const Mover = obstacle_types.Mover;
const Obstacles = obstacle_types.Obstacles;
const Circle = shapes.Circle;
const Point = shapes.Point;
const UnitId = ids.UnitId;

/// What the Action being resolved adds to where any Model of the Unit may end.
pub const EndRule = union(enum) {
    /// Move, Run and Disengage.
    move,
    /// The declared targets, which alone may be within Engagement Range.
    charge: []const UnitId,
    /// The enemy's Zones of Influence, one per Entry Edge.
    deploy: []const measure.Zone,
};

/// Any Model of the mover's Unit may end here: the Leading Model, whose charge also needs every
/// target, and each Model set around it.
pub fn modelEndpointLegal(obstacles: *const Obstacles, rule: EndRule, end: Point) bool {
    if (!traverse.endpointFits(obstacles, end)) return false;
    const base = obstacles.mover.at(end);
    const mover = obstacles.mover;
    if (mover.ends_level and !standsWhollyOn(obstacles.board, base, mover.flying)) return false;
    const spared: []const UnitId = switch (rule) {
        .charge => |targets| targets,
        .move, .deploy => &.{},
    };
    if (nearEnemy(obstacles, base, spared)) return false;
    return switch (rule) {
        .deploy => |zones| !withinAnyZone(zones, base),
        .move, .charge => true,
    };
}

/// R-217: the Effective Size every Model of a Unit set down but those on a ramp stands at, or
/// null for a Model that is exempt from it: on a ramp (wholly, by `standsWhollyOn`), Flying, or
/// of a mover that is not being set down.
pub fn levelOf(board: *const Board, mover: Mover, base: Circle) ?u8 {
    if (!mover.ends_level or mover.flying) return null;
    const stand = elevation.standing(board, base, false);
    if (onRamp(board, stand)) return null;
    return stand.effective_size;
}

/// R-217: `base` is level with the Circles of `set`: those not on a ramp share one Effective Size.
pub fn levelWithUnit(board: *const Board, mover: Mover, set: []const Circle, base: Circle) bool {
    const mine = levelOf(board, mover, base) orelse return true;
    for (set) |other| {
        const theirs = levelOf(board, mover, other) orelse continue;
        if (theirs != mine) return false;
    }
    return true;
}

/// Every Effective Size a Model not on a ramp may stand at: GROUND LEVEL and each platform's.
pub fn levelsOnBoard(
    arena: std.mem.Allocator,
    board: *const Board,
) std.mem.Allocator.Error![]const u8 {
    var found: std.ArrayList(u8) = .empty;
    try found.append(arena, 0);
    const terrain = board.battlefield.terrain;
    for (terrain, 0..) |piece, index| {
        const id: ids.TerrainId = @intCast(index);
        if (piece.kind != .platform or !board.isPresent(id)) continue;
        const size = terrain_rules.effectiveSize(terrain, id);
        if (std.mem.findScalar(u8, found.items, size) == null) try found.append(arena, size);
    }
    return found.items;
}

fn onRamp(board: *const Board, stand: elevation.Standing) bool {
    const id = stand.piece orelse return false;
    return board.battlefield.terrain[id].kind == .ramp;
}

/// R-217: the Base is on GROUND LEVEL clear of every platform, or wholly on the piece it stands
/// on, or on that piece with the others of its group at its elevation (a concave platform is
/// several convex pieces).
fn standsWhollyOn(board: *const Board, base: Circle, flying: bool) bool {
    const stand = elevation.standing(board, base, flying);
    const id = stand.piece orelse return true;
    const terrain = board.battlefield.terrain;
    if (polygon.holdsBase(terrain[id].footprint, base)) return true;
    if (terrain[id].group == null) return false;
    // ponytail: samples 16 points round each end of the spine, so a notch narrower than a 16th of
    // the Base's rim could slip through; exact union containment if a map ever has one.
    var spines: [2]shapes.Segment = undefined;
    var round: [1]shapes.Segment = .{.{ .a = base.centre, .b = base.centre }};
    const ends = if (base.half_spine == 0) round[0..] else shapes.spines(base, &spines);
    for (ends) |end| {
        for ([_]Point{ end.a, end.b }) |centre| {
            if (!heldByGroup(board, id, stand, centre)) return false;
            for (0..16) |step| {
                const rim = rimPoint(centre, @intCast(step * 4), base.radius);
                if (!heldByGroup(board, id, stand, rim)) return false;
            }
        }
    }
    return true;
}

fn rimPoint(centre: Point, facing: u32, radius: i32) Point {
    const way = directions.direction(facing);
    const dx = @divTrunc(@as(i64, radius) * way.x, directions.scale);
    const dy = @divTrunc(@as(i64, radius) * way.y, directions.scale);
    return .{ .x = centre.x + @as(i32, @intCast(dx)), .y = centre.y + @as(i32, @intCast(dy)) };
}

/// `point` is on a piece of the group of `id` at the same elevation as `stand`.
fn heldByGroup(
    board: *const Board,
    id: ids.TerrainId,
    stand: elevation.Standing,
    point: Point,
) bool {
    const terrain = board.battlefield.terrain;
    for (terrain, 0..) |piece, index| {
        const other: ids.TerrainId = @intCast(index);
        if (!board.isPresent(other) or !terrain_rules.sameGroup(terrain, id, other)) continue;
        if (terrain_rules.effectiveSize(terrain, other) != stand.effective_size) continue;
        if (polygon.containsPoint(piece.footprint, point)) return true;
    }
    return false;
}

/// A Model set around the Leading Model: as `modelEndpointLegal`, and on no token or Model with
/// DISPLACEMENT, since it lets only the Leading Model end on one (it then sets that aside, R-182,
/// R-198).
pub fn followerEndpointLegal(obstacles: *const Obstacles, rule: EndRule, end: Point) bool {
    // First: it judges a point off the battlefield, which the others assert against.
    if (!modelEndpointLegal(obstacles, rule, end)) return false;
    const base = obstacles.mover.at(end);
    if (traverse.onAnyToken(obstacles.board, base)) return false;
    return !traverse.onDisplacementBody(obstacles.board, base);
}

/// The Force Fields and Walls, by index into `board.tokens`, that a mover of Size 3 or more
/// crosses or ends on along `path`, start to end; they are removed. A smaller or Flying mover
/// never crosses one.
pub fn forceFieldsCrossed(board: *const Board, mover: Mover, path: []const Point) TokenMask {
    assert(path.len > 0);
    var crossed: TokenMask = 0;
    if (mover.flying or mover.size < limits.force_field_crossing_size_min) return crossed;
    for (board.tokens, 0..) |token, index| {
        if (!token.force_field) continue;
        if (!sweepTouches(mover, path, token.circle)) continue;
        crossed |= @as(TokenMask, 1) << @intCast(index);
    }
    return crossed;
}

/// Large: walls and IMPASSABLE platforms of Effective Size `size_max` or less, with nothing
/// stacked on them. Tokens are not terrain pieces, so are never among them.
pub fn removableTerrain(board: *const Board, size_max: u8) TerrainMask {
    const terrain = board.battlefield.terrain;
    var removable: TerrainMask = 0;
    for (terrain, 0..) |piece, index| {
        const id: ids.TerrainId = @intCast(index);
        if (!board.isPresent(id)) continue;
        if (piece.kind != .wall and !terrain_rules.isImpassable(terrain, id)) continue;
        if (terrain_rules.effectiveSize(terrain, id) > size_max) continue;
        if (carriesPiece(board, id)) continue;
        removable |= terrainBit(id);
    }
    return removable;
}

/// The pieces of `mask` that the moving Base passes through along `path`, start to end.
pub fn piecesCrossed(
    board: *const Board,
    mover: Mover,
    mask: TerrainMask,
    path: []const Point,
) TerrainMask {
    assert(path.len > 0);
    var crossed: TerrainMask = 0;
    for (board.battlefield.terrain, 0..) |piece, index| {
        const id: ids.TerrainId = @intCast(index);
        if (mask & terrainBit(id) == 0) continue;
        for (path[0 .. path.len - 1], path[1..]) |a, b| {
            const leg: shapes.Segment = .{ .a = a, .b = b };
            if (polygon.segmentClearBy(piece.footprint, leg, mover.radius)) continue;
            crossed |= terrainBit(id);
        }
    }
    return crossed;
}

/// The pieces of `mask` that a Base overlaps where it is.
pub fn piecesUnder(board: *const Board, mask: TerrainMask, base: Circle) TerrainMask {
    var under: TerrainMask = 0;
    for (board.battlefield.terrain, 0..) |piece, index| {
        const id: ids.TerrainId = @intCast(index);
        if (mask & terrainBit(id) == 0) continue;
        if (polygon.circleOverlaps(piece.footprint, base)) under |= terrainBit(id);
    }
    return under;
}

/// The Leading Model's end of a Move or Run. R-042: Disengage asks exactly the same.
pub fn moveEndpointLegal(obstacles: *const Obstacles, end: Point) bool {
    return modelEndpointLegal(obstacles, .move, end);
}

/// Engaged with every target (R-044), once the Grass `path` takes away is gone, and within
/// Engagement Range of no other enemy. `path` is the Leading Model's, start to end; checking it,
/// and the Charge Roll Distance that limits it (R-037), is the caller's.
pub fn chargeEndpointLegal(
    obstacles: *const Obstacles,
    path: []const Point,
    targets: []const UnitId,
) bool {
    assert(targets.len > 0);
    const end = path[path.len - 1];
    if (!modelEndpointLegal(obstacles, .{ .charge = targets }, end)) return false;
    const after = boardAfterPath(obstacles.board, obstacles.mover, path);
    for (targets) |target| {
        if (!engagesUnit(&after, obstacles.mover, end, target)) return false;
    }
    return true;
}

/// The board once the Leading Model has gone along `path`, start to end: the Grass its Base
/// passed over or ends on is removed at once (rules 8.5.3). Its Unit is still where it started.
pub fn boardAfterPath(board: *const Board, mover: Mover, path: []const Point) Board {
    assert(path.len > 0);
    const end = mover.at(path[path.len - 1]);
    const removed = traverse.grassCrossed(board, mover, path) | traverse.grassUnder(board, end);
    var after = board.*;
    after.present &= ~removed;
    return after;
}

pub fn deployEndpointLegal(
    obstacles: *const Obstacles,
    end: Point,
    enemy_zones: []const measure.Zone,
) bool {
    return modelEndpointLegal(obstacles, .{ .deploy = enemy_zones }, end);
}

/// Another present piece stands on `id`.
fn carriesPiece(board: *const Board, id: ids.TerrainId) bool {
    for (board.battlefield.terrain, 0..) |piece, index| {
        if (piece.on != id) continue;
        if (board.isPresent(@intCast(index))) return true;
    }
    return false;
}

/// The Base going along `path` overlaps `circle` somewhere.
pub fn sweepTouches(mover: Mover, path: []const Point, circle: Circle) bool {
    if (path.len == 1) {
        return shapes.legNearBase(.{ .a = path[0], .b = path[0] }, circle, mover.radius);
    }
    for (path[0 .. path.len - 1], path[1..]) |a, b| {
        if (shapes.legNearBase(.{ .a = a, .b = b }, circle, mover.radius)) return true;
    }
    return false;
}

pub fn withinAnyZone(zones: []const measure.Zone, base: Circle) bool {
    for (zones) |zone| {
        if (measure.withinZone(zone, base)) return true;
    }
    return false;
}

/// Ground Models keep more than 1 inch from enemy ground Models, Flying ones at least 1 inch from
/// enemy fliers; neither minds the other kind.
fn nearEnemy(obstacles: *const Obstacles, base: Circle, spared: []const UnitId) bool {
    const mover = obstacles.mover;
    for (obstacles.board.bodies) |body| {
        // R-197, R-198: a model that may end on a DISPLACEMENT Model may end beside it too.
        if (body.decoy or mover.decoy or body.displacement) continue;
        if (body.owner == mover.owner or body.flying != mover.flying) continue;
        if (std.mem.findScalar(UnitId, spared, body.unit) != null) continue;
        if (!mover.flying) {
            if (shapes.circlesWithin(base, body.circle, limits.engagement_range)) return true;
            continue;
        }
        // Growing a capsule base is growing its radius.
        var grown = base;
        grown.radius += limits.engagement_range;
        if (shapes.circlesOverlap(grown, body.circle)) return true;
    }
    return false;
}

/// The mover, at `end`, would be Engaged with a Model of `unit`.
pub fn engagesUnit(board: *const Board, mover: Mover, end: Point, unit: UnitId) bool {
    const there = bodyAt(mover, end);
    for (board.bodies) |body| {
        if (body.unit != unit) continue;
        if (engagement.modelsEngaged(board, there, body)) return true;
    }
    return false;
}

/// How far from touching still counts as Base-to-Base contact, in 1/100 inch: half a cell of the
/// grid the spots are judged on (R-218).
pub const contact_tolerance_hundredths = limits.grid_step_hundredths / 2;

/// Where a Model of a Charge stands against the targets, best last (R-218).
pub const ChargeTier = enum(u8) {
    /// A spot that was not judged, or that the Model may not take.
    not_judged,
    neither,
    /// Engaged with a Model of a target.
    engaged,
    /// In Base-to-Base contact with a Model of a target.
    contact,

    /// `tier` is better than `other`.
    pub fn above(tier: ChargeTier, other: ChargeTier) bool {
        return @backingInt(tier) > @backingInt(other);
    }

    pub fn best(tier: ChargeTier, other: ChargeTier) ChargeTier {
        return if (other.above(tier)) other else tier;
    }
};

/// Where a Model at `at` stands against the targets (rules 8.7.7, 12.4). Contact is a ring
/// thinner than a cell, so a Model within `contact_tolerance_hundredths` of touching counts
/// (R-218).
pub fn chargeTier(
    board: *const Board,
    mover: Mover,
    at: Point,
    targets: []const UnitId,
) ChargeTier {
    const there = bodyAt(mover, at);
    var tier: ChargeTier = .neither;
    for (board.bodies) |body| {
        if (std.mem.findScalar(UnitId, targets, body.unit) == null) continue;
        if (!engagement.modelsEngaged(board, there, body)) continue;
        tier = .engaged;
        const gap = shapes.edgeDistanceFloor(there.circle, body.circle);
        if (gap <= contact_tolerance_hundredths) return .contact;
    }
    return tier;
}

fn bodyAt(mover: Mover, end: Point) board_types.Body {
    return .{
        .unit = mover.unit,
        .owner = mover.owner,
        // Engagement does not ask which Model.
        .model = 0,
        .circle = mover.at(end),
        .size = mover.size,
        .flying = mover.flying,
        .decoy = mover.decoy,
    };
}

test "chargeTier ranks contact above Engagement Range above the rest" {
    const field: Battlefield = .{ .width = 2000, .height = 2000, .terrain = &.{} };
    const target: Circle = .{ .centre = .{ .x = 1000, .y = 1000 }, .radius = 63 };
    const bodies = [_]board_types.Body{.{
        .unit = 2,
        .owner = 1,
        .model = 0,
        .circle = target,
        .size = 1,
        .flying = false,
    }};
    const board: Board = .init(&field, 0, &bodies);
    const mover: Mover = .{ .unit = 1, .owner = 0, .radius = 63, .size = 1, .flying = false };
    const targets = [_]UnitId{2};
    // Contact is 126 away: 12 more still counts as touching, 13 more does not (R-218); 40 more is
    // within the 100 of Engagement Range; 300 more is not.
    const at = [_]i32{ 126, 138, 139, 166, 426 };
    const expected = [_]ChargeTier{ .contact, .contact, .engaged, .engaged, .neither };
    for (at, expected) |distance, tier| {
        const spot: Point = .{ .x = 1000 + distance, .y = 1000 };
        try std.testing.expectEqual(tier, chargeTier(&board, mover, spot, &targets));
    }
}
