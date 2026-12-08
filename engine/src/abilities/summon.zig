//! Summoned Units (9.1.9): those SUMMON brings in beside a parent, and those a card's text sets
//! (R-127). Neither comes from Reserves nor is a Deploy: the Unit is new to the game, under an id
//! no Unit has had, and starts with an Activation Marker for the Phase.
//!
//! `Unit.summoned_by` names the parent of a SUMMON; a Unit set by its own text names itself, as
//! it has no parent to activate after. A Unit MORPH makes is new too, but no Summoned Unit
//! (`Unit.morphed`).

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const command = @import("../command.zig");
const content = @import("../content.zig");
const followers = @import("../actions/followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const lists = @import("../lists.zig");
const movement = @import("../actions/movement.zig");
const reader_file = @import("reader.zig");
const supply = @import("../rules/supply.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = reader_file.Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Unit = @import("../unit.zig").Unit;
const limits = geometry.limits;
const movement_rules = geometry.movement_rules;
const Circle = geometry.Circle;
const Point = geometry.Point;

/// Soft limit: Units in a game, Reserves and Destroyed Units included, the most `apply` takes.
/// Destroyed Units stay, so SUMMONs can reach it; one past it is refused (`board_full`).
const unit_count_max = limits.board_model_count_max;

/// What a card's text changes about setting a Unit. A field added here needs a default.
pub const Rule = struct {
    /// "More than X away from any Enemy model", for every Model, in 1/100 inch; 0 adds nothing
    /// to the Engagement Range every Summoned Unit keeps out of.
    enemy_distance_more_than: i32 = 0,
};

/// Where a new Unit may be set besides on an open spot.
pub const Keeps = enum {
    /// Out of the enemy's Zones of Influence and Engagement Range (SUMMON, 8.3.3).
    out_of_zones,
    /// Out of Engagement Range only, which is 1" (MORPH).
    out_of_engagement,
};

/// SUMMON: the Leading Model in Base-to-Base contact with a Model of `parent`, the others In
/// Coherency. A refused SUMMON emits nothing and refuses the whole command (`Ctx.rejected`).
pub fn summon(
    ctx: *Ctx,
    profile: data.UnitProfileId,
    parent: ids.UnitId,
    at: command.LeaderPath,
) Exec.Error!?Rejection {
    const view = ctx.exec.view();
    const found = view.findUnit(parent) orelse return refuse(ctx, .unit_not_found);
    if (!found.onBattlefield()) return refuse(ctx, .unit_in_reserves);
    const card = content.unitProfile(view.rules_version, profile);
    const unit = newUnit(view, found.owner, profile, card.composition[0].models, parent);
    if (contactProblem(ctx.exec, unit, found, at)) |why| return refuse(ctx, why);
    return bringIn(ctx, unit, at, .out_of_zones);
}

/// R-127: a Summoned Unit of the using player set where its card's text says, with no parent to
/// activate after.
pub fn setUnit(
    ctx: *Ctx,
    profile: data.UnitProfileId,
    at: command.LeaderPath,
    rule: Rule,
) Exec.Error!?Rejection {
    const view = ctx.exec.view();
    const card = content.unitProfile(view.rules_version, profile);
    const unit = newUnit(view, ctx.player, profile, card.composition[0].models, null);
    // Where the Models other than the Leading Model end is known once they are set.
    const before = ctx.exec.state.*;
    const event_count = ctx.exec.events.items.len;
    if (try bringIn(ctx, unit, at, .out_of_zones)) |why| return why;
    if (enemyWithin(ctx.exec.view(), unit.id, rule.enemy_distance_more_than)) {
        ctx.exec.state.* = before;
        ctx.exec.events.shrinkRetainingCapacity(event_count);
        return refuse(ctx, .end_illegal);
    }
    return null;
}

/// "Remove this Unit at the End of the Round": it leaves play, Destroyed by nothing, and no one
/// scores for it.
pub fn removeUnit(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
    const found = ctx.exec.view().findUnit(unit) orelse return;
    assert(found.summoned_by != null);
    try ctx.exec.emit(.{ .unit_removed = .{ .unit = unit } });
}

/// Why the Leading Model of the new `unit` cannot be set at `at.to` in Base-to-Base contact with
/// a Model of `beside`, or null. The point comes from the client: it is checked before anything
/// is measured to it.
pub fn contactProblem(
    exec: *const Exec,
    unit: Unit,
    beside: *const Unit,
    at: command.LeaderPath,
) ?Rejection {
    const path: command.Command.UnitPath = .{ .unit = unit.id, .leader = at.leader, .to = at.to };
    if (movement.pointsProblem(exec, path)) |why| return why;
    const card = content.unitProfile(exec.view().rules_version, unit.profile);
    const leader: Circle = .{ .centre = at.to, .radius = radiusOf(card) };
    return if (touchesAny(beside, leader)) null else .end_illegal;
}

/// The Unit a SUMMON set this one beside; null for any other Unit.
pub fn parentOf(unit: *const Unit) ?ids.UnitId {
    const by = unit.summoned_by orelse return null;
    return if (by == unit.id) null else by;
}

/// A Unit no Unit has been before, with no Models yet: under Closed Lists every viewer has seen
/// every id below `unit_id_next`, and a redacted view may lack the highest.
pub fn newUnit(
    view: *const GameView,
    owner: ids.PlayerId,
    profile: data.UnitProfileId,
    model_count: u8,
    parent: ?ids.UnitId,
) Unit {
    const highest: ids.UnitId = if (view.units.len > 0) view.units[view.units.len - 1].id else 0;
    assert(highest < std.math.maxInt(ids.UnitId));
    const id = @max(view.unit_id_next, highest + 1);
    return .{
        .id = id,
        .owner = owner,
        .profile = profile,
        .deployed = false,
        .models = &.{},
        .model_count_starting = model_count,
        .summoned_by = parent orelse id,
    };
}

/// Sets `unit` on the battlefield with an Activation Marker for the Phase: its Leading Model at
/// `path.to`, the others around it. A refusal emits nothing.
pub fn bringIn(
    ctx: *Ctx,
    unit: Unit,
    path: command.LeaderPath,
    keeps: Keeps,
) Exec.Error!?Rejection {
    const exec = ctx.exec;
    if (problem(exec, unit, path)) |why| return refuse(ctx, why);
    const rule: movement_rules.EndRule = switch (keeps) {
        .out_of_zones => .{
            .deploy = try movement.enemyZones(exec, unit.owner) orelse
                return refuse(ctx, .not_eligible_now),
        },
        .out_of_engagement => .move,
    };
    const staged = try followers.stageNew(exec, unit, path.leader, path.to);
    if (!movement_rules.modelEndpointLegal(&staged.obstacles, rule, path.to)) {
        const fits = movement_rules.moveEndpointLegal(&staged.obstacles, path.to);
        const in_zone = keeps == .out_of_zones and fits;
        return refuse(ctx, if (in_zone) .in_zone_of_influence else .end_illegal);
    }
    const line = try exec.arena.dupe(Point, &.{ path.to, path.to });
    const outcome = try followers.placeAll(exec, &staged, .{
        .path = line,
        .rule = rule,
        .manual = path.followers,
    });
    if (outcome == .rejected) return refuse(ctx, outcome.rejected);
    assert(exec.view().findUnit(unit.id).?.onBattlefield());
    // R-161: no Deploy, so no Reaction to one is asked for.
    try exec.emit(.{ .activation_marked = .{ .unit = unit.id, .phase = exec.view().phase } });
    return null;
}

pub fn radiusOf(card: *const data.UnitProfile) i32 {
    return geometry.baseRadiusFromMillimetres(card.base_diameter_mm);
}

/// Whether `circle` is in Base-to-Base contact with a Model of `unit`.
pub fn touchesAny(unit: *const Unit, circle: Circle) bool {
    for (unit.models) |model| {
        if (geometry.inBaseContact(circle, reader_file.circleOf(model))) return true;
    }
    return false;
}

/// Whether `circle` is within `distance` of a Model of any Enemy Unit of `owner`, Flying or
/// not. The centre must already be known to be on the battlefield.
pub fn enemyNear(view: *const GameView, owner: ids.PlayerId, circle: Circle, distance: i32) bool {
    for (view.units) |other| {
        if (other.owner == owner or !other.onBattlefield()) continue;
        for (other.models) |enemy| {
            if (geometry.circlesWithin(circle, reader_file.circleOf(enemy), distance)) return true;
        }
    }
    return false;
}

/// What the command and the game must allow before the board is looked at.
fn problem(exec: *const Exec, unit: Unit, path: command.LeaderPath) ?Rejection {
    const view = exec.view();
    // Set, not moved: there is no way to name.
    if (path.waypoints.len > 0) return .end_illegal;
    if (path.leader >= unit.model_count_starting) return .end_illegal;
    if (view.units.len >= unit_count_max) return .board_full;
    if (!boardHasRoom(view, unit.model_count_starting)) return .board_full;
    // Supply is read from the cards alone; nothing is allocated.
    const reader: Reader = .{ .view = view, .arena = .failing };
    if (supply.availableSupply(&reader, unit.owner)) |available| {
        const card = content.unitProfile(view.rules_version, unit.profile);
        if (lists.bracketSupply(card, unit.model_count_starting) > available) {
            return .not_enough_supply;
        }
    }
    return movement.pointsProblem(exec, .{ .unit = unit.id, .leader = path.leader, .to = path.to });
}

/// Soft limit: a player's SUMMONs can fill the board; one past it is refused.
fn boardHasRoom(view: *const GameView, model_count: u8) bool {
    if (model_count > limits.unit_model_count_max) return false;
    var on_board: usize = model_count;
    for (view.units) |held| {
        if (held.onBattlefield()) on_board += held.models.len;
    }
    return on_board <= limits.board_model_count_max;
}

/// Whether a Model of the Unit is within `distance` of an Enemy Model.
fn enemyWithin(view: *const GameView, id: ids.UnitId, distance: i32) bool {
    if (distance <= 0) return false;
    const reach = @min(distance, limits.distance_query_max);
    const unit = view.findUnit(id).?;
    for (unit.models) |model| {
        if (enemyNear(view, unit.owner, reader_file.circleOf(model), reach)) return true;
    }
    return false;
}

fn refuse(ctx: *Ctx, why: Rejection) ?Rejection {
    ctx.rejected = why;
    return why;
}

test "a Summoned Unit removed at the End of the Round leaves its id unused for good" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{
            .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
        },
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    var ctx: Ctx = .{
        .exec = &exec,
        .reader = .{ .view = exec.view(), .arena = exec.arena },
        .player = 0,
        .ability = .holo_decoy,
        .resolving_floor = 0,
    };
    var decoy = newUnit(exec.view(), 0, .marine, 1, 1);
    try std.testing.expectEqual(2, decoy.id);
    decoy.deployed = true;
    decoy.models = &.{.{ .position = .{ .x = 900, .y = 900 }, .base = .{ .circle = .{
        .radius = 63,
    } }, .damage = 0 }};
    try exec.emit(.{ .unit_deployed = decoy });
    try removeUnit(&ctx, decoy.id);
    try std.testing.expectEqual(null, exec.view().findUnit(decoy.id));
    try std.testing.expectEqual(0, exec.view().players[1].victory_points);
    try std.testing.expectEqual(0, exec.view().players[0].supply_lost_round);
    // Unit 1 is now the highest left, yet the next id is past the removed one.
    try std.testing.expectEqual(3, newUnit(exec.view(), 0, .marine, 1, null).id);
}
