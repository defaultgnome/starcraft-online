//! Where each movement Action may end.

const std = @import("std");
const assert = std.debug.assert;
const ids = @import("../ids.zig");
const board_types = @import("board.zig");
const engagement = @import("engagement.zig");
const limits = @import("limits.zig");
const measure = @import("measure.zig");
const obstacle_types = @import("obstacles.zig");
const shapes = @import("shapes.zig");
const traverse = @import("traverse.zig");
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
    /// The enemy's Zone of Influence.
    deploy: measure.Zone,
};

/// Any Model of the mover's Unit may end here: the Leading Model, whose charge also needs every
/// target, and each Model set around it.
pub fn modelEndpointLegal(obstacles: *const Obstacles, rule: EndRule, end: Point) bool {
    if (!traverse.endpointFits(obstacles, end)) return false;
    const base: Circle = .{ .centre = end, .radius = obstacles.mover.radius };
    const spared: []const UnitId = switch (rule) {
        .charge => |targets| targets,
        .move, .deploy => &.{},
    };
    if (nearEnemy(obstacles, base, spared)) return false;
    return switch (rule) {
        .deploy => |zone| !measure.withinZone(zone, base),
        .move, .charge => true,
    };
}

/// The Leading Model's end of a Move or Run. R-042: Disengage asks exactly the same.
pub fn moveEndpointLegal(obstacles: *const Obstacles, end: Point) bool {
    return modelEndpointLegal(obstacles, .move, end);
}

/// Engaged with every target (R-044) and within Engagement Range of no other enemy. The path to
/// it, which the Charge Roll Distance limits (R-037), is the caller's to check.
pub fn chargeEndpointLegal(obstacles: *const Obstacles, end: Point, targets: []const UnitId) bool {
    assert(targets.len > 0);
    if (!modelEndpointLegal(obstacles, .{ .charge = targets }, end)) return false;
    for (targets) |target| {
        if (!engagesUnit(obstacles, end, target)) return false;
    }
    return true;
}

pub fn deployEndpointLegal(obstacles: *const Obstacles, end: Point, enemy_zone: measure.Zone) bool {
    return modelEndpointLegal(obstacles, .{ .deploy = enemy_zone }, end);
}

/// Ground Models keep more than 1 inch from enemy ground Models, Flying ones at least 1 inch from
/// enemy fliers; neither minds the other kind.
fn nearEnemy(obstacles: *const Obstacles, base: Circle, spared: []const UnitId) bool {
    const mover = obstacles.mover;
    for (obstacles.board.bodies) |body| {
        if (body.owner == mover.owner or body.flying != mover.flying) continue;
        if (std.mem.findScalar(UnitId, spared, body.unit) != null) continue;
        if (!mover.flying) {
            if (shapes.circlesWithin(base, body.circle, limits.engagement_range)) return true;
            continue;
        }
        const grown: Circle = .{
            .centre = base.centre,
            .radius = base.radius + limits.engagement_range,
        };
        if (shapes.circlesOverlap(grown, body.circle)) return true;
    }
    return false;
}

/// The mover, at `end`, would be Engaged with a Model of `unit`.
fn engagesUnit(obstacles: *const Obstacles, end: Point, unit: UnitId) bool {
    const mover = obstacles.mover;
    const there: board_types.Body = .{
        .unit = mover.unit,
        .owner = mover.owner,
        // Engagement does not ask which Model.
        .model = 0,
        .circle = .{ .centre = end, .radius = mover.radius },
        .size = mover.size,
        .flying = mover.flying,
    };
    for (obstacles.board.bodies) |body| {
        if (body.unit != unit) continue;
        if (engagement.modelsEngaged(obstacles.board, there, body)) return true;
    }
    return false;
}
