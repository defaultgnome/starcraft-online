//! What a Blast Template covers (rules 8.7.6, FAQ "Templates & Spillover"). Runs in the browser
//! too: no State, no dice. The template is a circle; its 5 inch is the diameter.

const std = @import("std");
const content = @import("../content.zig");
const data = @import("data");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Event = @import("../event.zig").Event;
const limits = geometry.limits;

/// Radius in 1/100 inch, from the data's diameter.
pub const radius: i32 = @as(i32, data.blast_template_inches) * limits.units_per_inch / 2;

/// Where a weapon's template is set on `primary`'s base, which it must cover as much as any
/// placement does (rule 8.7.6; R-178): `at` null is centred. A template at least as wide as the
/// base keeps the base wholly inside, a smaller one stays wholly within the base, so the shape
/// primitive judges it (swap it for non-round bases). Null when `at` is not legal.
pub fn placement(
    reader: *const Reader,
    primary: Event.ModelRef,
    at: ?geometry.Point,
) ?geometry.Point {
    for (reader.loadBoard().bodies) |body| {
        if (body.unit != primary.unit or body.model != primary.model) continue;
        const centre = at orelse return body.circle.centre;
        return if (coversMost(body.circle, centre)) centre else null;
    }
    return null;
}

/// Whether a template at `centre` covers as much of `base` as any placement does: all of it when
/// the template is the wider, else it lies wholly within the base. `centre` comes from a client,
/// so it is bounded before the integer geometry sees it.
pub fn coversMost(base: geometry.Circle, centre: geometry.Point) bool {
    const reach: i64 = radius + base.reach();
    if (@abs(@as(i64, centre.x) - base.centre.x) > reach) return false;
    if (@abs(@as(i64, centre.y) - base.centre.y) > reach) return false;
    const circle: geometry.Circle = .{ .centre = centre, .radius = radius };
    // By the base's farthest point: no placement holds all of a base longer than the template.
    // ponytail: a template wider than an oval's width but shorter than its length fits neither
    // way and is refused everywhere; no base in the data is so shaped.
    if (radius >= base.reach()) return geometry.circleWhollyWithin(base, circle, 0);
    return geometry.circleWhollyWithin(circle, base, 0);
}

/// A Unit with Models under the template.
pub const Covered = struct {
    unit: ids.UnitId,
    /// One bit per Model's index.
    models: u32,
    count: u8,
};

pub const Mode = union(enum) {
    /// A weapon: the Target Point is the target Model's base centre. Flying Models are on no
    /// elevation, so only a weapon that can hit them is affecting them; Spillover needs a
    /// Combat Tag shared with the Primary Unit.
    weapon: struct { primary: Event.ModelRef, target: content.Weapon.Target },
    /// An ability: the Target Point is the template's centre. It has no Combat Tags, and Flying
    /// Models count as standing at their bases' level.
    ability,
};

/// The Units with Models covered at `centre`: the Primary's first in weapon mode, then in Model
/// order. They live in the Reader's arena.
pub fn cover(
    reader: *const Reader,
    centre: geometry.Point,
    mode: Mode,
) std.mem.Allocator.Error![]const Covered {
    const board = reader.loadBoard();
    const template: geometry.Circle = .{ .centre = centre, .radius = radius };
    const aimed = aimPoint(board, template, mode);
    var found: std.ArrayList(Covered) = .empty;
    for (board.bodies) |body| {
        if (!geometry.circlesOverlap(template, body.circle)) continue;
        if (!affected(reader, board, aimed, body, mode)) continue;
        const bit = @as(u32, 1) << @intCast(body.model);
        for (found.items) |*held| {
            if (held.unit != body.unit) continue;
            held.models |= bit;
            held.count += 1;
            break;
        } else try found.append(reader.arena, .{ .unit = body.unit, .models = bit, .count = 1 });
    }
    if (mode == .weapon) primaryFirst(found.items, mode.weapon.primary.unit);
    return found.items;
}

/// Where the template is aimed from, as a base for elevation and sight; a point is the smallest
/// circle the sight lines take.
const Aimed = struct { circle: geometry.Circle, flying: bool };

fn aimPoint(board: *const geometry.Board, template: geometry.Circle, mode: Mode) Aimed {
    const point: Aimed = .{
        .circle = .{ .centre = template.centre, .radius = 1 },
        .flying = false,
    };
    if (mode == .ability) return point;
    for (board.bodies) |body| {
        if (isPrimary(body, mode)) return .{ .circle = body.circle, .flying = body.flying };
    }
    return point;
}

fn isPrimary(body: geometry.Body, mode: Mode) bool {
    if (mode != .weapon) return false;
    const primary = mode.weapon.primary;
    return body.unit == primary.unit and body.model == primary.model;
}

fn affected(
    reader: *const Reader,
    board: *const geometry.Board,
    aimed: Aimed,
    body: geometry.Body,
    mode: Mode,
) bool {
    // The Model the template is centred on is always under it.
    if (isPrimary(body, mode)) return true;
    if (mode == .weapon) {
        // A weapon that cannot hit Flying spares them; one that can only hit Flying spares
        // the Ground Models.
        if (body.flying and mode.weapon.target == .ground) return false;
        if (!body.flying and mode.weapon.target == .flying) return false;
        const primary = mode.weapon.primary.unit;
        if (body.unit != primary and !shareTag(reader, body.unit, primary)) return false;
    }
    const at = geometry.standing(board, aimed.circle, aimed.flying);
    const there = geometry.standing(board, body.circle, body.flying);
    if (at.elevation != there.elevation) return false;
    return !blocked(board, at, there, aimed.circle, body.circle);
}

fn shareTag(reader: *const Reader, a: ids.UnitId, b: ids.UnitId) bool {
    for (std.enums.values(data.CombatTag)) |tag| {
        if (reader.hasTag(a, tag) and reader.hasTag(b, tag)) return true;
    }
    return false;
}

/// Terrain of Effective Size 2 or more between the two bases, except what either stands on.
fn blocked(
    board: *const geometry.Board,
    from: geometry.Standing,
    to: geometry.Standing,
    a: geometry.Circle,
    b: geometry.Circle,
) bool {
    const terrain = board.battlefield.terrain;
    var mask: geometry.TerrainMask = 0;
    for (0..terrain.len) |index| {
        const id: ids.TerrainId = @intCast(index);
        if (!board.isPresent(id) or geometry.effectiveSize(terrain, id) < 2) continue;
        if (geometry.supports(board, from, id) or geometry.supports(board, to, id)) continue;
        mask |= @as(geometry.TerrainMask, 1) << @intCast(id);
    }
    if (mask == 0) return false;
    return geometry.line_of_sight.clearLine(board, mask, a, b) == null;
}

fn primaryFirst(found: []Covered, primary: ids.UnitId) void {
    for (found, 0..) |held, index| {
        if (held.unit != primary) continue;
        std.mem.swap(Covered, &found[0], &found[index]);
        return;
    }
}

test {
    _ = @import("template_test.zig");
}
