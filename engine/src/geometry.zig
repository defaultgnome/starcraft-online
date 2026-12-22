//! Rules geometry (ARCHITECTURE §6.7, ADR-0008). Every coordinate and length is an `i32` in
//! 1/100 inch, x right and y down; no rules decision uses floats. This file only re-exports.

pub const limits = @import("geometry/limits.zig");
pub const int_math = @import("geometry/int_math.zig");
pub const shapes = @import("geometry/shapes.zig");
pub const polygon = @import("geometry/polygon.zig");
pub const directions = @import("geometry/directions.zig");
pub const terrain = @import("geometry/terrain.zig");
pub const board = @import("geometry/board.zig");
pub const elevation = @import("geometry/elevation.zig");
pub const measure = @import("geometry/measure.zig");
pub const engagement = @import("geometry/engagement.zig");
pub const coherency = @import("geometry/coherency.zig");
pub const line_of_sight = @import("geometry/line_of_sight.zig");
pub const obstacles = @import("geometry/obstacles.zig");
pub const traverse = @import("geometry/traverse.zig");
pub const paths = @import("geometry/paths.zig");
pub const reach = @import("geometry/reach.zig");
pub const grid = @import("geometry/grid.zig");
pub const charge_end = @import("geometry/charge_end.zig");
pub const contact_spots = @import("geometry/contact_spots.zig");
pub const place_followers = @import("geometry/place_followers.zig");
pub const movement_rules = @import("geometry/movement_rules.zig");

pub const coordinate_abs_max = limits.coordinate_abs_max;

pub const Point = shapes.Point;
pub const Segment = shapes.Segment;
pub const Base = shapes.Base;
pub const Circle = shapes.Circle;
pub const Facing = shapes.Facing;
pub const Box = shapes.Box;
pub const baseRadiusFromMillimetres = shapes.baseRadiusFromMillimetres;
pub const circlesOverlap = shapes.circlesOverlap;
pub const circlesWithin = shapes.circlesWithin;
pub const circleWhollyWithin = shapes.circleWhollyWithin;
pub const edgeDistanceFloor = shapes.edgeDistanceFloor;
pub const inBaseContact = shapes.inBaseContact;

pub const isConvex = polygon.isConvex;

pub const Terrain = terrain.Terrain;
pub const effectiveSize = terrain.effectiveSize;
pub const stackRoot = terrain.stackRoot;
pub const isStandable = terrain.isStandable;
pub const isImpassable = terrain.isImpassable;
pub const blocksPassage = terrain.blocksPassage;
pub const sameGroup = terrain.sameGroup;

pub const TerrainMask = board.TerrainMask;
pub const terrainBit = board.terrainBit;
pub const Viewpoint = board.Viewpoint;
pub const Body = board.Body;
pub const Board = board.Board;
pub const allPresent = board.allPresent;

pub const Elevation = elevation.Elevation;
pub const Standing = elevation.Standing;
pub const EffectiveSize = elevation.EffectiveSize;
pub const standing = elevation.standing;
pub const effectiveSizeOf = elevation.effectiveSizeOf;
pub const supports = elevation.supports;

test {
    _ = limits;
    _ = int_math;
    _ = shapes;
    _ = polygon;
    _ = directions;
    _ = terrain;
    _ = board;
    _ = elevation;
    _ = measure;
    _ = engagement;
    _ = coherency;
    _ = line_of_sight;
    _ = obstacles;
    _ = traverse;
    _ = paths;
    _ = reach;
    _ = grid;
    _ = charge_end;
    _ = contact_spots;
    _ = place_followers;
    _ = movement_rules;
}
