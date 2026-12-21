//! The Actions that move a Unit, and Hold (rules 8.4, 8.5 and 8.7.1). Each emits nothing when it
//! refuses. Whose turn it is, and which Actions the Phase offers, is the caller's.

const std = @import("std");
const GameView = @import("../game_view.zig").GameView;
const base_size = @import("../base_size.zig");
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const scene = @import("../query/scene.zig");
const statuses = @import("../statuses.zig");
const characteristics = @import("../rules/characteristics.zig");
const supply = @import("../rules/supply.zig");
const activation = @import("../flow/activation.zig");
const reactions = @import("../reactions.zig");
const followers = @import("followers.zig");
const displacement = @import("displacement.zig");
const casualties = @import("../attack/casualties.zig");
const abilities = @import("../abilities.zig");
const arrival = @import("../abilities/arrival.zig");
const ActionKind = @import("../action.zig").ActionKind;
const Command = @import("../command.zig").Command;
const Lookup = abilities.Lookup;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Model = @import("../unit.zig").Model;
const Unit = @import("../unit.zig").Unit;
const limits = geometry.limits;
const movement_rules = geometry.movement_rules;
const Point = geometry.Point;

/// Soft limit: waypoints one command may name; more are refused.
const units_per_inch = limits.units_per_inch;
/// The spacing of the ends searched before a Disengage may fail (R-063), in 1/100 inch.
const search_step_hundredths: i32 = limits.grid_step_hundredths;

pub const Route = union(enum) {
    /// Start to end, in the Exec's arena.
    path: []const Point,
    rejected: Rejection,
};

pub fn deploy(
    exec: *Exec,
    unit: ids.UnitId,
    path: Command.UnitPath,
) Exec.Error!?Rejection {
    if (deployProblem(exec, unit, path)) |rejection| return rejection;
    if (path.via != .entry_edge) return arrival.arrive(exec, unit, path);
    const found = exec.view().findUnit(unit).?;
    const refused = try deployMove(exec, unit, path, entryOf(exec.view(), found, path.from));
    if (refused) |rejection| return rejection;
    try arrival.entered(exec, unit, path.via);
    return null;
}

/// A Deploy move from `entry`, refused when null: up to the Unit's Speed, outside the enemy's
/// Zones of Influence. Then the Reactions to the Deploy are offered.
pub fn deployMove(
    exec: *Exec,
    unit: ids.UnitId,
    path: Command.UnitPath,
    entry: ?followers.Entry,
) Exec.Error!?Rejection {
    const found = exec.view().findUnit(unit).?;
    const reader = exec.reader();
    const budget = budgetOf(characteristics.speedInReserves(&reader, unit) orelse
        return .not_eligible_now);
    const zones = try enemyZones(exec.arena, exec.view(), found.owner) orelse
        return .not_eligible_now;
    const from = entry orelse return .deploy_refused;
    // FAQ: a Unit in Reserves has no working abilities, so only its player's cards answer.
    const rules = followers.rulesWith(&reader, unit);
    const entering = try followers.stageRuled(exec, unit, path.leader, from, rules);
    const staged = entering.turned(path.facing, path.follower_facings);
    const rejection = try reposition(exec, &staged, path, .{ .deploy = zones }, budget);
    if (rejection) |refused| return refused;
    // Its Reactions come once what it pushed aside is set.
    try displacement.displace(exec, unit, path.leader, .deployed);
    return null;
}

/// A Unit in Reserves set down, not moved: the Leading Model at `path.to`, the others around
/// it, outside the enemy's Zones of Influence and Engagement Range. Then the Reactions to the
/// Deploy are offered.
pub fn deploySet(exec: *Exec, unit: ids.UnitId, path: Command.UnitPath) Exec.Error!?Rejection {
    // Set, not moved: there is no way to name.
    if (path.waypoints.len > 0) return .end_illegal;
    const found = exec.view().findUnit(unit).?;
    const zones = try enemyZones(exec.arena, exec.view(), found.owner) orelse
        return .not_eligible_now;
    const rule: movement_rules.EndRule = .{ .deploy = zones };
    const arriving = try followers.stageArrival(exec, unit, path.leader, path.to);
    const staged = arriving.turned(path.facing, path.follower_facings);
    if (!movement_rules.modelEndpointLegal(&staged.obstacles, rule, path.to)) {
        const in_zone = movement_rules.moveEndpointLegal(&staged.obstacles, path.to);
        return if (in_zone) .in_zone_of_influence else .end_illegal;
    }
    const line = try exec.arena.dupe(Point, &.{ path.to, path.to });
    const outcome = try followers.placeAll(exec, &staged, .{
        .path = line,
        .rule = rule,
        .manual = path.followers,
    });
    if (outcome == .rejected) return outcome.rejected;
    try reactions.offer(exec, .{ .unit_deployed = .{ .unit = unit } });
    return null;
}

/// What every Deploy asks before looking at where the Unit comes in.
pub fn deployProblem(exec: *Exec, unit: ids.UnitId, path: Command.UnitPath) ?Rejection {
    const found = exec.view().findUnit(unit) orelse return .unit_not_found;
    if (found.deployed or found.destroyed) return .not_eligible_now;
    const model_count = found.modelCount();
    if (path.leader >= model_count) return .end_illegal;
    if (!boardHasRoom(exec, model_count)) return .deploy_refused;
    const reader = exec.reader();
    if (supply.availableSupply(&reader, found.owner)) |available| {
        if (supply.poolSupply(&reader, unit) > available) return .not_enough_supply;
    }
    return pointsProblem(exec, path);
}

pub fn move(
    exec: *Exec,
    unit: ids.UnitId,
    path: Command.UnitPath,
) Exec.Error!?Rejection {
    return unengagedMove(exec, unit, path, .{ .action = .move });
}

pub fn run(exec: *Exec, unit: ids.UnitId, path: Command.UnitPath) Exec.Error!?Rejection {
    return unengagedMove(exec, unit, path, .{ .action = .run });
}

/// A Move of at most `distance_max` (1/100 inch) in place of the Unit's Speed.
pub fn moveWithin(
    exec: *Exec,
    unit: ids.UnitId,
    path: Command.UnitPath,
    distance_max: u32,
) Exec.Error!?Rejection {
    return unengagedMove(exec, unit, path, .{
        .action = .move,
        .distance = @min(distance_max, limits.distance_query_max),
    });
}

/// A failed Disengage (R-063) removes the Leading Model and ends the Activation.
pub fn disengage(exec: *Exec, unit: ids.UnitId, path: Command.UnitPath) Exec.Error!?Rejection {
    if (moverProblem(exec, unit, path)) |rejection| return rejection;
    const reader = exec.reader();
    if (!reader.engaged(unit)) return .unit_not_engaged;
    // Judged where the Unit stands now (rules 8.5.4).
    const penalty = !supply.tacticalMass(&reader, unit);
    const budget = budgetOf(characteristics.speed(&reader, unit) orelse return .not_eligible_now);
    const standing = try followers.stage(exec, unit, path.leader, null);
    const staged = standing.turned(path.facing, path.follower_facings);
    const stays = std.meta.eql(path.to, staged.start());
    if (stays and !movement_rules.moveEndpointLegal(&staged.obstacles, path.to)) {
        const start = staged.start();
        if (try hasLegalEnd(exec.arena, &staged.obstacles, start, budget)) return .end_illegal;
        try statuses.remove(exec, unit, .burrowed);
        try casualties.destroy(exec, unit, &.{path.leader}, false);
        // Ends once the windows these opened are answered, so it is still this player's turn.
        try activation.endAfterAction(exec, unit);
        return null;
    }
    if (try reposition(exec, &staged, path, .move, budget)) |rejection| return rejection;
    try exec.emit(.{ .disengaged = .{ .unit = unit, .penalty = penalty } });
    try followers.moveEnded(exec, unit, path.leader, .disengage);
    return null;
}

/// The Unit does nothing; marking it Activated is the caller's.
pub fn hold(exec: *Exec, unit: ids.UnitId) Exec.Error!?Rejection {
    const found = exec.view().findUnit(unit) orelse return .unit_not_found;
    if (!found.onBattlefield()) return .unit_in_reserves;
    return null;
}

const Unengaged = struct {
    action: ActionKind,
    /// In place of the Speed, in 1/100 inch.
    distance: ?u32 = null,
};

fn unengagedMove(
    exec: *Exec,
    unit: ids.UnitId,
    path: Command.UnitPath,
    how: Unengaged,
) Exec.Error!?Rejection {
    if (moverProblem(exec, unit, path)) |rejection| return rejection;
    const reader = exec.reader();
    if (reader.engaged(unit)) return .unit_engaged;
    // R-052: going nowhere is a Hold, unless it turns the Leading Model (R-192).
    if (holds(&reader.unit(unit).models[path.leader], path)) return null;
    // A Unit with no Speed cannot Move, whatever distance it is given.
    const speed = characteristics.speed(&reader, unit) orelse return .not_eligible_now;
    const rules = followers.rulesWith(&reader, unit);
    const standing = try followers.stageRuled(exec, unit, path.leader, null, rules);
    const staged = standing.turned(path.facing, path.follower_facings);
    const budget = how.distance orelse budgetOf(speed);
    if (try reposition(exec, &staged, path, .move, budget)) |rejection| return rejection;
    try followers.moveEnded(exec, unit, path.leader, how.action);
    return null;
}

/// The move goes nowhere and turns nothing: a round Base has no facing to turn.
fn holds(leader: *const Model, path: Command.UnitPath) bool {
    if (!std.meta.eql(path.to, leader.position)) return false;
    const named = path.facing orelse return true;
    return leader.base == .circle or named == leader.facing;
}

/// The Leading Model's way, then everything that follows from it.
fn reposition(
    exec: *Exec,
    staged: *const followers.Staged,
    command: Command.UnitPath,
    rule: movement_rules.EndRule,
    budget: u32,
) Exec.Error!?Rejection {
    const path = switch (try leaderPath(exec, staged, command, rule, budget)) {
        .path => |path| path,
        .rejected => |rejection| return rejection,
    };
    const outcome = try followers.placeAll(exec, staged, .{
        .path = path,
        .rule = rule,
        .manual = command.followers,
        .removes_out_of_coherency = command.remove_out_of_coherency,
    });
    return switch (outcome) {
        .placed => null,
        .rejected => |rejection| rejection,
    };
}

pub fn leaderPath(
    exec: *Exec,
    staged: *const followers.Staged,
    command: Command.UnitPath,
    rule: movement_rules.EndRule,
    budget: u32,
) Exec.Error!Route {
    return leaderPathIn(exec.arena, staged, command, rule, budget);
}

/// `leaderPath` without an Exec, for a query.
pub fn leaderPathIn(
    arena: std.mem.Allocator,
    staged: *const followers.Staged,
    command: Command.UnitPath,
    rule: movement_rules.EndRule,
    budget: u32,
) std.mem.Allocator.Error!Route {
    const obstacles = &staged.obstacles;
    const start = staged.start();
    // R-040: only the end must stand clear of walls; the way there may cross low ones.
    if (!movement_rules.modelEndpointLegal(obstacles, rule, command.to)) {
        const in_zone = rule == .deploy and
            movement_rules.moveEndpointLegal(obstacles, command.to);
        return .{ .rejected = if (in_zone) .in_zone_of_influence else .end_illegal };
    }
    if (command.waypoints.len > 0) {
        const waypoints = command.waypoints;
        switch (geometry.traverse.checkPath(obstacles, start, waypoints, command.to)) {
            .blocked_leg => return .{ .rejected = .path_blocked },
            .ok => |length| if (length > budget) return .{ .rejected = .path_too_long },
        }
        const parts: []const []const Point = &.{ &.{start}, waypoints, &.{command.to} };
        return .{ .path = try std.mem.concat(arena, Point, parts) };
    }
    // R-080: with no waypoints, the shortest path from `start` is used (a Deploy's start is the
    // point the command names, touching the Entry Edge).
    const found = geometry.paths.shortestPath(
        arena,
        obstacles,
        start,
        command.to,
        budget,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TooComplex => return .{ .rejected = .path_blocked },
    };
    if (found) |path| return .{ .path = path.points };
    const straight = geometry.int_math.lengthFloor(start, command.to);
    return .{ .rejected = if (straight > budget) .path_too_long else .path_blocked };
}

/// Whether the Leading Model at `start` can end anywhere legal within `budget`, tried 0.25 inches
/// apart. A search too complex to make counts as a way out, so that it cannot cost a Model.
pub fn hasLegalEnd(
    arena: std.mem.Allocator,
    obstacles: *const geometry.obstacles.Obstacles,
    start: Point,
    budget: u32,
) std.mem.Allocator.Error!bool {
    const reach = geometry.reach.reachFrom(arena, obstacles, start, budget) catch |err|
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.TooComplex => return true,
        };
    const steps: i32 = @intCast(budget / @as(u32, search_step_hundredths));
    var row = -steps;
    while (row <= steps) : (row += 1) {
        var column = -steps;
        while (column <= steps) : (column += 1) {
            const end: Point = .{
                .x = start.x + column * search_step_hundredths,
                .y = start.y + row * search_step_hundredths,
            };
            if (!scene.onBattlefield(obstacles.board.battlefield, end)) continue;
            if (!geometry.reach.reachable(&reach, end)) continue;
            if (movement_rules.moveEndpointLegal(obstacles, end)) return true;
        }
    }
    return false;
}

/// What Move, Run and Disengage ask of the command before looking at the board.
fn moverProblem(exec: *const Exec, unit: ids.UnitId, path: Command.UnitPath) ?Rejection {
    const found = exec.view().findUnit(unit) orelse return .unit_not_found;
    if (!found.onBattlefield()) return .unit_in_reserves;
    if (path.leader >= found.models.len) return .end_illegal;
    // Only a Deploy comes in from somewhere.
    if (path.via != .entry_edge) return .not_eligible_now;
    // Part 11, SIEGE MODE: no Move, Disengage or Run. R-202: an ability's Move included.
    if (found.statuses.siege_mode) return .not_eligible_now;
    return pointsProblem(exec, path);
}

/// The command's points come from a client: the geometry only takes points on the battlefield.
pub fn pointsProblem(exec: *const Exec, path: Command.UnitPath) ?Rejection {
    const map = &exec.view().map;
    if (path.waypoints.len > limits.waypoint_count_max) return .waypoints_too_many;
    if (followers.facingsMismatch(path.followers, path.follower_facings)) return .end_illegal;
    if (!scene.onBattlefield(map, path.to)) return .end_illegal;
    for (path.waypoints) |point| {
        if (!scene.onBattlefield(map, point)) return .path_blocked;
    }
    return null;
}

fn budgetOf(speed_inches: u8) u32 {
    return @min(@as(u32, speed_inches) * units_per_inch, limits.distance_query_max);
}

fn boardHasRoom(exec: *const Exec, model_count: u8) bool {
    if (model_count > limits.unit_model_count_max) return false;
    var on_board: usize = model_count;
    for (exec.view().units) |unit| {
        if (unit.onBattlefield()) on_board += unit.models.len;
    }
    return on_board <= limits.board_model_count_max;
}

/// The Zones of Influence of the other player's Entry Edges; null before the cards are set.
pub fn enemyZones(
    arena: std.mem.Allocator,
    view: *const GameView,
    owner: ids.PlayerId,
) std.mem.Allocator.Error!?[]const geometry.measure.Zone {
    const card = content.deploymentCard(view.rules_version, view.deployment orelse return null);
    const colour = view.players[1 - owner].colour orelse return null;
    var zones: std.ArrayList(geometry.measure.Zone) = .empty;
    for (card.entry_edges) |edge| {
        if (edge.colour != colour) continue;
        const depth = card.zone_of_influence_depth_inches;
        try zones.append(arena, geometry.measure.zoneOfInfluence(&view.map, edge, depth));
    }
    return zones.items;
}

/// The own Entry Edge a Base centred on `from` touches from outside (R-033).
pub fn entryOf(view: *const GameView, unit: *const Unit, from: ?Point) ?followers.Entry {
    const point = from orelse return null;
    const card = content.deploymentCard(view.rules_version, view.deployment orelse return null);
    const colour = view.players[unit.owner].colour orelse return null;
    const profile = content.unitProfile(view.rules_version, unit.profile);
    const radius = base_size.baseOf(profile).reach();
    for (card.entry_edges) |edge| {
        if (edge.colour != colour) continue;
        const stretch = geometry.measure.entryStretch(&view.map, edge);
        if (entryAlong(stretch, radius, point)) |entry| return entry;
    }
    return null;
}

/// Coming in across `stretch` of the battlefield's edge, with the Leading Model's Base, of
/// `radius`, centred on `from` and touching it from outside (R-033).
pub fn entryAlong(stretch: geometry.Segment, radius: i32, from: Point) ?followers.Entry {
    const line = geometry.measure.startLine(stretch, radius);
    if (from.x < line.a.x or from.x > line.b.x) return null;
    if (from.y < line.a.y or from.y > line.b.y) return null;
    return .{ .from = from, .edge = stretch };
}

test "a Deploy enters with the whole Base outside, at its reach (R-033)" {
    const stretch: geometry.Segment = .{ .a = .{ .x = 100, .y = 0 }, .b = .{ .x = 900, .y = 0 } };
    const oval: geometry.Base = .{ .oval = .{ .radius = 100, .half_spine = 200 } };
    const out: Point = .{ .x = 500, .y = -oval.reach() };
    try std.testing.expect(entryAlong(stretch, oval.reach(), out) != null);
    // Its width alone would leave the tip across the edge.
    try std.testing.expect(entryAlong(stretch, 100, out) == null);
}

test {
    _ = @import("movement_test.zig");
    _ = @import("movement_rules_test.zig");
}
