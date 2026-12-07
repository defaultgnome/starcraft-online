//! Builds a small battlefield for a test. It holds its own arrays and the slices point into them:
//! never copy a `Scenario` once it has a piece or a model.

const std = @import("std");
const engine = @import("engine");
const geometry = engine.geometry;
const Terrain = geometry.Terrain;
const Point = geometry.Point;

const terrain_count_max = geometry.limits.terrain_count_max;
const body_count_max = geometry.limits.board_model_count_max;
const access_point_count_max = geometry.limits.access_point_count_max;

pub const Scenario = struct {
    battlefield: engine.Battlefield,
    pieces: [terrain_count_max]Terrain = undefined,
    footprints: [terrain_count_max][4]Point = undefined,
    accesses: [terrain_count_max][access_point_count_max]geometry.Segment = undefined,
    bodies: [body_count_max]geometry.Body = undefined,
    body_count: u32 = 0,

    pub fn init(width: i32, height: i32) Scenario {
        return .{ .battlefield = .{ .width = width, .height = height, .terrain = &.{} } };
    }

    pub fn rectangle(
        s: *Scenario,
        kind: Terrain.Kind,
        size: u8,
        x0: i32,
        y0: i32,
        x1: i32,
        y1: i32,
    ) engine.TerrainId {
        const id = s.battlefield.terrain.len;
        // Positive winding.
        s.footprints[id] = .{
            .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 },
            .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 },
        };
        s.pieces[id] = .{ .footprint = &s.footprints[id], .size = size, .kind = kind };
        s.battlefield.terrain = s.pieces[0 .. id + 1];
        return @intCast(id);
    }

    pub fn rectangleOn(
        s: *Scenario,
        parent: engine.TerrainId,
        kind: Terrain.Kind,
        size: u8,
        x0: i32,
        y0: i32,
        x1: i32,
        y1: i32,
    ) engine.TerrainId {
        const id = s.rectangle(kind, size, x0, y0, x1, y1);
        s.pieces[id].on = parent;
        return id;
    }

    pub fn group(s: *Scenario, id: engine.TerrainId, group_id: u16) void {
        s.pieces[id].group = group_id;
    }

    pub fn accessPoint(s: *Scenario, id: engine.TerrainId, a: Point, b: Point) void {
        const count = s.pieces[id].access_points.len;
        s.accesses[id][count] = .{ .a = a, .b = b };
        s.pieces[id].access_points = s.accesses[id][0 .. count + 1];
    }

    pub fn model(
        s: *Scenario,
        unit: engine.UnitId,
        owner: engine.PlayerId,
        x: i32,
        y: i32,
        base_mm: u8,
        size: u8,
        flying: bool,
    ) geometry.Body {
        var index: engine.ModelIndex = 0;
        for (s.bodies[0..s.body_count]) |other| {
            if (other.unit == unit) index += 1;
        }
        const radius = geometry.baseRadiusFromMillimetres(base_mm);
        const body: geometry.Body = .{
            .unit = unit,
            .owner = owner,
            .model = index,
            .circle = .{ .centre = .{ .x = x, .y = y }, .radius = radius },
            .size = size,
            .flying = flying,
        };
        s.bodies[s.body_count] = body;
        s.body_count += 1;
        return body;
    }

    /// All terrain present. Panics on a battlefield that would not load.
    pub fn board(s: *const Scenario) geometry.Board {
        s.battlefield.validate() catch |failure| std.debug.panic("scenario: {t}", .{failure});
        return .{
            .battlefield = &s.battlefield,
            .present = geometry.allPresent(s.battlefield.terrain.len),
            .bodies = s.bodies[0..s.body_count],
        };
    }
};

test "a scenario numbers pieces and models" {
    var s = Scenario.init(5400, 3600);
    const platform = s.rectangle(.platform, 3, 0, 0, 800, 800);
    const wall = s.rectangleOn(platform, .wall, 2, 100, 100, 200, 200);
    s.accessPoint(platform, .{ .x = 800, .y = 300 }, .{ .x = 800, .y = 500 });
    _ = s.model(1, 0, 900, 900, 32, 2, false);
    const second = s.model(1, 0, 1100, 900, 32, 2, false);

    const board = s.board();
    try std.testing.expectEqual(1, wall);
    try std.testing.expectEqual(platform, board.battlefield.terrain[wall].on.?);
    try std.testing.expectEqual(1, board.battlefield.terrain[platform].access_points.len);
    try std.testing.expectEqual(1, second.model);
    try std.testing.expectEqual(63, second.circle.radius);
    try std.testing.expectEqual(2, board.bodies.len);
    try std.testing.expect(board.isPresent(wall));
}
