//! What a Blast Template or a Flamer Template covers (rules 8.7.6, FAQ "Templates & Spillover").
//! Runs in the browser too: no State, no dice. The Blast Template is a circle; its 5 inch is the
//! diameter. The Flamer Template is a trapezoid from the attacker's base towards its aim (R-206).

const std = @import("std");
const content = @import("../content.zig");
const data = @import("data");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const int_math = geometry.int_math;
const Reader = @import("../abilities/reader.zig").Reader;
const Event = @import("../event.zig").Event;
const limits = geometry.limits;

/// Radius in 1/100 inch, from the data's diameter.
pub const radius: i32 = @as(i32, data.blast_template_inches) * limits.units_per_inch / 2;

/// The Flamer Template's sides in 1/100 inch.
const flamer_length: i32 = @as(i32, data.flamer_template_length_inches) * limits.units_per_inch;
const flamer_narrow: i32 = @as(i32, data.flamer_template_narrow_inches) * limits.units_per_inch;
const flamer_wide: i32 = @as(i32, data.flamer_template_wide_inches) * limits.units_per_inch;

/// The Flamer Template from the edge of `attacker` towards `aim`, as a footprint with positive
/// winding; null when `aim` is the attacker's centre.
// ponytail: an oval attacker starts the template at its reach, not at its edge along the aim.
pub fn flamer(attacker: geometry.Circle, aim: geometry.Point) ?[4]geometry.Point {
    const dx: i64 = @as(i64, aim.x) - attacker.centre.x;
    const dy: i64 = @as(i64, aim.y) - attacker.centre.y;
    const length: i64 = int_math.isqrt(@intCast(dx * dx + dy * dy));
    if (length == 0) return null;
    const start = along(attacker.centre, dx, dy, length, attacker.reach());
    const far = along(attacker.centre, dx, dy, length, attacker.reach() + flamer_length);
    // The way across the template: the aim turned a quarter.
    const narrow = along(.{ .x = 0, .y = 0 }, -dy, dx, length, flamer_narrow / 2);
    const wide = along(.{ .x = 0, .y = 0 }, -dy, dx, length, flamer_wide / 2);
    var quad: [4]geometry.Point = .{
        .{ .x = start.x + narrow.x, .y = start.y + narrow.y },
        .{ .x = far.x + wide.x, .y = far.y + wide.y },
        .{ .x = far.x - wide.x, .y = far.y - wide.y },
        .{ .x = start.x - narrow.x, .y = start.y - narrow.y },
    };
    if (int_math.turn(quad[0], quad[1], quad[2]) < 0) std.mem.reverse(geometry.Point, &quad);
    return quad;
}

/// `from` moved `distance` along (`dx`, `dy`), whose length is `length`.
fn along(from: geometry.Point, dx: i64, dy: i64, length: i64, distance: i32) geometry.Point {
    return .{
        .x = from.x + int_math.rounded(dx * distance, length),
        .y = from.y + int_math.rounded(dy * distance, length),
    };
}

/// Where a weapon's template is set on `primary`'s base, which it must cover as much as any
/// placement does (rule 8.7.6; R-178): `at` null is centred. A template at least as wide as the
/// base keeps the base wholly inside, a smaller one stays wholly within the base, so the shape
/// primitive judges it. Null when `at` is not legal.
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
    weapon: struct {
        primary: Event.ModelRef,
        target: content.Weapon.Target,
        /// A Flamer Template's Model: the Models it covers are those it sees, though the
        /// elevation is still the primary's (8.7.6).
        from: ?Event.ModelRef = null,
    },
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
    return coverShape(reader, .{ .blast = centre }, mode);
}

/// What a template lies over: a Blast Template's centre, or a Flamer Template's footprint.
pub const Shape = union(enum) {
    blast: geometry.Point,
    flamer: [4]geometry.Point,
};

/// `cover` for either template.
pub fn coverShape(
    reader: *const Reader,
    shape: Shape,
    mode: Mode,
) std.mem.Allocator.Error![]const Covered {
    const board = reader.loadBoard();
    const aimed = aimPoint(board, shape, mode);
    const origin = originOf(board, aimed, mode);
    var found: std.ArrayList(Covered) = .empty;
    for (board.bodies) |body| {
        if (!overlaps(shape, body.circle)) continue;
        // 8.7.6: "every other model": a flaming Model is not under its own template.
        if (isFlamerModel(body, mode)) continue;
        if (!affected(reader, board, .{ .aimed = aimed, .origin = origin }, body, mode)) continue;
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

fn aimPoint(board: *const geometry.Board, shape: Shape, mode: Mode) Aimed {
    const point: Aimed = .{
        .circle = .{ .centre = switch (shape) {
            .blast => |centre| centre,
            .flamer => |quad| quad[0],
        }, .radius = 1 },
        .flying = false,
    };
    if (mode == .ability) return point;
    for (board.bodies) |body| {
        if (isPrimary(body, mode)) return .{ .circle = body.circle, .flying = body.flying };
    }
    return point;
}

/// What the sight lines run from: a Flamer Template's own Model, else the aim.
fn originOf(board: *const geometry.Board, aimed: Aimed, mode: Mode) Aimed {
    if (mode != .weapon) return aimed;
    const from = mode.weapon.from orelse return aimed;
    for (board.bodies) |body| {
        if (body.unit == from.unit and body.model == from.model) {
            return .{ .circle = body.circle, .flying = body.flying };
        }
    }
    return aimed;
}

fn overlaps(shape: Shape, circle: geometry.Circle) bool {
    return switch (shape) {
        .blast => |centre| geometry.circlesOverlap(.{ .centre = centre, .radius = radius }, circle),
        .flamer => |quad| geometry.polygon.circleOverlaps(&quad, circle),
    };
}

fn isPrimary(body: geometry.Body, mode: Mode) bool {
    if (mode != .weapon) return false;
    const primary = mode.weapon.primary;
    return body.unit == primary.unit and body.model == primary.model;
}

const Sight = struct { aimed: Aimed, origin: Aimed };

fn affected(
    reader: *const Reader,
    board: *const geometry.Board,
    sight: Sight,
    body: geometry.Body,
    mode: Mode,
) bool {
    // The Model a Blast Template is centred on is always under it; a Flamer Template's aimed
    // Model must be seen like any other (8.7.6 step 3).
    const flamed = mode == .weapon and mode.weapon.from != null;
    if (isPrimary(body, mode) and !flamed) return true;
    if (mode == .weapon) {
        // A weapon that cannot hit Flying spares them; one that can only hit Flying spares
        // the Ground Models.
        if (body.flying and mode.weapon.target == .ground) return false;
        if (!body.flying and mode.weapon.target == .flying) return false;
        const primary = mode.weapon.primary.unit;
        if (body.unit != primary and !shareTag(reader, body.unit, primary)) return false;
    }
    const at = geometry.standing(board, sight.aimed.circle, sight.aimed.flying);
    const there = geometry.standing(board, body.circle, body.flying);
    if (at.elevation != there.elevation) return false;
    const from = geometry.standing(board, sight.origin.circle, sight.origin.flying);
    return !blocked(board, from, there, sight.origin.circle, body.circle);
}

fn isFlamerModel(body: geometry.Body, mode: Mode) bool {
    if (mode != .weapon) return false;
    const from = mode.weapon.from orelse return false;
    return body.unit == from.unit and body.model == from.model;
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
