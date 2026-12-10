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
    /// The owner's Entry Edges, as stretches of the battlefield's edge. Whatever the spot.
    edges: []const geometry.Segment,
    /// Where the Leading Model's centre may start, one line per edge (`measure.startLine`).
    starts: []const geometry.Segment,
    /// The Leading Model's Base reach (its radius, or half its length for an oval), 1/100 inch.
    radius: i32,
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
    const card = content.unitProfile(view.rules_version, unit.profile);
    const radius = base_size.baseOf(card).reach();
    var check: DeployCheck = .{
        .from = null,
        .length = 0,
        .reach = 0,
        .within = false,
        .edges = try edgesOf(arena, view, unit.owner),
        .starts = &.{},
        .radius = radius,
    };
    const starts = try arena.alloc(geometry.Segment, check.edges.len);
    for (starts, check.edges) |*line, edge| line.* = geometry.measure.startLine(edge, radius);
    check.starts = starts;
    const inches = speed orelse return check;
    check.reach = @min(@as(u32, inches) * units_per_inch, geometry.limits.distance_query_max);
    const start = nearest(starts, to) orelse return check;
    check.from = start;
    check.length = geometry.int_math.lengthFloor(start, to);
    check.within = check.length <= check.reach;
    return check;
}

/// The owner's Entry Edge stretches; none before the cards and Colours are set.
fn edgesOf(
    arena: Allocator,
    view: *const GameView,
    owner: ids.PlayerId,
) Allocator.Error![]const geometry.Segment {
    const deployment = view.deployment orelse return &.{};
    const card = content.deploymentCard(view.rules_version, deployment);
    const colour = view.players[owner].colour orelse return &.{};
    var edges: std.ArrayList(geometry.Segment) = .empty;
    for (card.entry_edges) |edge| {
        if (edge.colour != colour) continue;
        try edges.append(arena, geometry.measure.entryStretch(&view.map, edge));
    }
    return edges.items;
}

/// The point of the start lines nearest `to`.
fn nearest(starts: []const geometry.Segment, to: Point) ?Point {
    var best: ?Point = null;
    var best_distance: i64 = std.math.maxInt(i64);
    for (starts) |line| {
        const start: Point = .{
            .x = std.math.clamp(to.x, line.a.x, line.b.x),
            .y = std.math.clamp(to.y, line.a.y, line.b.y),
        };
        const distance = geometry.int_math.distanceSquared(start, to);
        if (distance < best_distance) {
            best = start;
            best_distance = distance;
        }
    }
    return best;
}
