//! Previews of a Deploy: where its Leading Model starts and whether the spot is within reach.

const std = @import("std");
const Allocator = std.mem.Allocator;
const base_size = @import("../base_size.zig");
const content = @import("../content.zig");
const data = @import("data");
const arrival = @import("../abilities/arrival.zig");
const command = @import("../command.zig");
const reader_file = @import("../abilities/reader.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const AbilityOwner = command.AbilityOwner;
const DeployVia = command.DeployVia;
const EdgeRef = @import("../player.zig").EdgeRef;
const Reader = reader_file.Reader;
const Battlefield = @import("../battlefield.zig").Battlefield;
const Token = @import("../token.zig").Token;
const Unit = @import("../unit.zig").Unit;
const characteristics = @import("../rules/characteristics.zig");
const movement = @import("../actions/movement.zig");
const deploy_reach = @import("deploy_reach.zig");
const scene = @import("scene.zig");
const Scratch = @import("Scratch.zig");
const Point = geometry.Point;

const units_per_inch = geometry.limits.units_per_inch;

pub const Error = scene.Error || error{PlayerOutOfRange};

/// A stretch of table edge a Unit may still arrive over, and where it lies.
pub const FreeEdge = struct {
    edge: EdgeRef,
    line: geometry.Segment,
};

/// One way a Unit in Reserves may Deploy.
pub const DeployWay = struct {
    /// What the Deploy command names. A `table_edge`'s stretch is any free one: `checkDeploy`
    /// picks the one for the spot.
    via: DeployVia,
    /// The ability that allows it; null for the player's own Entry Edge.
    ability: ?data.AbilityId,
};

pub const DeployCheck = struct {
    /// The way to send with the command: a `table_edge` with its stretch for this spot.
    via: DeployVia = .entry_edge,
    /// Where the Leading Model ends: the spot asked, moved into contact or into range.
    to: Point,
    /// The Unit is set down (PLACE), not moved: no `from`, and `reach` is the PLACE distance.
    placed: bool = false,
    /// The best start over the way's edges or Unit, touching one from outside (R-033); null when
    /// there is none or the Unit cannot move.
    from: ?Point,
    /// From `from` to the spot, straight, in 1/100 inch rounded down (what a Confirm measures).
    length: u32,
    /// The Unit's Speed in Reserves, in 1/100 inch; 0 when it cannot move. Whatever the spot.
    reach: u32,
    /// The spot is in reach, or in range. Walls are left to Confirm.
    within: bool,
    /// The enemy's Zones of Influence, where no Deploy ends. Whatever the spot.
    zones: []const geometry.measure.Zone = &.{},
    /// The Leading Model's Base at `to` is in one of `zones`.
    in_zone: bool = false,
    /// The edges the way comes over, as stretches of the battlefield's edge. Whatever the spot.
    edges: []const geometry.Segment,
    /// Where the Leading Model's centre may start, one line per edge (`measure.startLine`).
    starts: []const geometry.Segment,
    /// The Leading Model's Base reach (its radius, or half its length for an oval), 1/100 inch.
    radius: i32,
    /// PLACE or Faction Indicator: how far from `starts` the centre may be set; 0 otherwise.
    range: u32 = 0,
};

/// Every way the Unit in Reserves may Deploy now: its own Entry Edge first.
pub fn deployWays(
    arena: Allocator,
    view: *const GameView,
    unit_id: ids.UnitId,
) Error![]const DeployWay {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = try deployWaysOf(&reader, unit_id);
    try scratch.check();
    return found;
}

/// `deployWays` over a Reader, whose `lookup` is the abilities' code.
pub fn deployWaysOf(reader: *const Reader, unit_id: ids.UnitId) Error![]const DeployWay {
    const view = reader.view;
    const unit = try inReserves(view, unit_id);
    var ways: std.ArrayList(DeployWay) = .empty;
    const moves = characteristics.speedInReserves(reader, unit_id) != null;
    if (moves and (try edgesOf(reader.arena, view, unit.owner)).len > 0) {
        try ways.append(reader.arena, .{ .via = .entry_edge, .ability = null });
    }
    for (view.players[unit.owner].cards, 0..) |_, card| {
        try offer(reader, unit, .{ .card = @intCast(card) }, &ways);
    }
    try offer(reader, unit, .{ .unit = unit_id }, &ways);
    for (view.units) |other| {
        if (other.owner != unit.owner or other.id == unit_id) continue;
        if (!other.onBattlefield()) continue;
        try offer(reader, unit, .{ .unit = other.id }, &ways);
    }
    return ways.items;
}

/// The stretches of table edge that are no player's Entry Edge and not denied to `player`.
pub fn freeEdges(
    arena: Allocator,
    view: *const GameView,
    player: ids.PlayerId,
) Error![]const FreeEdge {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    if (player >= ids.player_count) return error.PlayerOutOfRange;
    const free = try freeStretches(arena, view, player);
    const found = try arena.alloc(FreeEdge, free.len);
    for (found, free) |*each, edge| {
        each.* = .{ .edge = edge, .line = arrival.stretchOf(view, edge) };
    }
    return found;
}

/// A Unit in Reserves going to `to` by `via`. A spot out of reach or range is pulled back into
/// it where that leaves the Base on the battlefield; nothing else is checked of it.
pub fn checkDeploy(
    arena: Allocator,
    view: *const GameView,
    unit_id: ids.UnitId,
    to: Point,
    via: DeployVia,
    /// Which way the player turned the Leading Model; only a Faction Indicator spot reads it.
    facing: ?geometry.Facing,
) Error!DeployCheck {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const check = try checkDeployOf(&reader, unit_id, to, via, facing);
    try scratch.check();
    return check;
}

/// `checkDeploy` over a Reader, whose `lookup` is the abilities' code.
pub fn checkDeployOf(
    reader: *const Reader,
    unit_id: ids.UnitId,
    to: Point,
    via: DeployVia,
    facing: ?geometry.Facing,
) Error!DeployCheck {
    const view = reader.view;
    const unit = try inReserves(view, unit_id);
    const card = content.unitProfile(view.rules_version, unit.profile);
    var check: DeployCheck = .{
        .via = via,
        .to = to,
        .from = null,
        .length = 0,
        .reach = 0,
        .within = false,
        .edges = &.{},
        .starts = &.{},
        .radius = base_size.baseOf(card).reach(),
    };
    // An ability's answer, not a `deploy` command: `arrival` has no way of its own for it.
    if (via == .faction_indicator) {
        try indicatorCheck(reader, unit, via.faction_indicator.token, facing, &check);
        try zoneCheck(reader.arena, view, unit, facing, &check);
        return check;
    }
    var place: ?i32 = null;
    if (via != .entry_edge) switch (arrival.judge(reader, unit_id, via)) {
        // A way no longer open reaches nowhere.
        .refused => return check,
        .allowed => |allowed| place = allowed.enabled.terms.place,
    };
    if (place) |distance| {
        try placedCheck(reader, unit, distance, &check);
    } else try movedCheck(reader, unit, facing, &check);
    try zoneCheck(reader.arena, view, unit, facing, &check);
    return check;
}

fn zoneCheck(
    arena: Allocator,
    view: *const GameView,
    unit: *const Unit,
    facing: ?geometry.Facing,
    check: *DeployCheck,
) Allocator.Error!void {
    check.zones = try movement.enemyZones(arena, view, unit.owner) orelse return;
    const base = arrival.baseAt(view, unit.id, check.to, facing);
    check.in_zone = geometry.movement_rules.withinAnyZone(check.zones, base);
}

pub fn inReserves(view: *const GameView, unit_id: ids.UnitId) Error!*const Unit {
    const unit = view.findUnit(unit_id) orelse return error.UnknownUnit;
    if (unit.deployed or unit.destroyed) return error.UnknownUnit;
    return unit;
}

/// Adds the arrivals `enabler`'s abilities allow `unit`.
fn offer(
    reader: *const Reader,
    unit: *const Unit,
    enabler: AbilityOwner,
    ways: *std.ArrayList(DeployWay),
) Allocator.Error!void {
    const view = reader.view;
    const free = try freeStretches(reader.arena, view, unit.owner);
    if (free.len > 0 and characteristics.speedInReserves(reader, unit.id) != null) {
        const edge = free[0];
        try add(reader, unit, .{ .table_edge = .{ .edge = edge, .enabler = enabler } }, ways);
    }
    try add(reader, unit, .{ .place_from_entry_edge = .{ .enabler = enabler } }, ways);
    for (view.units) |other| {
        if (other.owner != unit.owner or other.id == unit.id or !other.onBattlefield()) continue;
        const from: DeployVia.FromUnit = .{ .unit = other.id, .enabler = enabler };
        try add(reader, unit, .{ .place_from = from }, ways);
        try add(reader, unit, .{ .entry_unit = from }, ways);
    }
}

fn add(
    reader: *const Reader,
    unit: *const Unit,
    via: DeployVia,
    ways: *std.ArrayList(DeployWay),
) Allocator.Error!void {
    switch (arrival.judge(reader, unit.id, via)) {
        .refused => {},
        .allowed => |allowed| {
            const way: DeployWay = .{ .via = via, .ability = allowed.enabled.ability };
            try ways.append(reader.arena, way);
        },
    }
}

/// The Leading Model in base contact with the Faction Indicator, as near `to` as that allows.
fn indicatorCheck(
    reader: *const Reader,
    unit: *const Unit,
    id: u16,
    facing: ?geometry.Facing,
    check: *DeployCheck,
) Allocator.Error!void {
    const view = reader.view;
    const token = view.findToken(id) orelse return;
    check.placed = true;
    const centre = token.circle.centre;
    check.starts = try reader.arena.dupe(geometry.Segment, &.{.{ .a = centre, .b = centre }});
    const apart = token.circle.reach() + check.radius + geometry.limits.base_contact_gap_max;
    check.range = @intCast(apart);
    check.to = indicatorSpot(view, unit, token.*, check.radius, facing, check.to);
    check.within = token.kind == .faction_indicator and token.owner == unit.owner;
}

/// Where the Leading Model sits at the Faction Indicator `token`: touching it, as near `asked` as
/// that allows.
pub fn indicatorSpot(
    view: *const GameView,
    unit: *const Unit,
    token: Token,
    radius: i32,
    facing: ?geometry.Facing,
    asked: Point,
) Point {
    const clear = touching(token.circle, radius, asked);
    const base = arrival.baseAt(view, unit.id, clear, facing);
    return drawnIn(token.circle, base);
}

// ponytail: range only; a full legal-spot snap needs the Deploy staging of actions/movement.zig.
/// A way that sets the Unit down within `distance` of an Entry Edge or a Unit.
fn placedCheck(
    reader: *const Reader,
    unit: *const Unit,
    distance: i32,
    check: *DeployCheck,
) Allocator.Error!void {
    const view = reader.view;
    check.placed = true;
    check.reach = @intCast(distance);
    switch (check.via) {
        .place_from_entry_edge => check.edges = try edgesOf(reader.arena, view, unit.owner),
        .place_from, .entry_unit => |from| if (distance == 0) {
            check.to = contact(view.findUnit(from.unit).?, check.radius, check.to);
        },
        .entry_edge, .table_edge, .faction_indicator => unreachable,
    }
    if (distance > 0) try placedRange(reader, distance, check);
    check.within = inPlaceRange(view, unit, check.via, check.to, distance);
    if (check.within or distance == 0) return;
    pullPlaced(view, unit, distance, check);
}

/// Where a PLACE's range is measured from, and how far it takes the Leading Model's centre: the
/// Entry Edges, or a point for each Model of the Unit it is set from.
fn placedRange(reader: *const Reader, distance: i32, check: *DeployCheck) Allocator.Error!void {
    var range = distance - check.radius;
    switch (check.via) {
        .place_from_entry_edge => check.starts = check.edges,
        .place_from, .entry_unit => |from| {
            const anchors = reader.view.findUnit(from.unit).?.models;
            const starts = try reader.arena.alloc(geometry.Segment, anchors.len);
            for (starts, anchors) |*point, model| {
                point.* = .{ .a = model.position, .b = model.position };
            }
            check.starts = starts;
            // ponytail: one range for every anchor; per-anchor ranges if their Bases ever differ.
            range += reader_file.circleOf(anchors[0]).reach();
        },
        .entry_edge, .table_edge, .faction_indicator => unreachable,
    }
    check.range = @intCast(@max(range, 0));
}

fn inPlaceRange(
    view: *const GameView,
    unit: *const Unit,
    via: DeployVia,
    to: Point,
    distance: i32,
) bool {
    const radius = arrival.baseAt(view, unit.id, to, null).reach();
    if (!std.meta.eql(inset(&view.map, radius, to), to)) return false;
    switch (via) {
        .place_from_entry_edge => return arrival.nearOwnEntryEdge(view, unit.id, to, distance),
        .place_from, .entry_unit => |from| {
            const set = arrival.baseAt(view, unit.id, to, null);
            return arrival.nearAnyModel(view.findUnit(from.unit).?, set, distance);
        },
        .entry_edge, .table_edge, .faction_indicator => unreachable,
    }
}

/// `check.to` drawn toward the nearest own Entry Edge, or anchor Model, until it is in range.
/// Kept as asked where that does not reach it.
fn pullPlaced(view: *const GameView, unit: *const Unit, distance: i32, check: *DeployCheck) void {
    var near: Point = undefined;
    var length_max = distance - check.radius;
    switch (check.via) {
        .place_from_entry_edge => near = nearest(check.edges, check.to) orelse return,
        .place_from, .entry_unit => |from| {
            const model = nearestModel(view.findUnit(from.unit).?, check.to) orelse return;
            near = model.centre;
            length_max += model.reach();
        },
        .entry_edge, .table_edge, .faction_indicator => unreachable,
    }
    // Rounding may leave the spot a unit out: then one step further in.
    for ([_]i32{ 0, 1 }) |inward| {
        const asked = inset(&view.map, check.radius, check.to);
        const along = pulled(near, asked, length_max - inward);
        const to = inset(&view.map, check.radius, along);
        if (!inPlaceRange(view, unit, check.via, to, distance)) continue;
        check.to = to;
        check.within = true;
        return;
    }
}

fn nearestModel(anchor: *const Unit, to: Point) ?geometry.Circle {
    var best: ?geometry.Circle = null;
    var best_distance: i64 = std.math.maxInt(i64);
    for (anchor.models) |model| {
        const circle = reader_file.circleOf(model);
        const distance = geometry.int_math.distanceSquared(circle.centre, to);
        if (distance < best_distance) {
            best = circle;
            best_distance = distance;
        }
    }
    return best;
}

/// The point nearest `to` where a Base of `radius` is wholly on the battlefield.
pub fn inset(map: *const Battlefield, radius: i32, to: Point) Point {
    return .{
        .x = std.math.clamp(to.x, radius, map.width - radius),
        .y = std.math.clamp(to.y, radius, map.height - radius),
    };
}

/// `to`, no farther than `length_max` from `from` on the straight line between them.
fn pulled(from: Point, to: Point, length_max: i64) Point {
    const length = geometry.int_math.lengthFloor(from, to);
    if (length <= length_max or length_max <= 0) return to;
    return between(from, to, length_max, length);
}

/// A way that moves the Unit in, from an edge or from a Unit's Base.
fn movedCheck(
    reader: *const Reader,
    unit: *const Unit,
    facing: ?geometry.Facing,
    check: *DeployCheck,
) Error!void {
    const view = reader.view;
    const speed = characteristics.speedInReserves(reader, unit.id);
    switch (check.via) {
        .entry_edge => check.edges = try edgesOf(reader.arena, view, unit.owner),
        .table_edge => check.edges = try segmentsOf(reader.arena, view, unit.owner),
        .entry_unit => {},
        .place_from, .place_from_entry_edge, .faction_indicator => unreachable,
    }
    const starts = try reader.arena.alloc(geometry.Segment, check.edges.len);
    for (starts, check.edges) |*line, edge| {
        line.* = geometry.measure.startLine(edge, check.radius);
    }
    check.starts = starts;
    const inches = speed orelse return;
    check.reach = @min(@as(u32, inches) * units_per_inch, geometry.limits.distance_query_max);
    const asked = check.to;
    // Where the Base would hang off the battlefield, the nearest spot it does not.
    check.to = inset(&view.map, check.radius, asked);
    const line = nearestLine(starts, check.to);
    const start = switch (check.via) {
        .entry_unit => |from| contact(view.findUnit(from.unit).?, check.radius, check.to),
        else => onLine(starts[line orelse return], check.to),
    };
    check.from = start;
    if (check.via == .table_edge) {
        const free = try freeStretches(reader.arena, view, unit.owner);
        check.via.table_edge.edge = free[line.?];
    }
    check.within = true;
    if (geometry.int_math.lengthFloor(start, check.to) > check.reach) {
        const along = pulled(start, check.to, check.reach);
        check.to = inset(&view.map, check.radius, along);
        // Kept as asked where the Base cannot be both in reach and on the battlefield.
        if (geometry.int_math.lengthFloor(start, check.to) > check.reach) {
            check.to = asked;
            check.within = false;
        }
    }
    check.length = geometry.int_math.lengthFloor(start, check.to);
    if (check.within and check.via != .entry_unit) {
        try startRoundWall(reader, unit, facing, check, line.?);
    }
}

/// A straight way from `check.from` is blocked: the start of the shortest way round, over any of
/// the stretches, in its place.
fn startRoundWall(
    reader: *const Reader,
    unit: *const Unit,
    facing: ?geometry.Facing,
    check: *DeployCheck,
    index: usize,
) Error!void {
    const start = check.from.?;
    const blocked = try deploy_reach.straightBlocked(
        reader,
        unit.id,
        check.edges[index],
        start,
        check.to,
        facing,
    );
    if (!blocked) return;
    const found = try deploy_reach.edgeStart(reader, unit.id, check.edges, check.to, facing) orelse
        return;
    check.from = found.from;
    check.length = found.length;
    if (check.via != .table_edge) return;
    const free = try freeStretches(reader.arena, reader.view, unit.owner);
    for (check.edges, free) |edge, stretch| {
        if (!std.meta.eql(edge, found.stretch)) continue;
        check.via.table_edge.edge = stretch;
        return;
    }
}

/// The point nearest `to` where a Base of `radius` touches a Model of `anchor` and overlaps none
/// of its others.
// ponytail: the Bases taken as round at their reach; an oval or cross may miss contact, and the
// Deploy is then refused on Confirm.
pub fn contact(anchor: *const Unit, radius: i32, to: Point) Point {
    var best: Point = to;
    var best_distance: i64 = std.math.maxInt(i64);
    for (anchor.models) |model| {
        const at = touching(reader_file.circleOf(model), radius, to);
        if (overlapsAny(anchor, .{ .centre = at, .radius = radius })) continue;
        const distance = geometry.int_math.distanceSquared(at, to);
        if (distance < best_distance) {
            best = at;
            best_distance = distance;
        }
    }
    return best;
}

/// The centre of `base`, set clear of `circle`, moved toward it until it touches: a Base that is
/// not round reaches less far side-on than `touching` allows for.
pub fn drawnIn(circle: geometry.Circle, base: geometry.Circle) Point {
    const centre = circle.centre;
    const clear = base.centre;
    // Steps of about 1/100 inch: at `low` the two overlap, at `high` they do not.
    var low: i64 = 0;
    var high: i64 = circle.reach() + base.reach() + geometry.limits.base_contact_gap_max;
    const steps = high;
    var moved = base;
    while (high - low > 1) {
        const mid = @divTrunc(low + high, 2);
        moved.centre = between(centre, clear, mid, steps);
        if (geometry.circlesOverlap(moved, circle)) low = mid else high = mid;
    }
    return between(centre, clear, high, steps);
}

fn between(from: Point, to: Point, step: i64, steps: i64) Point {
    const east = @divTrunc((@as(i64, to.x) - from.x) * step, steps);
    const south = @divTrunc((@as(i64, to.y) - from.y) * step, steps);
    return .{
        .x = from.x + @as(i32, @intCast(east)),
        .y = from.y + @as(i32, @intCast(south)),
    };
}

/// The centre of a Base of `radius` touching `circle` on the side nearest `to`.
pub fn touching(circle: geometry.Circle, radius: i32, to: Point) Point {
    const centre = circle.centre;
    // Two more than touching: rounding the point must not overlap (`base_contact_gap_max`).
    const apart: i64 = circle.reach() + radius + geometry.limits.base_contact_gap_max;
    const east: i64 = to.x - centre.x;
    const south: i64 = to.y - centre.y;
    // The length in thousandths: a rounded one would set the point outside contact.
    const squared: u64 = @intCast(east * east + south * south);
    const length: i64 = geometry.int_math.isqrt(squared * 1_000_000);
    const dx = if (length == 0) apart else @divTrunc(east * apart * 1000, length);
    const dy = if (length == 0) 0 else @divTrunc(south * apart * 1000, length);
    return .{
        .x = centre.x + @as(i32, @intCast(dx)),
        .y = centre.y + @as(i32, @intCast(dy)),
    };
}

fn overlapsAny(anchor: *const Unit, circle: geometry.Circle) bool {
    for (anchor.models) |model| {
        if (geometry.circlesOverlap(circle, reader_file.circleOf(model))) return true;
    }
    return false;
}

/// The stretches of table edge that are no player's Entry Edge and not denied to `player`
/// (R-113).
pub fn freeStretches(
    arena: Allocator,
    view: *const GameView,
    player: ids.PlayerId,
) Allocator.Error![]const EdgeRef {
    var free: std.ArrayList(EdgeRef) = .empty;
    const deployment = view.deployment orelse return free.items;
    var blocked: std.ArrayList(EdgeRef) = .empty;
    for (content.deploymentCard(view.rules_version, deployment).entry_edges) |edge| {
        try blocked.append(arena, .{
            .side = edge.side,
            .from = @as(i32, edge.from_inches) * units_per_inch,
            .to = @as(i32, edge.to_inches) * units_per_inch,
        });
    }
    try blocked.appendSlice(arena, view.players[player].edges_denied);
    for (std.enums.values(data.DeploymentCard.Side)) |side| {
        const end = if (side == .top or side == .bottom) view.map.width else view.map.height;
        var cursor: i32 = 0;
        // Each turn passes one blocker or ends the side.
        for (0..blocked.items.len + 1) |_| {
            var next: ?EdgeRef = null;
            for (blocked.items) |edge| {
                if (edge.side != side or edge.to <= cursor) continue;
                if (next == null or edge.from < next.?.from) next = edge;
            }
            const until = if (next) |edge| @min(edge.from, end) else end;
            if (until > cursor) {
                try free.append(arena, .{ .side = side, .from = cursor, .to = until });
            }
            cursor = if (next) |edge| edge.to else end;
            if (cursor >= end) break;
        }
    }
    return free.items;
}

/// `freeStretches` as segments of the battlefield's edge, in the same order.
pub fn segmentsOf(
    arena: Allocator,
    view: *const GameView,
    player: ids.PlayerId,
) Allocator.Error![]const geometry.Segment {
    const free = try freeStretches(arena, view, player);
    const segments = try arena.alloc(geometry.Segment, free.len);
    for (segments, free) |*segment, edge| segment.* = arrival.stretchOf(view, edge);
    return segments;
}

/// The owner's Entry Edge stretches; none before the cards and Colours are set.
pub fn edgesOf(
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

/// The point of `line` nearest `to`.
fn onLine(line: geometry.Segment, to: Point) Point {
    return .{
        .x = std.math.clamp(to.x, line.a.x, line.b.x),
        .y = std.math.clamp(to.y, line.a.y, line.b.y),
    };
}

/// The index of the start line nearest `to`.
fn nearestLine(starts: []const geometry.Segment, to: Point) ?usize {
    var best: ?usize = null;
    var best_distance: i64 = std.math.maxInt(i64);
    for (starts, 0..) |line, index| {
        const distance = geometry.int_math.distanceSquared(onLine(line, to), to);
        if (distance < best_distance) {
            best = index;
            best_distance = distance;
        }
    }
    return best;
}

/// The point of the start lines nearest `to`.
fn nearest(starts: []const geometry.Segment, to: Point) ?Point {
    return onLine(starts[nearestLine(starts, to) orelse return null], to);
}
