//! A quick refusal of Coherency Links: the walls and Models near the Leading Model, which cut off
//! most of the spots that cannot be linked. It only refuses what `traverse.linkClear` refuses, so
//! searching a whole battlefield costs less and answers the same.

const std = @import("std");
const Allocator = std.mem.Allocator;
const TerrainId = @import("../ids.zig").TerrainId;
const board_types = @import("board.zig");
const obstacle_types = @import("obstacles.zig");
const polygon = @import("polygon.zig");
const shapes = @import("shapes.zig");
const terrain_rules = @import("terrain.zig");
const Point = shapes.Point;

pub const LinkScreen = struct {
    walls: []const []const Point,
    models: []const shapes.Circle,

    /// `links` are the obstacles the links are traced against.
    pub fn build(
        arena: Allocator,
        links: *const obstacle_types.Obstacles,
        leader: Point,
    ) Allocator.Error!LinkScreen {
        var walls: std.ArrayList([]const Point) = .empty;
        var models: std.ArrayList(shapes.Circle) = .empty;
        // A Flying Unit's links are never blocked.
        if (links.mover.flying) return .{ .walls = walls.items, .models = models.items };
        const distance = links.mover.coherency_distance;
        const around: shapes.Circle = .{ .centre = leader, .radius = distance };
        for (links.board.battlefield.terrain, 0..) |piece, index| {
            const id: TerrainId = @intCast(index);
            if (piece.kind != .wall or !terrain_rules.blocksPassage(piece)) continue;
            if (!links.board.isPresent(id)) continue;
            if (links.passable & (@as(board_types.TerrainMask, 1) << @intCast(id)) != 0) continue;
            if (!polygon.circleOverlaps(piece.footprint, around)) continue;
            try walls.append(arena, piece.footprint);
        }
        for (links.models) |model| {
            if (shapes.circlesOverlap(around, model)) try models.append(arena, model);
        }
        return .{ .walls = walls.items, .models = models.items };
    }

    pub fn blocks(screen: *const LinkScreen, a: Point, b: Point) bool {
        const link: shapes.Segment = .{ .a = a, .b = b };
        for (screen.walls) |footprint| {
            if (polygon.segmentTouches(footprint, link)) return true;
        }
        for (screen.models) |model| {
            if (shapes.legNearBase(link, model, 0)) return true;
        }
        return false;
    }
};

test "a link through the long end of an oval base is blocked" {
    const oval: shapes.Circle = .{
        .centre = .{ .x = 0, .y = 0 },
        .radius = 40,
        .half_spine = 100,
        .facing = 0,
    };
    const round: shapes.Circle = .{ .centre = .{ .x = 0, .y = 0 }, .radius = 40 };
    const link: shapes.Segment = .{ .a = .{ .x = 130, .y = -200 }, .b = .{ .x = 130, .y = 200 } };
    const shapes_in = [_]shapes.Circle{oval};
    const screen: LinkScreen = .{ .walls = &.{}, .models = &shapes_in };
    try std.testing.expect(screen.blocks(link.a, link.b));
    const round_in = [_]shapes.Circle{round};
    const round_screen: LinkScreen = .{ .walls = &.{}, .models = &round_in };
    try std.testing.expect(!round_screen.blocks(link.a, link.b));
}
