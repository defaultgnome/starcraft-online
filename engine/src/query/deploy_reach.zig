//! A Deploy judged for previews: where its Leading Model may end, by the way it comes in, and
//! the same judgement for one end so that the Followers are set as Confirm sets them. Every
//! answer is the Confirm's own staging (`followers.stageIn`) and path check (`leaderPathIn`).

const std = @import("std");
const Allocator = std.mem.Allocator;
const assert = std.debug.assert;
const arrival = @import("../abilities/arrival.zig");
const command = @import("../command.zig");
const deploy = @import("deploy.zig");
const followers = @import("../actions/followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const movement = @import("movement.zig");
const moving = @import("../actions/movement.zig");
const scene = @import("scene.zig");
const Scratch = @import("Scratch.zig");
const shading = @import("shading.zig");
const characteristics = @import("../rules/characteristics.zig");
const DeployVia = command.DeployVia;
const GameView = @import("../game_view.zig").GameView;
const reader_file = @import("../abilities/reader.zig");
const Reader = reader_file.Reader;
const Battlefield = @import("../battlefield.zig").Battlefield;
const Model = @import("../unit.zig").Model;
const Token = @import("../token.zig").Token;
const Unit = @import("../unit.zig").Unit;
const Point = geometry.Point;
const Segment = geometry.Segment;
const movement_rules = geometry.movement_rules;

const Grid = shading.Grid;
const units_per_inch = geometry.limits.units_per_inch;

/// A Unit in Reserves about to Deploy, and the way it comes in.
pub const DeployReach = struct {
    unit: ids.UnitId,
    via: DeployVia = .entry_edge,
    /// The Leading Model: an index into the Unit's Models.
    leader: ids.ModelIndex = 0,
    /// Which way the Leading Model ends facing; null keeps its facing (R-192).
    facing: ?geometry.Facing = null,
};

/// How a Deploy that is being previewed comes in: what the Followers are judged against.
pub const Deploying = struct {
    via: DeployVia = .entry_edge,
    /// Where a moved way starts (the Deploy command's `from`).
    from: ?Point = null,
};

/// The start a moved Deploy takes over an Entry Edge, and the stretch it is on.
pub const Start = struct {
    from: Point,
    stretch: Segment,
    /// The shortest way from `from` to the end, in 1/100 inch.
    length: u32,
};

/// Where the Leading Model of a Unit in Reserves may end its Deploy: '#' where Confirm accepts it.
pub fn deployReach(
    arena: Allocator,
    view: *const GameView,
    reach: DeployReach,
) movement.Error!shading.Shading {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = try deployReachOf(&reader, reach);
    try scratch.check();
    return found;
}

/// `deployReach` over a Reader, whose `lookup` is the abilities' code.
pub fn deployReachOf(reader: *const Reader, reach: DeployReach) movement.Error!shading.Shading {
    assert(reader.scratch != null);
    const view = reader.view;
    const unit = try deploy.inReserves(view, reach.unit);
    if (reach.leader >= unit.modelCount()) return error.UnknownModel;
    const grid = try emptyGrid(reader.arena, &view.map);
    const zones = try moving.enemyZones(reader.arena, view, unit.owner) orelse
        return grid.shading();
    const terms = termsOf(reader, unit.id, reach.via) orelse return grid.shading();
    const site: Site = .{ .reader = reader, .unit = unit, .reach = reach, .zones = zones };
    return switch (wayOf(reach.via, terms)) {
        .edges => try edgesShading(site, terms),
        .anchor => try anchorShading(site, terms),
        .area => try areaShading(site, terms.place.?, terms),
        .ring => try ringShading(site, terms),
        .refused => grid.shading(),
    };
}

/// A Deploy for the Followers' previews, as `movement.judged` judges a move: the Leading Model's
/// way to `move.to` and, when legal, what placing the others needs.
pub fn judged(
    reader: *const Reader,
    move: movement.Move,
    deploying: Deploying,
) movement.Error!movement.Judged {
    assert(reader.scratch != null);
    const view = reader.view;
    const unit = try deploy.inReserves(view, move.unit);
    if (move.leader >= unit.modelCount()) return error.UnknownModel;
    if (!scene.onBattlefield(&view.map, move.to)) return error.OutsideBattlefield;
    const zones = try moving.enemyZones(reader.arena, view, unit.owner) orelse
        return problemOf(.no_way);
    const terms = termsOf(reader, unit.id, deploying.via) orelse return problemOf(.no_way);
    const rule: movement_rules.EndRule = .{ .deploy = zones };
    return switch (wayOf(deploying.via, terms)) {
        .edges, .anchor => try movedJudged(reader, unit, move, deploying, terms, rule),
        .area, .ring => try setJudged(reader, unit, move, deploying, terms, rule),
        .refused => problemOf(.no_way),
    };
}

/// The most the Leading Model may go: the Speed in Reserves, or a PLACE's distance; null where
/// there is none (a Unit with no Speed, a Base contact).
pub fn reachOf(reader: *const Reader, unit_id: ids.UnitId, deploying: Deploying) ?u32 {
    const terms = termsOf(reader, unit_id, deploying.via) orelse return null;
    switch (wayOf(deploying.via, terms)) {
        .edges, .anchor => return speedOf(reader, unit_id),
        .area => return @intCast(terms.place.?),
        .ring, .refused => return null,
    }
}

/// Where a moved Deploy over one of `stretches` (own Entry Edges, or free table edge) starts to
/// end at `to` in reach: the start of its shortest way, which round a wall is not straight
/// above `to`. Null when no stretch reaches it, or the search is too complex.
pub fn edgeStart(
    reader: *const Reader,
    unit_id: ids.UnitId,
    stretches: []const Segment,
    to: Point,
    facing: ?geometry.Facing,
) scene.Error!?Start {
    const budget = speedOf(reader, unit_id) orelse return null;
    var best: ?Start = null;
    for (stretches) |stretch| {
        const entry = edgeEntry(reader, unit_id, stretch);
        const placed = try stagedOn(reader, unit_id, 0, entry, false, facing);
        const found = geometry.reach.reachFromEntryEdge(
            reader.arena,
            &placed.staged.obstacles,
            budget,
        ) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.TooComplex => continue,
        };
        const length = geometry.reach.reachDistance(&found, to) orelse continue;
        if (best != null and best.?.length <= length) continue;
        const from = geometry.reach.reachStart(&found, to).?;
        best = .{ .from = from, .stretch = stretch, .length = length };
    }
    return best;
}

/// Whether a Deploy starting at `from` on `stretch` cannot go straight to `to`.
pub fn straightBlocked(
    reader: *const Reader,
    unit_id: ids.UnitId,
    stretch: Segment,
    from: Point,
    to: Point,
    facing: ?geometry.Facing,
) scene.Error!bool {
    const entry: followers.Entry = .{ .from = from, .edge = stretch };
    const placed = try stagedOn(reader, unit_id, 0, entry, false, facing);
    return !geometry.traverse.legClear(&placed.staged.obstacles, from, to);
}

const Way = enum {
    /// Over a stretch of edge, moved.
    edges,
    /// Out of the Base of an own Unit, moved.
    anchor,
    /// Set down within a distance of an Entry Edge or a Unit.
    area,
    /// Set down touching a Unit or a Faction Indicator.
    ring,
    /// The ability does not let it, as Confirm says (a PLACE the way needs and has not).
    refused,
};

fn wayOf(via: DeployVia, terms: arrival.Terms) Way {
    return switch (via) {
        .entry_edge, .table_edge => .edges,
        .faction_indicator => .ring,
        .place_from_entry_edge => if (terms.place == null) .refused else .area,
        .place_from => if (terms.place) |distance|
            (if (distance > 0) Way.area else Way.ring)
        else
            .refused,
        .entry_unit => if (terms.place) |distance|
            (if (distance > 0) Way.area else Way.ring)
        else
            .anchor,
    };
}

/// The terms of the way; null where it is refused. An Entry Edge and an indicator take none.
fn termsOf(reader: *const Reader, unit_id: ids.UnitId, via: DeployVia) ?arrival.Terms {
    switch (via) {
        .entry_edge, .faction_indicator => return .{},
        else => {},
    }
    return switch (arrival.judge(reader, unit_id, via)) {
        .refused => null,
        .allowed => |allowed| allowed.enabled.terms,
    };
}

fn speedOf(reader: *const Reader, unit_id: ids.UnitId) ?u32 {
    const inches = characteristics.speedInReserves(reader, unit_id) orelse return null;
    return @min(@as(u32, inches) * units_per_inch, geometry.limits.distance_query_max);
}

/// What a query about one Unit in Reserves keeps at hand.
const Site = struct {
    reader: *const Reader,
    unit: *const Unit,
    reach: DeployReach,
    zones: []const geometry.measure.Zone,

    fn radius(site: Site) i32 {
        return arrival.baseAt(site.reader.view, site.unit.id, .{ .x = 0, .y = 0 }, null).reach();
    }

    fn base(site: Site, centre: Point) geometry.Circle {
        return arrival.baseAt(site.reader.view, site.unit.id, centre, site.reach.facing);
    }

    fn rule(site: Site) movement_rules.EndRule {
        return .{ .deploy = site.zones };
    }

    /// The Unit staged as Confirm stages it for this site's Leading Model.
    fn staged(site: Site, entry: followers.Entry, set: bool) scene.Error!*const Placed {
        const reach = site.reach;
        return stagedOn(site.reader, site.unit.id, reach.leader, entry, set, reach.facing);
    }

    /// The Leading Model may end at `end`.
    fn legal(site: Site, placed: *const Placed, end: Point) bool {
        return movement_rules.modelEndpointLegal(&placed.staged.obstacles, site.rule(), end);
    }

    /// A PLACE's "not Within X of an Enemy Model" holds for the Leading Model at `centre`.
    fn nearEnemy(site: Site, centre: Point, terms: arrival.Terms) bool {
        const distance = terms.enemy_distance_more_than;
        const view = site.reader.view;
        return arrival.baseNearEnemy(view, site.unit.owner, site.base(centre), distance);
    }
};

/// A Unit staged as Confirm stages it, with the view it was staged in.
const Placed = struct {
    view: *const GameView,
    staged: followers.Staged,
};

/// Staged on its own copy of the view, as `deployMove` (`set` false) or `deploySet` stage it.
fn stagedOn(
    reader: *const Reader,
    unit_id: ids.UnitId,
    leader: ids.ModelIndex,
    entry: followers.Entry,
    set: bool,
    facing: ?geometry.Facing,
) scene.Error!*const Placed {
    const arena = reader.arena;
    const view = try arena.create(GameView);
    view.* = reader.view.*;
    var unit = view.findUnit(unit_id).?.*;
    const rules = if (set)
        followers.setRules(reader, unit_id)
    else
        scene.moveRulesOf(reader, unit_id);
    if (!set) unit.statuses.burrowed = false;
    // Its own Scratch: the staged view is not the Reader's, and swapping would rebuild its Board.
    const own = try arena.create(Scratch);
    own.* = .{ .arena = arena };
    var staged = try followers.stageIn(arena, own, view, unit, leader, entry, rules);
    staged.set_directly = set;
    const placed = try arena.create(Placed);
    placed.* = .{ .view = view, .staged = staged.turned(facing, &.{}) };
    return placed;
}

fn edgeEntry(reader: *const Reader, unit_id: ids.UnitId, stretch: Segment) followers.Entry {
    const radius = arrival.baseAt(reader.view, unit_id, .{ .x = 0, .y = 0 }, null).reach();
    return .{ .from = geometry.measure.startLine(stretch, radius).a, .edge = stretch };
}

fn leaderOf(placed: *const Placed) movement.Leader {
    return .{
        .view = placed.view,
        .unit = placed.view.findUnit(placed.staged.unit.id).?,
        .start = placed.staged.start(),
        .obstacles = placed.staged.obstacles,
    };
}

fn problemOf(problem: movement.MoveCheck.Problem) movement.Judged {
    return .{ .check = .{ .problem = problem, .path = &.{}, .length = 0 }, .legal = null };
}

fn legalOf(
    placed: *const Placed,
    rule: movement_rules.EndRule,
    path: []const Point,
) movement.Judged {
    var length: u32 = 0;
    for (path[0 .. path.len - 1], path[1..]) |a, b| length += geometry.int_math.lengthFloor(a, b);
    return .{
        .check = .{ .problem = null, .path = path, .length = length },
        .legal = .{ .leader = leaderOf(placed), .rule = rule, .goal = .keep_shape },
    };
}

/// The Entry a moved Deploy by `deploying` comes in with, null where its `from` is no start.
fn entryFor(
    reader: *const Reader,
    unit: *const Unit,
    deploying: Deploying,
) movement.Error!?followers.Entry {
    const view = reader.view;
    const from = deploying.from orelse return null;
    switch (deploying.via) {
        .entry_edge => return moving.entryOf(view, unit, from),
        .table_edge => |table| {
            const radius = arrival.baseAt(view, unit.id, from, null).reach();
            return moving.entryAlong(arrival.stretchOf(view, table.edge), radius, from);
        },
        .entry_unit => |via| {
            const anchor = view.findUnit(via.unit).?;
            if (!scene.onBattlefield(&view.map, from)) return null;
            const entering = arrival.baseAt(view, unit.id, from, null);
            if (!arrival.nearAnyModel(anchor, entering, 0)) return null;
            const board = try reader.scratch.?.boardOf(view);
            if (!arrival.levelWith(reader, board, anchor, entering)) return null;
            return .{ .from = from, .edge = null };
        },
        else => unreachable,
    }
}

fn movedJudged(
    reader: *const Reader,
    unit: *const Unit,
    move: movement.Move,
    deploying: Deploying,
    terms: arrival.Terms,
    rule: movement_rules.EndRule,
) movement.Error!movement.Judged {
    const base = arrival.baseAt(reader.view, unit.id, move.to, move.facing);
    const distance = terms.enemy_distance_more_than;
    if (arrival.baseNearEnemy(reader.view, unit.owner, base, distance)) {
        return problemOf(.end_illegal);
    }
    const budget = speedOf(reader, unit.id) orelse return problemOf(.no_way);
    const entry = try entryFor(reader, unit, deploying) orelse return problemOf(.no_way);
    const placed = try stagedOn(reader, unit.id, move.leader, entry, false, move.facing);
    const sent: command.Command.UnitPath = .{
        .unit = unit.id,
        .to = move.to,
        .waypoints = move.waypoints orelse &.{},
        .leader = move.leader,
        .from = deploying.from,
        .via = deploying.via,
        .facing = move.facing,
    };
    const route = try moving.leaderPathIn(reader.arena, &placed.staged, sent, rule, budget);
    switch (route) {
        .path => |path| return legalOf(placed, rule, path),
        .rejected => |rejection| return problemOf(switch (rejection) {
            .path_blocked => .blocked,
            .path_too_long => .too_far,
            else => .end_illegal,
        }),
    }
}

fn setJudged(
    reader: *const Reader,
    unit: *const Unit,
    move: movement.Move,
    deploying: Deploying,
    terms: arrival.Terms,
    rule: movement_rules.EndRule,
) movement.Error!movement.Judged {
    const view = reader.view;
    if (move.waypoints != null and move.waypoints.?.len > 0) return problemOf(.end_illegal);
    const site: Site = .{
        .reader = reader,
        .unit = unit,
        .reach = .{
            .unit = unit.id,
            .via = deploying.via,
            .leader = move.leader,
            .facing = move.facing,
        },
        .zones = rule.deploy,
    };
    if (!inRange(site, terms, move.to)) return problemOf(.too_far);
    const base = site.base(move.to);
    if (arrival.baseNearEnemy(view, unit.owner, base, terms.enemy_distance_more_than)) {
        return problemOf(.end_illegal);
    }
    const at: followers.Entry = .{ .from = move.to, .edge = null };
    const placed = try stagedOn(reader, unit.id, move.leader, at, true, move.facing);
    if (!movement_rules.modelEndpointLegal(&placed.staged.obstacles, rule, move.to)) {
        return problemOf(.end_illegal);
    }
    const path = try reader.arena.dupe(Point, &.{ move.to, move.to });
    return legalOf(placed, rule, path);
}

/// The Leading Model's Base at `to` is where the way says it may be set.
fn inRange(site: Site, terms: arrival.Terms, to: Point) bool {
    const view = site.reader.view;
    const circle = site.base(to);
    switch (site.reach.via) {
        .place_from_entry_edge => {
            const distance = terms.place orelse return false;
            return arrival.nearOwnEntryEdge(view, site.unit.id, to, distance);
        },
        .place_from, .entry_unit => |from| {
            const anchor = view.findUnit(from.unit).?;
            return arrival.nearAnyModel(anchor, circle, terms.place orelse return false);
        },
        .faction_indicator => |indicator| {
            const token = ownIndicator(view, site.unit, indicator.token) orelse return false;
            return geometry.inBaseContact(circle, token.circle);
        },
        .entry_edge, .table_edge => unreachable,
    }
}

fn ownIndicator(view: *const GameView, unit: *const Unit, id: u16) ?Token {
    const token = view.findToken(id) orelse return null;
    if (token.kind != .faction_indicator or token.owner != unit.owner) return null;
    return token.*;
}

fn edgesShading(site: Site, terms: arrival.Terms) movement.Error!shading.Shading {
    const reader = site.reader;
    const view = reader.view;
    const arena = reader.arena;
    const grid = try Grid.init(arena, &view.map, .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 0 }, 0);
    if (terms.place != null) return grid.shading();
    const budget = speedOf(reader, site.unit.id) orelse return grid.shading();
    if (budget > shading.shading_distance_max) return error.DistanceTooLong;
    const stretches = if (site.reach.via == .entry_edge)
        try deploy.edgesOf(arena, view, site.unit.owner)
    else
        try deploy.segmentsOf(arena, view, site.unit.owner);
    if (stretches.len == 0) return grid.shading();
    return try reachShading(site, terms, stretches, budget);
}

/// '#' for each cell a Deploy over one of `stretches` reaches within `budget`.
fn reachShading(
    site: Site,
    terms: arrival.Terms,
    stretches: []const Segment,
    budget: u32,
) movement.Error!shading.Shading {
    const reader = site.reader;
    var low = stretches[0].a;
    var high = low;
    for (stretches) |stretch| {
        for ([_]Point{ stretch.a, stretch.b }) |point| {
            low = .{ .x = @min(low.x, point.x), .y = @min(low.y, point.y) };
            high = .{ .x = @max(high.x, point.x), .y = @max(high.y, point.y) };
        }
    }
    const grid = try Grid.init(reader.arena, &reader.view.map, low, high, @intCast(budget));
    for (stretches) |stretch| {
        const entry = edgeEntry(reader, site.unit.id, stretch);
        const placed = try site.staged(entry, false);
        const obstacles = &placed.staged.obstacles;
        const found = try geometry.reach.reachFromEntryEdge(reader.arena, obstacles, budget);
        for (grid.cells, 0..) |*cell, index| {
            if (cell.* == '#') continue;
            const end = grid.centre(index);
            if (!geometry.reach.reachable(&found, end)) continue;
            if (site.nearEnemy(end, terms)) continue;
            if (movement_rules.modelEndpointLegal(obstacles, site.rule(), end)) cell.* = '#';
        }
    }
    return grid.shading();
}

/// A Deploy out of an own Unit's Base: it starts in Base contact with it, on its level, and goes
/// straight on.
// ponytail: straight leg only, as checkDeploy's start; misses spots round a wall.
fn anchorShading(site: Site, terms: arrival.Terms) movement.Error!shading.Shading {
    const reader = site.reader;
    const view = reader.view;
    const anchor = view.findUnit(site.reach.via.entry_unit.unit).?;
    const budget = speedOf(reader, site.unit.id) orelse return emptyOf(site);
    if (budget > shading.shading_distance_max) return error.DistanceTooLong;
    const radius = site.radius();
    const board = try reader.scratch.?.boardOf(view);
    const at: followers.Entry = .{ .from = anchor.models[0].position, .edge = null };
    const placed = try site.staged(at, false);
    const obstacles = &placed.staged.obstacles;
    const grid = try spanGrid(site, anchor.models, @intCast(budget));
    for (grid.cells, 0..) |*cell, index| {
        const end = grid.centre(index);
        const start = deploy.contact(anchor, radius, end);
        if (!scene.onBattlefield(&view.map, start)) continue;
        const entering = arrival.baseAt(view, site.unit.id, start, null);
        if (!arrival.nearAnyModel(anchor, entering, 0)) continue;
        if (!arrival.levelWith(reader, board, anchor, entering)) continue;
        if (geometry.int_math.lengthFloor(start, end) > budget) continue;
        if (site.nearEnemy(end, terms)) continue;
        if (!geometry.traverse.legClear(obstacles, start, end)) continue;
        if (movement_rules.modelEndpointLegal(obstacles, site.rule(), end)) cell.* = '#';
    }
    return grid.shading();
}

/// A PLACE (X) from an Entry Edge or a Unit: the Base is Wholly Within X of it.
fn areaShading(site: Site, distance: i32, terms: arrival.Terms) movement.Error!shading.Shading {
    const sources = try sourcesOf(site);
    const span = std.math.clamp(distance, 0, shading.shading_distance_max) + anchorReach(site);
    if (sources.len == 0) return emptyOf(site);
    const grid = try boxGrid(site, sources, span);
    const at: followers.Entry = .{ .from = sources[0].a, .edge = null };
    const placed = try site.staged(at, true);
    for (grid.cells, 0..) |*cell, index| {
        const end = grid.centre(index);
        if (!inRange(site, terms, end)) continue;
        if (site.nearEnemy(end, terms)) continue;
        if (site.legal(placed, end)) cell.* = '#';
    }
    return grid.shading();
}

/// Base contact with a Unit or a Faction Indicator is a ring thinner than a cell: a cell is open
/// when the spot checkDeploy pulls it onto is within a cell of it and legal.
fn ringShading(site: Site, terms: arrival.Terms) movement.Error!shading.Shading {
    const sources = try sourcesOf(site);
    if (sources.len == 0) return emptyOf(site);
    const radius = site.radius();
    const grid = try boxGrid(site, sources, ringSpan(site, radius));
    const at: followers.Entry = .{ .from = sources[0].a, .edge = null };
    const placed = try site.staged(at, true);
    for (grid.cells, 0..) |*cell, index| {
        const end = grid.centre(index);
        const spot = pulled(site, radius, end) orelse continue;
        if (geometry.int_math.lengthFloor(spot, end) > shading.cell_step) continue;
        if (!inRange(site, terms, spot)) continue;
        if (site.nearEnemy(spot, terms)) continue;
        if (site.legal(placed, spot)) cell.* = '#';
    }
    return grid.shading();
}

/// Where checkDeploy sets the Leading Model for a spot asked at `end`: in contact.
fn pulled(site: Site, radius: i32, end: Point) ?Point {
    const view = site.reader.view;
    switch (site.reach.via) {
        .faction_indicator => |indicator| {
            const token = ownIndicator(view, site.unit, indicator.token) orelse return null;
            return deploy.indicatorSpot(view, site.unit, token, radius, site.reach.facing, end);
        },
        .place_from, .entry_unit => |from| {
            return deploy.contact(view.findUnit(from.unit).?, radius, end);
        },
        .entry_edge, .table_edge, .place_from_entry_edge => unreachable,
    }
}

/// The widest Base of the Unit a Deploy is set from: a centre may lie that far out, less the
/// Leading Model's own, and Confirm measures Wholly Within from the anchor's edge.
fn anchorReach(site: Site) i32 {
    var apart: i32 = 0;
    switch (site.reach.via) {
        .place_from, .entry_unit => |from| {
            for (site.reader.view.findUnit(from.unit).?.models) |model| {
                apart = @max(apart, reader_file.circleOf(model).reach());
            }
        },
        else => {},
    }
    return apart;
}

/// How far from its source a ring of Base contact lies, and a cell more.
fn ringSpan(site: Site, radius: i32) i32 {
    const view = site.reader.view;
    const gap = geometry.limits.base_contact_gap_max;
    var apart: i32 = 0;
    switch (site.reach.via) {
        .faction_indicator => |indicator| {
            const token = view.findToken(indicator.token) orelse return 0;
            apart = token.circle.reach();
        },
        .place_from, .entry_unit => |from| {
            for (view.findUnit(from.unit).?.models) |model| {
                apart = @max(apart, reader_file.circleOf(model).reach());
            }
        },
        .entry_edge, .table_edge, .place_from_entry_edge => unreachable,
    }
    return apart + radius + gap + shading.cell_step;
}

/// What a PLACE or ring is measured from, as segments: the own Entry Edges, or points.
fn sourcesOf(site: Site) movement.Error![]const Segment {
    const view = site.reader.view;
    const arena = site.reader.arena;
    switch (site.reach.via) {
        .place_from_entry_edge => return deploy.edgesOf(arena, view, site.unit.owner),
        .place_from, .entry_unit => |from| {
            const models = view.findUnit(from.unit).?.models;
            const points = try arena.alloc(Segment, models.len);
            for (points, models) |*point, model| point.* = dot(model.position);
            return points;
        },
        .faction_indicator => |indicator| {
            const token = view.findToken(indicator.token) orelse return &.{};
            return arena.dupe(Segment, &.{.{ .a = token.circle.centre, .b = token.circle.centre }});
        },
        .entry_edge, .table_edge => unreachable,
    }
}

fn boxGrid(site: Site, sources: []const Segment, span: i32) movement.Error!Grid {
    const map = &site.reader.view.map;
    if (sources.len == 0) return emptyGrid(site.reader.arena, map);
    var low = sources[0].a;
    var high = low;
    for (sources) |source| {
        for ([_]Point{ source.a, source.b }) |point| {
            low = .{ .x = @min(low.x, point.x), .y = @min(low.y, point.y) };
            high = .{ .x = @max(high.x, point.x), .y = @max(high.y, point.y) };
        }
    }
    return Grid.init(site.reader.arena, map, low, high, span);
}

fn spanGrid(site: Site, models: []const Model, span: i32) movement.Error!Grid {
    const sources = try site.reader.arena.alloc(Segment, models.len);
    for (sources, models) |*source, model| source.* = dot(model.position);
    return boxGrid(site, sources, span);
}

fn emptyOf(site: Site) movement.Error!shading.Shading {
    const grid = try emptyGrid(site.reader.arena, &site.reader.view.map);
    return grid.shading();
}

/// One cell, closed: what a Deploy that goes nowhere shades.
fn emptyGrid(arena: Allocator, map: *const Battlefield) Allocator.Error!Grid {
    return Grid.init(arena, map, dot(.{ .x = 0, .y = 0 }).a, dot(.{ .x = 0, .y = 0 }).a, 0);
}

fn dot(point: Point) Segment {
    return .{ .a = point, .b = point };
}
