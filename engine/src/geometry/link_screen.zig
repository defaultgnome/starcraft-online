//! A quick refusal of Coherency Links: the walls and Models near the Leading Model, which cut off
//! most of the spots that cannot be linked. It only refuses what `traverse.linkClear` refuses, so
//! searching a whole battlefield costs less and answers the same.

const std = @import("std");
const Allocator = std.mem.Allocator;
const TerrainId = @import("../ids.zig").TerrainId;
const board_types = @import("board.zig");
const int_math = @import("int_math.zig");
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
            if (int_math.pointSegmentCloser(model.centre, link, model.radius)) return true;
        }
        return false;
    }
};
