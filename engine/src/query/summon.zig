//! Previews of an ability's SUMMON: where the new Unit's one Model may be set, in Base contact
//! with a Model of the acting Unit (`abilities/summon.zig`).

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const base_size = @import("../base_size.zig");
const content = @import("../content.zig");
const followers_action = @import("../actions/followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const movement_action = @import("../actions/movement.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const summon = @import("../abilities/summon.zig");
const movement = @import("movement.zig");
const scene = @import("scene.zig");
const Model = @import("../unit.zig").Model;
const movement_rules = geometry.movement_rules;
const Point = geometry.Point;

/// The Base of the Unit `ability` summons by its path, or null.
pub fn baseOf(reader: *const Reader, ability: data.AbilityId) ?geometry.Base {
    const profile = switch (reader.lookup(ability).path_rule) {
        .summon => |profile| profile,
        .move, .place, .morph, .none => return null,
    };
    return base_size.baseOf(content.unitProfile(reader.view.rules_version, profile));
}

/// The acting Unit, with the obstacles of the Unit of `profile` it would summon.
pub fn leader(
    reader: *const Reader,
    board: *const geometry.Board,
    parent: ids.UnitId,
    profile: data.UnitProfileId,
) movement.Error!movement.Leader {
    const view = reader.view;
    const acting = try scene.deployedUnit(view, parent);
    const start = acting.models[0].position;
    var made = summon.newUnit(view, acting.owner, profile, 1, parent);
    const base = base_size.baseOf(content.unitProfile(view.rules_version, profile));
    made.models = try reader.arena.dupe(Model, &.{.{
        .position = start,
        .base = base,
        .damage = 0,
    }});
    const body = scene.bodyOf(view.rules_version, &made, 0);
    const mover = scene.moverOf(body, followers_action.setRules(reader, parent));
    return .{
        .unit = acting,
        .view = view,
        .start = start,
        .obstacles = try .build(reader.arena, board, mover, &.{}),
    };
}

pub fn judge(
    arena: Allocator,
    at: *const movement.Leader,
    move: movement.Move,
) Allocator.Error!movement.MoveCheck {
    const zones = try movement_action.enemyZones(arena, at.view, at.unit.owner);
    const legal = if (zones) |found| allowed(at, found, move.to) else false;
    return .{
        .problem = if (legal) null else .end_illegal,
        .path = try arena.dupe(Point, &.{ at.start, move.to }),
        .length = geometry.int_math.lengthFloor(at.start, move.to),
    };
}

/// How far from a Model of the acting Unit the new Model's centre can be and still touch it.
pub fn spanOf(at: *const movement.Leader) i32 {
    const own = at.unit.models[0];
    return own.base.reach() + at.obstacles.mover.reach() + geometry.limits.base_contact_gap_max;
}

/// Every point, to 1/100 inch, the new Model may be set on.
// ponytail: scans the box round each Model: 2.7 ms a snap for Nova and her Decoy (engine.wasm,
// ReleaseSmall). Keep the answer if a Unit of many Models ever summons by path.
pub fn legalEnds(arena: Allocator, at: *const movement.Leader) Allocator.Error![]const Point {
    var found: std.ArrayList(Point) = .empty;
    const zones = try movement_action.enemyZones(arena, at.view, at.unit.owner) orelse
        return found.items;
    const span = spanOf(at);
    for (at.unit.models) |model| {
        var y = model.position.y - span;
        while (y <= model.position.y + span) : (y += 1) {
            var x = model.position.x - span;
            while (x <= model.position.x + span) : (x += 1) {
                const to: Point = .{ .x = x, .y = y };
                if (allowed(at, zones, to)) try found.append(arena, to);
            }
        }
    }
    return found.items;
}

/// The legal end nearest `to`.
pub fn nearest(arena: Allocator, at: *const movement.Leader, to: Point) Allocator.Error!?Point {
    var best: ?Point = null;
    var away: i64 = std.math.maxInt(i64);
    for (try legalEnds(arena, at)) |end| {
        const distance = geometry.int_math.distanceSquared(to, end);
        if (distance >= away) continue;
        away = distance;
        best = end;
    }
    return best;
}

/// What `summon.summon` asks of the Leading Model's end.
fn allowed(
    at: *const movement.Leader,
    zones: []const geometry.measure.Zone,
    to: Point,
) bool {
    if (!scene.onBattlefield(at.obstacles.board.battlefield, to)) return false;
    if (!summon.touchesAny(at.unit, at.obstacles.mover.at(to))) return false;
    return movement_rules.modelEndpointLegal(&at.obstacles, .{ .deploy = zones }, to);
}
