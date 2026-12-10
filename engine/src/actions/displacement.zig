//! DISPLACEMENT (R-182, R-183, R-198): a Leading Model that ends a move on a token or a Model
//! with it pushes that off, to the spot in Base contact with the Leading Model nearest where it
//! lay.

const std = @import("std");
const ids = @import("../ids.zig");
const followers = @import("followers.zig");
const movement_rules = geometry.movement_rules;
const tokens = @import("../abilities/tokens.zig");
const geometry = @import("../geometry.zig");
const scene = @import("../query/scene.zig");
const Exec = @import("../exec.zig").Exec;
const token_file = @import("../token.zig");
const Token = token_file.Token;
const log = std.log.scoped(.actions);

/// How far past contact a token is looked for a room, in 1/100 inch, before it is left be.
const reach_max: i32 = 500;
const reach_step: i32 = geometry.limits.grid_step_hundredths;

/// Every DISPLACEMENT token or Unit the Leading Model of `unit` overlaps is set beside it.
pub fn displace(exec: *Exec, unit: ids.UnitId, leader: ids.ModelIndex) Exec.Error!void {
    const found = exec.view().findUnit(unit) orelse return;
    if (leader >= found.models.len) return;
    const lead: geometry.Circle = .{
        .centre = found.models[leader].position,
        .radius = found.models[leader].base.circle.radius,
    };
    // Ids first: moving one token changes the list.
    var overlapped: [token_file.tokens_max]u16 = undefined;
    var count: usize = 0;
    for (exec.view().tokens) |token| {
        if (!token.displacement or !geometry.circlesOverlap(lead, token.circle)) continue;
        overlapped[count] = token.id;
        count += 1;
    }
    for (overlapped[0..count]) |id| try set(exec, id, lead);
    try displaceUnits(exec, unit, lead);
}

/// R-198: each other Unit with Gliding that `lead` overlaps. A Unit has few Models; Gliding is
/// printed on one-Model Units, so the first Model stands for it.
fn displaceUnits(exec: *Exec, mover: ids.UnitId, lead: geometry.Circle) Exec.Error!void {
    var overlapped: [geometry.limits.unit_model_count_max]ids.UnitId = undefined;
    var count: usize = 0;
    for (exec.view().units) |other| {
        if (other.id == mover or !other.onBattlefield()) continue;
        const body = scene.bodyOf(exec.state.public.rules_version, &other, 0);
        if (!body.displacement or !geometry.circlesOverlap(lead, body.circle)) continue;
        if (count == overlapped.len) break;
        overlapped[count] = other.id;
        count += 1;
    }
    for (overlapped[0..count]) |id| try setUnit(exec, id, lead, mover);
}

/// As `set`, for a Unit's one Model: the spots are those the Unit may end on, not within
/// Engagement Range of an enemy except the mover's own Unit (an enemy Flying Leading Model).
fn setUnit(exec: *Exec, id: ids.UnitId, lead: geometry.Circle, mover: ids.UnitId) Exec.Error!void {
    const staged = try followers.stageSet(exec, id, 0, null);
    const held = staged.unit.models[0];
    const rule: movement_rules.EndRule = .{ .charge = &.{mover} };
    var extra: i32 = 0;
    while (extra <= reach_max) : (extra += reach_step) {
        var best: ?geometry.Point = null;
        var best_gap: i64 = std.math.maxInt(i64);
        for (0..geometry.contact_spots.direction_count) |index| {
            const size = held.base.circle.radius;
            const centre = geometry.contact_spots.touching(lead, size + extra, @intCast(index));
            // A Follower's test: no spot on another Unit with DISPLACEMENT or on a token.
            if (!movement_rules.followerEndpointLegal(&staged.obstacles, rule, centre)) continue;
            const gap = geometry.int_math.distanceSquared(centre, held.position);
            if (gap < best_gap) {
                best = centre;
                best_gap = gap;
            }
        }
        if (best) |centre| {
            const line = try exec.arena.dupe(geometry.Point, &.{ held.position, centre });
            const outcome = try followers.placeAll(exec, &staged, .{
                .path = line,
                .rule = rule,
                .manual = &.{},
            });
            std.debug.assert(outcome == .placed);
            return;
        }
    }
    log.warn("no room to set the Unit {d} with DISPLACEMENT beside the Leading Model", .{id});
}

fn set(exec: *Exec, id: u16, lead: geometry.Circle) Exec.Error!void {
    const reader = exec.reader();
    var held: Token = undefined;
    for (reader.view.tokens) |token| {
        if (token.id == id) held = token;
    }
    var extra: i32 = 0;
    while (extra <= reach_max) : (extra += reach_step) {
        var best: ?geometry.Circle = null;
        var best_gap: i64 = std.math.maxInt(i64);
        for (0..geometry.contact_spots.direction_count) |index| {
            const size = held.circle.radius;
            const circle: geometry.Circle = .{
                .centre = geometry.contact_spots.touching(lead, size + extra, @intCast(index)),
                .radius = size,
            };
            const room: tokens.Rule = .{ .unoccupied = true, .moving = id };
            if (tokens.placeable(&reader, circle, room) != null) continue;
            const gap = geometry.int_math.distanceSquared(circle.centre, held.circle.centre);
            if (gap < best_gap) {
                best = circle;
                best_gap = gap;
            }
        }
        if (best) |circle| return exec.emit(.{ .token_moved = .{ .id = id, .circle = circle } });
    }
    log.warn("no room to set DISPLACEMENT token {d} beside the Leading Model", .{id});
}
