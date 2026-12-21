//! Previews of an ability's PLACE (X): the Leading Model is set Wholly Within X of where it
//! stands, by no path (`abilities/place.zig`).

const std = @import("std");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const followers_action = @import("../actions/followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const place_ability = @import("../abilities/place.zig");
const reader_file = @import("../abilities/reader.zig");
const surprise = @import("../abilities/terran/summoned.zig");
const tokens = @import("../abilities/tokens.zig");
const Reader = reader_file.Reader;
const Token = @import("../token.zig").Token;
const movement = @import("movement.zig");
const scene = @import("scene.zig");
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
    return engagingRule(reader, leader, to);
}

/// The end rule of a Unit that may end Engaged: with every enemy Unit it may engage.
pub fn engagingRule(
    reader: *const Reader,
    leader: *const movement.Leader,
    to: Point,
) movement.Error!movement_rules.EndRule {
    const path: command.LeaderPath = .{ .to = to };
    const spared = try place_ability.engageable(
        reader.arena,
        reader.view,
        leader.unit.owner,
        path,
    );
    return if (spared.len > 0) .{ .charge = spared } else .move;
}

/// The Unit an answer sets: the acting Unit, or for R-199 the Nova Surprise! sets.
pub fn setUnitOf(
    reader: *const Reader,
    move: movement.Move,
    way: movement.Way,
) movement.Error!ids.UnitId {
    if (way != .near_owner) return move.unit;
    return surprise.surprisedNova(reader, move.unit) orelse error.UnitCannotMove;
}

/// The Unit an answer sets, staged as Confirm stages it: without the token it is set on or by.
pub fn setLeader(
    reader: *const Reader,
    move: movement.Move,
    way: movement.Way,
) movement.Error!movement.Leader {
    const id = try setUnitOf(reader, move, way);
    const unit = try scene.deployedUnit(reader.view, id);
    if (move.leader >= unit.models.len) return error.UnknownModel;
    const without = if (tokenKindOf(way)) |kind| tokenOf(reader, move.unit, kind) else null;
    if (tokenKindOf(way) != null and without == null) return error.UnitCannotMove;
    const scratch = try movement.ownScratch(reader);
    const staged = try followers_action.stageSetIn(reader, scratch, id, move.leader, without);
    const turned = staged.turned(move.facing, &.{});
    return .ofStaged(&turned);
}

fn tokenKindOf(way: movement.Way) ?Token.Kind {
    return switch (way) {
        .at_token, .near_token => |kind| kind,
        else => null,
    };
}

/// Where the Unit's token of `kind` is, if it has one.
pub fn tokenCentre(reader: *const Reader, unit: ids.UnitId, kind: Token.Kind) ?Point {
    const held = reader.view.findToken(tokenOf(reader, unit, kind) orelse return null);
    return (held orelse return null).circle.centre;
}

/// Whether the answer sets the Leading Model on the token's centre alone: at the token, or near
/// it for a Unit of several Models (see `nearEnough`).
pub fn centreOnly(reader: *const Reader, unit: ids.UnitId, way: movement.Way) bool {
    return switch (way) {
        .at_token => true,
        .near_token => reader.unit(unit).models.len > 1,
        else => false,
    };
}

/// The id of the token of `kind` the Unit made, if it has one.
pub fn tokenOf(reader: *const Reader, unit: ids.UnitId, kind: Token.Kind) ?u16 {
    return tokens.madeBy(reader.view, kind, unit);
}

/// An answer's end: where the Unit set by `way` may put its Leading Model. `rule` is the end
/// rule.
pub fn setJudge(
    reader: *const Reader,
    leader: *const movement.Leader,
    move: movement.Move,
    way: movement.Way,
    rule: movement_rules.EndRule,
) movement.Error!movement.MoveCheck {
    // The Leading Model is set, not moved: there is no way to name.
    const waypoints = move.waypoints orelse &.{};
    const points = try reader.arena.dupe(Point, &.{ leader.start, move.to });
    const length = geometry.int_math.lengthFloor(leader.start, move.to);
    const near = waypoints.len == 0 and try nearEnough(reader, leader, move, way, rule);
    const legal = near and movement_rules.modelEndpointLegal(&leader.obstacles, rule, move.to);
    const problem: ?movement.MoveCheck.Problem = if (waypoints.len > 0)
        .end_illegal
    else if (!near)
        .too_far
    else if (!legal)
        .end_illegal
    else
        null;
    return .{ .problem = problem, .path = points, .length = length };
}

/// Where the token or Unit the answer sets it by allows the Leading Model to be.
fn nearEnough(
    reader: *const Reader,
    leader: *const movement.Leader,
    move: movement.Move,
    way: movement.Way,
    rule: movement_rules.EndRule,
) movement.Error!bool {
    const circle = leader.obstacles.mover.at(move.to);
    const distance = limits.coherency_distance;
    switch (way) {
        .at_token => |kind| {
            const held = reader.view.findToken(tokenOf(reader, move.unit, kind).?).?;
            return std.meta.eql(move.to, held.circle.centre);
        },
        .near_token => |kind| {
            const held = reader.view.findToken(tokenOf(reader, move.unit, kind).?).?;
            // ponytail: the Followers' spots are set around the Leading Model, but the engine
            // measures their Coherency from the token, so off the centre they could be refused.
            // Only the centre is shown for a Unit of several Models; the engine allows hand-set
            // Followers elsewhere.
            if (centreOnly(reader, move.unit, way)) {
                return std.meta.eql(move.to, held.circle.centre);
            }
            const links = try followers_action.linkObstacles(
                reader.arena,
                &leader.obstacles,
                rule,
                &.{ leader.start, move.to },
            );
            const circles = [_]geometry.Circle{ circle, held.circle };
            return geometry.coherency.modelsInCoherency(&links, &circles, 1).isSet(0);
        },
        .near_owner => {
            const beside = reader.view.findUnit(move.unit).?;
            for (beside.models) |model| {
                if (geometry.circlesWithin(circle, reader_file.circleOf(model), distance)) {
                    return true;
                }
            }
            return false;
        },
        else => unreachable,
    }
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
    const mover = leader.obstacles.mover;
    const from = mover.at(leader.start);
    const to = mover.at(move.to);
    const reach = std.math.clamp(placing.distance, 0, limits.distance_query_max);
    const problem: ?movement.MoveCheck.Problem = if (!geometry.circleWhollyWithin(to, from, reach))
        .too_far
    else if (!movement_rules.modelEndpointLegal(&leader.obstacles, rule, move.to))
        .end_illegal
    else
        null;
    return .{ .problem = problem, .path = points, .length = length };
}
