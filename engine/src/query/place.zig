//! Previews of an ability's PLACE (X): the Leading Model is set Wholly Within X of where it
//! stands, by no path (`abilities/place.zig`).

const std = @import("std");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const geometry = @import("../geometry.zig");
const place_ability = @import("../abilities/place.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const movement = @import("movement.zig");
const limits = geometry.limits;
const movement_rules = geometry.movement_rules;
const Point = geometry.Point;

pub const Placing = @FieldType(abilities.Ability.PathRule, "place");

/// Part 11: only in the Assault Phase may a PLACE engage, as `place` has it.
pub fn endRule(
    reader: *const Reader,
    leader: *const movement.Leader,
    to: Point,
    rule: place_ability.Rule,
) movement.Error!movement_rules.EndRule {
    if (reader.view.phase != .assault or rule.keeps_out_of_engagement) return .move;
    const path: command.LeaderPath = .{ .to = to };
    const spared = try place_ability.engageable(
        reader.arena,
        reader.view,
        leader.unit.owner,
        path,
    );
    return if (spared.len > 0) .{ .charge = spared } else .move;
}

/// `rule` is `endRule` of the PLACE.
pub fn judge(
    reader: *const Reader,
    leader: *const movement.Leader,
    move: movement.Move,
    placing: Placing,
    rule: movement_rules.EndRule,
) movement.Error!movement.MoveCheck {
    // The Leading Model is set, not moved: there is no way to name.
    const waypoints = move.waypoints orelse &.{};
    if (waypoints.len > 0) return .{ .problem = .end_illegal, .path = &.{}, .length = 0 };
    const points = try reader.arena.dupe(Point, &.{ leader.start, move.to });
    const length = geometry.int_math.lengthFloor(leader.start, move.to);
    const radius = leader.obstacles.mover.radius;
    const from: geometry.Circle = .{ .centre = leader.start, .radius = radius };
    const to: geometry.Circle = .{ .centre = move.to, .radius = radius };
    const reach = std.math.clamp(placing.distance, 0, limits.distance_query_max);
    const problem: ?movement.MoveCheck.Problem = if (!geometry.circleWhollyWithin(to, from, reach))
        .too_far
    else if (!movement_rules.modelEndpointLegal(&leader.obstacles, rule, move.to))
        .end_illegal
    else
        null;
    return .{ .problem = problem, .path = points, .length = length };
}
