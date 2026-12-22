//! Setting a Unit somewhere without a path: PLACE (X), and being set at a token (R-106). Neither
//! is a move: Gap Clearance and access points do not apply, nothing in between is crossed or
//! crushed, and BURROWED stays. A carried Artefact is dropped first (R-110).

const std = @import("std");
const assert = std.debug.assert;
const Battlefield = @import("../battlefield.zig").Battlefield;
const command = @import("../command.zig");
const followers = @import("../actions/followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const move_directly = @import("move_directly.zig");
const movement = @import("../actions/movement.zig");
const notify = @import("notify.zig");
const reader_file = @import("reader.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Rejection = @import("../rejection.zig").Rejection;
const Unit = @import("../unit.zig").Unit;
const movement_rules = geometry.movement_rules;
const Point = geometry.Point;

/// What a card's text changes about an ordinary PLACE. A field added here needs a default.
pub const Rule = struct {
    /// "Cannot be set up Within the Engagement Range of any Enemy Unit", even in Assault.
    keeps_out_of_engagement: bool = false,
};

/// The Leading Model is set Wholly Within `distance` (1/100 inch) of where it stands, and the
/// others around it. A refused PLACE emits nothing and refuses the whole command (`rejected`).
pub fn place(
    ctx: *Ctx,
    unit: ids.UnitId,
    path: command.LeaderPath,
    distance: i32,
    rule: Rule,
) Ctx.Error!void {
    if (problem(ctx.exec, unit, path)) |why| return ctx.refuse(why);
    if (fetid(ctx, unit)) return ctx.refuse(.not_eligible_now);
    const found = ctx.exec.view().findUnit(unit).?;
    assert(found.onBattlefield());
    assert(path.leader < found.models.len);
    const leading = found.models[path.leader];
    const from = reader_file.circleOf(leading);
    const to = leading.base.at(path.to, path.facing orelse leading.facing);
    const reach = std.math.clamp(distance, 0, geometry.limits.distance_query_max);
    if (!geometry.circleWhollyWithin(to, from, reach)) return ctx.refuse(.target_out_of_range);
    if (path.towards) |enemy| {
        if (towardsRefusal(&ctx.reader, unit, from.centre, to.centre, enemy)) |why| {
            return ctx.refuse(why);
        }
    }
    // Part 11: only in the Assault Phase may a PLACE engage.
    const may_engage = ctx.exec.view().phase == .assault and !rule.keeps_out_of_engagement;
    const spared: []const ids.UnitId = if (may_engage)
        try engageable(ctx.exec.arena, ctx.exec.view(), found.owner, path)
    else
        &.{};
    const staged = try followers.stageSet(ctx.exec, unit, path.leader, null);
    if (try setDown(ctx.exec, &staged, path, spared, null)) |why| return ctx.refuse(why);
    // A Model with no position may have been the last.
    if (!ctx.exec.view().findUnit(unit).?.onBattlefield()) return;
    if (path.towards) |enemy| try blinkedTowards(ctx, unit, enemy);
    try notify.fireFrom(ctx, .{ .place_resolved = .{ .unit = unit } });
    return;
}

/// Bloodshard Blink: R-216, the PLACE ends on the line from the Leading Model to the nearest Model
/// of the Enemy Unit, at any distance up to X.
fn towardsRefusal(
    reader: *const reader_file.Reader,
    unit: ids.UnitId,
    from: Point,
    to: Point,
    enemy: ids.UnitId,
) ?Rejection {
    if (!reader.printsAbility(unit, .bloodshard_blink)) return .not_eligible_now;
    const found = reader.view.findUnit(enemy) orelse return .target_illegal;
    if (!reader.isEnemy(unit, enemy) or !found.onBattlefield()) return .target_illegal;
    const aim = move_directly.extremeModel(found, from, .towards);
    const reach = geometry.limits.grid_step_hundredths;
    const on_line = geometry.int_math.pointSegmentWithin(to, .{ .a = from, .b = aim }, reach);
    return if (on_line) null else .end_illegal;
}

/// Until the End of the Round the Unit's weapons gain BUFF RoA (1) against `enemy`, though it need
/// not be Visible (R-215); `Bloodshard Blink` answers the weapon Question from this Effect.
fn blinkedTowards(ctx: *Ctx, unit: ids.UnitId, enemy: ids.UnitId) Ctx.Error!void {
    try ctx.addEffect(unit, .{
        .source = .bloodshard_blink,
        .kind = .{ .ability_defined = .{ enemy, 0 } },
    });
}

/// R-106: the first Model's centre goes on the token's, the others around it, Engagement Range
/// allowed (FAQ). The token is removed. It is not a PLACE.
pub fn setAtToken(ctx: *Ctx, unit: ids.UnitId, token: u16) Ctx.Error!void {
    return setAtTokenAs(ctx, unit, token, null);
}

/// `setAtToken` with the Models where `named` has them: its Leading Model goes on the token, so
/// `to` is the token's centre.
pub fn setAtTokenAs(
    ctx: *Ctx,
    unit: ids.UnitId,
    token: u16,
    named: ?command.LeaderPath,
) Ctx.Error!void {
    const at = ctx.exec.view().findToken(token) orelse return ctx.refuse(.target_illegal);
    const centre = at.circle.centre;
    const path: command.LeaderPath = named orelse .{ .to = centre };
    if (path.to.x != centre.x or path.to.y != centre.y) return ctx.refuse(.end_illegal);
    if (problem(ctx.exec, unit, path)) |why| return ctx.refuse(why);
    if (fetid(ctx, unit)) return ctx.refuse(.not_eligible_now);
    const owner = ctx.exec.view().findUnit(unit).?.owner;
    const spared = try engageable(ctx.exec.arena, ctx.exec.view(), owner, path);
    const staged = try followers.stageSet(ctx.exec, unit, path.leader, token);
    if (try setDown(ctx.exec, &staged, path, spared, null)) |why| return ctx.refuse(why);
    try ctx.removeToken(token);
    for (ctx.exec.view().tokens) |held| assert(held.id != token);
    return;
}

/// The Models are set where `named` has them, every Model Wholly Within Coherency distance of the
/// token and linked to it, as if it were the Leading Model; the token is removed. Naming nothing
/// sets the first Model on the token. Engagement Range allowed, as R-106.
pub fn setNearToken(
    ctx: *Ctx,
    unit: ids.UnitId,
    token: u16,
    named: ?command.LeaderPath,
) Ctx.Error!void {
    const held = for (ctx.exec.view().tokens) |one| {
        if (one.id == token) break one;
    } else return ctx.refuse(.target_illegal);
    const path: command.LeaderPath = named orelse .{ .to = held.circle.centre };
    if (problem(ctx.exec, unit, path)) |why| return ctx.refuse(why);
    if (fetid(ctx, unit)) return ctx.refuse(.not_eligible_now);
    const found = ctx.exec.view().findUnit(unit).?;
    // Followers left to the engine are set around the Leading Model, so it must stand on the
    // token for the token to be that Model's place.
    const rooted = path.followers.len != 0 or found.models.len == 1;
    if (!rooted and !std.meta.eql(path.to, held.circle.centre)) return ctx.refuse(.end_illegal);
    const spared = try engageable(ctx.exec.arena, ctx.exec.view(), found.owner, path);
    const staged = try followers.stageSet(ctx.exec, unit, path.leader, token);
    const root: ?geometry.Circle = if (rooted) held.circle else null;
    if (try setDown(ctx.exec, &staged, path, spared, root)) |why| return ctx.refuse(why);
    try ctx.removeToken(token);
}

/// R-199: the Leading Model goes Within Coherency distance of a Model of `with`, the others around
/// it. No Engagement Range is allowed: it is not the Assault Phase. It is not a PLACE.
pub fn setInCoherency(
    ctx: *Ctx,
    unit: ids.UnitId,
    path: command.LeaderPath,
    with: ids.UnitId,
) Ctx.Error!void {
    if (problem(ctx.exec, unit, path)) |why| return ctx.refuse(why);
    if (fetid(ctx, unit)) return ctx.refuse(.not_eligible_now);
    const found = ctx.exec.view().findUnit(unit).?;
    // The Decoy may have gone since Surprise! was asked.
    const beside = ctx.exec.view().findUnit(with) orelse return;
    if (!beside.onBattlefield()) return;
    const leader = found.models[path.leader];
    const to = leader.base.at(path.to, path.facing orelse leader.facing);
    const near = for (beside.models) |model| {
        const there = reader_file.circleOf(model);
        if (geometry.circlesWithin(to, there, geometry.limits.coherency_distance)) break true;
    } else false;
    if (!near) return ctx.refuse(.target_out_of_range);
    const staged = try followers.stageSet(ctx.exec, unit, path.leader, null);
    if (try setDown(ctx.exec, &staged, path, &.{}, null)) |why| return ctx.refuse(why);
}

/// Fetid Touch: a Unit with INFESTATION "cannot resolve the PLACE and set effects".
fn fetid(ctx: *Ctx, unit: ids.UnitId) bool {
    return ctx.reader.virusBars(unit, .fetid_touch);
}

/// What the command's points must be before the geometry looks at them.
fn problem(exec: *const Exec, unit: ids.UnitId, path: command.LeaderPath) ?Rejection {
    const found = exec.view().findUnit(unit) orelse return .unit_not_found;
    if (!found.onBattlefield()) return .unit_in_reserves;
    if (path.leader >= found.models.len) return .end_illegal;
    // The Leading Model is set, not moved: there is no way to name.
    if (path.waypoints.len > 0) return .end_illegal;
    return movement.pointsProblem(exec, .{
        .unit = unit,
        .leader = path.leader,
        .to = path.to,
        .followers = path.followers,
        .follower_facings = path.follower_facings,
    });
}

/// The enemy Units a Model may be set within Engagement Range of: with Followers named, those
/// near a named position, so that no Coherency Link crosses any other.
pub fn engageable(
    arena: std.mem.Allocator,
    view: *const GameView,
    owner: ids.PlayerId,
    path: command.LeaderPath,
) std.mem.Allocator.Error![]const ids.UnitId {
    var found: std.ArrayList(ids.UnitId) = .empty;
    for (view.units) |*other| {
        if (other.owner == owner or !other.onBattlefield()) continue;
        if (path.followers.len > 0 and !nearNamed(&view.map, other, path)) continue;
        try found.append(arena, other.id);
    }
    return found.items;
}

fn nearNamed(
    map: *const Battlefield,
    enemy: *const Unit,
    path: command.LeaderPath,
) bool {
    // No Base is wider than this, so every enemy a Model there could engage is found.
    const reach = geometry.limits.engagement_range + geometry.limits.base_radius_max;
    for (enemy.models) |model| {
        const circle = reader_file.circleOf(model);
        if (nearPoint(circle, path.to, reach)) return true;
        for (path.followers) |point| {
            // `placeAll` refuses a Follower off the battlefield.
            if (point.x < 0 or point.x > map.width) continue;
            if (point.y < 0 or point.y > map.height) continue;
            if (nearPoint(circle, point, reach)) return true;
        }
    }
    return false;
}

fn nearPoint(circle: geometry.Circle, point: Point, reach: i32) bool {
    return geometry.circlesWithin(circle, .{ .centre = point, .radius = 0 }, reach);
}

fn setDown(
    exec: *Exec,
    staged: *const followers.Staged,
    path: command.LeaderPath,
    spared: []const ids.UnitId,
    // Coherency is measured from this circle (a token) instead of the Leading Model.
    root: ?geometry.Circle,
) Exec.Error!?Rejection {
    assert(staged.set_directly);
    assert(path.waypoints.len == 0);
    const turned = staged.turned(path.facing, path.follower_facings);
    const rule: movement_rules.EndRule = if (spared.len > 0) .{ .charge = spared } else .move;
    if (!movement_rules.modelEndpointLegal(&turned.obstacles, rule, path.to)) return .end_illegal;
    const line = try exec.arena.dupe(Point, &.{ staged.start(), path.to });
    const outcome = try followers.placeAll(exec, &turned, .{
        .path = line,
        .rule = rule,
        .manual = path.followers,
        .coherent_with = root,
    });
    return switch (outcome) {
        .placed => null,
        .rejected => |why| why,
    };
}
