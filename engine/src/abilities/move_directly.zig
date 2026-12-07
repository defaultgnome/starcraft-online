//! A move Directly Towards or Away From something (rules 4.5), on a path the engine computes
//! (R-123): no player input. The Leading Model is the one nearest the target and goes the whole
//! distance it can (FAQ) along the straight line, going round what blocks it by the shortest
//! way; the rest of the Unit is set around it. Its end is the farthest legal point on that line
//! that a path no longer than the distance reaches, checked every quarter inch.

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
const Point = geometry.Point;

/// The spacing of the ends tried along the line, in 1/100 inch.
const search_step_hundredths = 25;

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
    const line = lineOf(exec.view(), unit, move) orelse return;
    const rules = followers.rulesWith(lookup, &reader, move.unit);
    const staged = try followers.stageRuled(exec, move.unit, line.leader, null, rules);
    const path = try farthestPath(exec, &staged, line, distance) orelse return;
    const outcome = try followers.placeAll(exec, &staged, .{ .path = path, .rule = .move });
    switch (outcome) {
        .placed => try followers.moveEndedWith(lookup, exec, move.unit, .move),
        // A Move with the keep-shape goal is never refused once its Leading Model has moved.
        .rejected => unreachable,
    }
}

const Line = struct {
    leader: ids.ModelIndex,
    start: Point,
    /// What the move is measured against.
    aim: Point,
    direction: Move.Direction,
};

/// The Leading Model and the point it moves towards or away from; null for a target that is not
/// on the battlefield or is where the Leading Model stands.
fn lineOf(view: *const GameView, unit: *const Unit, move: Move) ?Line {
    var best: ?Line = null;
    var best_distance: i64 = std.math.maxInt(i64);
    for (unit.models, 0..) |model, index| {
        const aim = aimFrom(view, model.position, move) orelse return null;
        const squared = int_math.distanceSquared(model.position, aim);
        if (squared >= best_distance) continue;
        best_distance = squared;
        best = .{
            .leader = @intCast(index),
            .start = model.position,
            .aim = aim,
            .direction = move.direction,
        };
    }
    const found = best orelse return null;
    if (std.meta.eql(found.start, found.aim)) return null;
    return found;
}

/// The target's Model physically closest to `from` (towards) or farthest (away), rules 4.5.
fn aimFrom(view: *const GameView, from: Point, move: Move) ?Point {
    switch (move.target) {
        .point => |point| return point,
        .model => |ref| {
            const target = view.findUnit(ref.unit) orelse return null;
            if (!target.onBattlefield() or ref.model >= target.models.len) return null;
            return target.models[ref.model].position;
        },
        .unit => |id| {
            const target = view.findUnit(id) orelse return null;
            if (!target.onBattlefield()) return null;
            var chosen: ?Point = null;
            var chosen_distance: i64 = 0;
            for (target.models) |model| {
                const squared = int_math.distanceSquared(from, model.position);
                const better = switch (move.direction) {
                    .towards => squared < chosen_distance,
                    .away => squared > chosen_distance,
                };
                if (chosen != null and !better) continue;
                chosen = model.position;
                chosen_distance = squared;
            }
            return chosen;
        },
        .marker, .card, .token, .edge => return null,
    }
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
