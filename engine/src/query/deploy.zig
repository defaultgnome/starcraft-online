//! Previews of a Deploy: where its Leading Model starts and whether the spot is within reach.

const std = @import("std");
const Allocator = std.mem.Allocator;
const base_size = @import("../base_size.zig");
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const characteristics = @import("../rules/characteristics.zig");
const scene = @import("scene.zig");
const Scratch = @import("Scratch.zig");
const Point = geometry.Point;

const units_per_inch = geometry.limits.units_per_inch;

pub const Error = scene.Error;

pub const DeployCheck = struct {
    /// The best start over the player's Entry Edges, touching one from outside (R-033); null when
    /// the player has none or the Unit cannot move.
    from: ?Point,
    /// From `from` to the spot, straight, in 1/100 inch rounded down (what a Confirm measures).
    length: u32,
    /// The Unit's Speed in Reserves, in 1/100 inch; 0 when it cannot move. Whatever the spot.
    reach: u32,
    /// `length <= reach`. Walls and Zones of Influence are left to Confirm.
    within: bool,
};

/// A Unit in Reserves going to `to`. Nothing is checked of the spot but its distance.
pub fn checkDeploy(
    arena: Allocator,
    view: *const GameView,
    unit_id: ids.UnitId,
    to: Point,
) Error!DeployCheck {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const unit = view.findUnit(unit_id) orelse return error.UnknownUnit;
    if (unit.deployed or unit.destroyed) return error.UnknownUnit;
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const speed = characteristics.speedInReserves(&reader, unit_id);
    try scratch.check();
    const inches = speed orelse return .{ .from = null, .length = 0, .reach = 0, .within = false };
    const reach = @min(@as(u32, inches) * units_per_inch, geometry.limits.distance_query_max);
    const none: DeployCheck = .{ .from = null, .length = 0, .reach = reach, .within = false };
    const card = content.unitProfile(view.rules_version, unit.profile);
    const radius = base_size.baseOf(card).reach();
    const start = startOf(view, unit.owner, radius, to) orelse return none;
    const length = geometry.int_math.lengthFloor(start, to);
    return .{ .from = start, .length = length, .reach = reach, .within = length <= reach };
}

/// The nearest start to `to`: across each Entry Edge of the owner, its Base touching it.
fn startOf(view: *const GameView, owner: ids.PlayerId, radius: i32, to: Point) ?Point {
    const card = content.deploymentCard(view.rules_version, view.deployment orelse return null);
    const colour = view.players[owner].colour orelse return null;
    var best: ?Point = null;
    var best_distance: i64 = std.math.maxInt(i64);
    for (card.entry_edges) |edge| {
        if (edge.colour != colour) continue;
        const stretch = geometry.measure.entryStretch(&view.map, edge);
        const across = stretch.a.y == stretch.b.y;
        const line = if (across) stretch.a.y else stretch.a.x;
        const outside: i32 = if (line == 0) -radius else line + radius;
        const start: Point = if (across)
            .{ .x = std.math.clamp(to.x, stretch.a.x, stretch.b.x), .y = outside }
        else
            .{ .x = outside, .y = std.math.clamp(to.y, stretch.a.y, stretch.b.y) };
        const distance = geometry.int_math.distanceSquared(start, to);
        if (distance < best_distance) {
            best = start;
            best_distance = distance;
        }
    }
    return best;
}
