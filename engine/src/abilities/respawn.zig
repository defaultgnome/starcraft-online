//! RESPAWN (Part 11): destroyed Models return to their Unit, each in Base-to-Base contact with
//! one of its Models and outside every enemy's Engagement Range. The engine picks the spot: the
//! first legal one around the Unit's Models in order (R-133).

const std = @import("std");
const assert = std.debug.assert;
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const lists = @import("../lists.zig");
const scene = @import("../query/scene.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const Unit = @import("../unit.zig").Unit;
const contact_spots = geometry.contact_spots;
const Circle = geometry.Circle;
const Point = geometry.Point;

const log = std.log.scoped(.abilities);

/// Up to `count` Models return: no more than the Unit started with, none into a higher Supply
/// bracket, and none that has no legal spot.
pub fn respawn(ctx: *Ctx, unit: ids.UnitId, count: u8) Exec.Error!void {
    const exec = ctx.exec;
    const found = exec.view().findUnit(unit) orelse return;
    if (!found.onBattlefield()) return;
    assert(found.models.len > 0);
    const profile = content.unitProfile(exec.view().rules_version, found.profile);
    const supply_max = lists.bracketSupply(profile, @intCast(found.models.len));
    // As `apply` bounds it, for a Unit that names no starting count.
    const largest = profile.composition[profile.composition.len - 1].models;
    const starting = if (found.model_count_starting > 0) found.model_count_starting else largest;
    for (0..count) |_| {
        const now = exec.view().findUnit(unit).?;
        const models: u8 = @intCast(now.models.len);
        if (models >= @min(starting, geometry.limits.unit_model_count_max)) return;
        if (lists.bracketSupply(profile, models + 1) > supply_max) return;
        // Soft limit: a full board takes no more.
        if (modelsOnBoard(exec) >= geometry.limits.board_model_count_max) {
            log.warn("Unit {d}: no room for a RESPAWNED Model on the battlefield", .{unit});
            return;
        }
        const spot = try freeSpot(exec, now) orelse return;
        var model = now.models[0];
        model.position = spot;
        model.damage = 0;
        try exec.emit(.{ .model_returned = .{ .unit = unit, .model = model } });
        assert(exec.view().findUnit(unit).?.models.len == models + 1);
        try removeGrass(exec, .{ .centre = spot, .radius = model.base.circle.radius });
    }
}

fn freeSpot(exec: *Exec, unit: *const Unit) Exec.Error!?Point {
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    const body = scene.bodyOf(exec.view().rules_version, unit, 0);
    const mover = scene.moverOf(body, scene.moveRulesOf(&reader, unit.id));
    const board = reader.loadBoard();
    const obstacles: geometry.obstacles.Obstacles = try .build(exec.arena, board, mover, &.{});
    for (unit.models) |model| {
        const beside: Circle = .{ .centre = model.position, .radius = mover.radius };
        for (0..contact_spots.direction_count) |index| {
            const centre = contact_spots.touching(beside, mover.radius, @intCast(index));
            if (!scene.onBattlefield(board.battlefield, centre)) continue;
            const base: Circle = .{ .centre = centre, .radius = mover.radius };
            if (!geometry.inBaseContact(base, beside) or onOwn(unit, base)) continue;
            if (geometry.movement_rules.followerEndpointLegal(&obstacles, .move, centre)) {
                return centre;
            }
        }
    }
    return null;
}

/// The geometry does not look at the Unit's own Models.
fn onOwn(unit: *const Unit, base: Circle) bool {
    for (unit.models) |model| {
        const other: Circle = .{ .centre = model.position, .radius = base.radius };
        if (geometry.circlesOverlap(base, other)) return true;
    }
    return false;
}

fn modelsOnBoard(exec: *const Exec) usize {
    var total: usize = 0;
    for (exec.view().units) |unit| {
        if (unit.onBattlefield()) total += unit.models.len;
    }
    return total;
}

/// Grass a Model is set on is gone (rules 8.5.3).
fn removeGrass(exec: *Exec, base: Circle) Exec.Error!void {
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    const gone = geometry.traverse.grassUnder(reader.loadBoard(), base);
    for (0..exec.view().map.terrain.len) |id| {
        if (gone & (@as(geometry.TerrainMask, 1) << @intCast(id)) == 0) continue;
        try exec.emit(.{ .terrain_removed = .{ .terrain = @intCast(id) } });
    }
}
