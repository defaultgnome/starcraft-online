//! A move Directly Towards or Away From something (rules 4.5), on a path the engine computes
//! (R-123): no player input. The Leading Model is the one with the shortest route to the target
//! and goes the whole distance it can (FAQ) along the straight line, going round what blocks it
//! by the shortest way; the rest of the Unit is set as close to the target as it can be In
//! Coherency (moving away, as far). The Leading Model's end is the farthest legal point on that
//! line that a path no longer than the distance reaches, checked every quarter inch.

const std = @import("std");
const command = @import("../command.zig");
const abilities = @import("../abilities.zig");
const followers = @import("../actions/followers.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const scene = @import("../query/scene.zig");
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("reader.zig").Reader;
const Unit = @import("../unit.zig").Unit;
const int_math = geometry.int_math;
const movement_rules = geometry.movement_rules;
const Circle = geometry.Circle;
const Point = geometry.Point;

/// The spacing of the ends tried along the line, in 1/100 inch.
const search_step_hundredths = geometry.limits.grid_step_hundredths;
const unreached = std.math.maxInt(u32);

pub const Move = struct {
    unit: ids.UnitId,
    /// What it moves towards or away from.
    target: command.Target,
    direction: Direction,
    /// In 1/100 inch.
    distance: i32,

    pub const Direction = enum { towards, away };
};

/// Does nothing when the Unit is not on the battlefield, is Engaged (R-123), or has no legal
/// end along the line.
pub fn moveDirectly(ctx: *Ctx, move: Move) Exec.Error!void {
    return moveDirectlyWith(abilities.ability, ctx, move);
}

/// `moveDirectly` with the abilities' code from `lookup`, so tests can supply their own.
pub fn moveDirectlyWith(comptime lookup: abilities.Lookup, ctx: *Ctx, move: Move) Exec.Error!void {
    const exec = ctx.exec;
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    const unit = exec.view().findUnit(move.unit) orelse return;
    if (!unit.onBattlefield() or reader.engaged(move.unit)) return;
    const distance_max = geometry.limits.distance_query_max;
    const distance: u32 = @intCast(std.math.clamp(move.distance, 0, distance_max));
    if (distance == 0) return;
    const rules = followers.rulesWith(lookup, &reader, move.unit);
    // The Unit's own Models are not in its way, so any Leading Model sees the same obstacles.
    const probe = try followers.stageRuled(exec, move.unit, 0, null, rules);
    const leader = try leaderOf(exec, &probe.obstacles, unit, move.target) orelse return;
    const line = lineOf(exec.view(), unit, leader, move) orelse return;
    const staged = if (leader == 0)
        probe
    else
        try followers.stageRuled(exec, move.unit, leader, null, rules);
    const path = try farthestPath(exec, &staged, line, distance) orelse return;
    const outcome = try followers.placeAll(exec, &staged, .{
        .path = path,
        .rule = .move,
        .goal = .{ .directly = .{ .aim = line.aim, .away = move.direction == .away } },
    });
    switch (outcome) {
        .placed => try followers.moveEndedWith(lookup, exec, move.unit, .move),
        // Only a Deploy or Close Ranks refuses once its Leading Model has moved.
        .rejected => unreachable,
    }
}

const Line = struct {
    start: Point,
    /// What the move is measured against.
    aim: Point,
    direction: Move.Direction,
};

/// The Model with the shortest route to the target (rules 4.5): to Base contact with its
/// nearest Model, or onto the named point. A Model whose straight distance is already no shorter
/// than the best route found is not searched. With no route found, the nearest Model leads.
fn leaderOf(
    exec: *Exec,
    obstacles: *const geometry.obstacles.Obstacles,
    unit: *const Unit,
    target: command.Target,
) Exec.Error!?ids.ModelIndex {
    var order: [geometry.limits.unit_model_count_max]Candidate = undefined;
    const count = unit.models.len;
    for (unit.models, 0..) |model, index| {
        const goal = goalOf(exec.view(), model.position, target) orelse return null;
        order[index] = .{
            .model = @intCast(index),
            .goal = goal,
            .straight = edgeDistance(model.position, obstacles.mover.radius, goal),
        };
    }
    std.mem.sort(Candidate, order[0..count], {}, Candidate.nearer);
    var best: ids.ModelIndex = order[0].model;
    var best_route: u32 = unreached;
    for (order[0..count]) |candidate| {
        if (candidate.straight >= best_route) break;
        const start = unit.models[candidate.model].position;
        const route = try routeLength(exec, obstacles, start, candidate.goal);
        if (route >= best_route) continue;
        best = candidate.model;
        best_route = route;
    }
    return best;
}

const Candidate = struct {
    model: ids.ModelIndex,
    goal: Circle,
    /// Edge to edge, a bound below the route.
    straight: u32,

    fn nearer(_: void, a: Candidate, b: Candidate) bool {
        if (a.straight != b.straight) return a.straight < b.straight;
        return a.model < b.model;
    }
};

fn edgeDistance(start: Point, radius: i32, goal: Circle) u32 {
    const centres = int_math.lengthFloor(start, goal.centre);
    const gap = @as(i64, centres) - radius - goal.radius;
    return @intCast(@max(gap, 0));
}

/// The shortest way to touch `goal` (or reach its centre, for a point); `unreached` when there
/// is none or the search is too complex.
fn routeLength(
    exec: *Exec,
    obstacles: *const geometry.obstacles.Obstacles,
    start: Point,
    goal: Circle,
) Exec.Error!u32 {
    const budget: u32 = geometry.limits.distance_query_max;
    const reach = geometry.reach.reachFrom(exec.arena, obstacles, start, budget) catch |err|
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.TooComplex => return unreached,
        };
    if (goal.radius == 0) return geometry.reach.reachDistance(&reach, goal.centre) orelse unreached;
    var shortest: u32 = unreached;
    const contact = geometry.contact_spots;
    for (0..contact.direction_count) |index| {
        const spot = contact.touching(goal, obstacles.mover.radius, @intCast(index));
        if (!scene.onBattlefield(obstacles.board.battlefield, spot)) continue;
        const length = geometry.reach.reachDistance(&reach, spot) orelse continue;
        shortest = @min(shortest, length);
    }
    return shortest;
}

/// The line from the Leading Model; null when the target is where it stands.
fn lineOf(view: *const GameView, unit: *const Unit, leader: ids.ModelIndex, move: Move) ?Line {
    const start = unit.models[leader].position;
    const aim = aimFrom(view, start, move) orelse return null;
    if (std.meta.eql(start, aim)) return null;
    return .{ .start = start, .aim = aim, .direction = move.direction };
}

/// The target's Model nearest `from`, or the named Model or point (radius 0); null when it is
/// not on the battlefield.
fn goalOf(view: *const GameView, from: Point, target: command.Target) ?Circle {
    switch (target) {
        .point => |point| return .{ .centre = point, .radius = 0 },
        .model => |ref| {
            const unit = view.findUnit(ref.unit) orelse return null;
            if (!unit.onBattlefield() or ref.model >= unit.models.len) return null;
            const model = unit.models[ref.model];
            return .{ .centre = model.position, .radius = model.base.circle.radius };
        },
        .unit => |id| {
            const unit = view.findUnit(id) orelse return null;
            if (!unit.onBattlefield()) return null;
            const centre = extremeModel(unit, from, .towards);
            return .{ .centre = centre, .radius = unit.models[0].base.circle.radius };
        },
        .marker, .card, .token, .edge => return null,
    }
}

/// The target's Model physically closest to `from` (towards) or farthest (away), rules 4.5.
fn aimFrom(view: *const GameView, from: Point, move: Move) ?Point {
    const goal = goalOf(view, from, move.target) orelse return null;
    return switch (move.target) {
        .unit => |id| extremeModel(view.findUnit(id).?, from, move.direction),
        else => goal.centre,
    };
}

fn extremeModel(unit: *const Unit, from: Point, direction: Move.Direction) Point {
    std.debug.assert(unit.models.len > 0);
    var chosen = unit.models[0].position;
    var chosen_distance = int_math.distanceSquared(from, chosen);
    for (unit.models[1..]) |model| {
        const squared = int_math.distanceSquared(from, model.position);
        const better = switch (direction) {
            .towards => squared < chosen_distance,
            .away => squared > chosen_distance,
        };
        if (!better) continue;
        chosen = model.position;
        chosen_distance = squared;
    }
    return chosen;
}

/// The path to the farthest legal end along the line, longest first.
fn farthestPath(
    exec: *Exec,
    staged: *const followers.Staged,
    line: Line,
    distance: u32,
) Exec.Error!?[]const Point {
    const obstacles = &staged.obstacles;
    const before = int_math.distanceSquared(line.start, line.aim);
    var along: i64 = distance;
    while (along > 0) : (along -= search_step_hundredths) {
        const end = pointAlong(line, along);
        if (!scene.onBattlefield(obstacles.board.battlefield, end)) continue;
        const after = int_math.distanceSquared(end, line.aim);
        const kept = switch (line.direction) {
            .towards => after <= before,
            .away => after >= before,
        };
        if (!kept) continue;
        if (!movement_rules.moveEndpointLegal(obstacles, end)) continue;
        const found = geometry.paths.shortestPath(
            exec.arena,
            obstacles,
            line.start,
            end,
            distance,
        ) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // Too complex to search: tried nearer.
            error.TooComplex => continue,
        };
        if (found) |path| return path.points;
    }
    return null;
}

/// `along` from the start on the line through the aim, beyond it or away from it.
fn pointAlong(line: Line, along: i64) Point {
    const dx: i64 = line.aim.x - line.start.x;
    const dy: i64 = line.aim.y - line.start.y;
    const length: i64 = int_math.lengthFloor(line.start, line.aim);
    std.debug.assert(length > 0);
    const sign: i64 = switch (line.direction) {
        .towards => 1,
        .away => -1,
    };
    return .{
        .x = line.start.x + @as(i32, @intCast(sign * @divFloor(dx * along, length))),
        .y = line.start.y + @as(i32, @intCast(sign * @divFloor(dy * along, length))),
    };
}
