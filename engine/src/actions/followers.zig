//! Repositioning a Unit (rules 8.5.3): the Leading Model goes along its path, the Followers are
//! set around it, and what that costs (Grass, Models with no position, BURROWED) follows.

const std = @import("std");
const assert = std.debug.assert;
const abilities = @import("../abilities.zig");
const casualties = @import("../attack/casualties.zig");
const characteristics = @import("../rules/characteristics.zig");
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const scene = @import("../query/scene.zig");
const reactions = @import("../reactions.zig");
const statuses = @import("../statuses.zig");
const ActionKind = @import("../action.zig").ActionKind;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const GameView = @import("../game_view.zig").GameView;
const Rejection = @import("../rejection.zig").Rejection;
const Model = @import("../unit.zig").Model;
const Unit = @import("../unit.zig").Unit;
const place_followers = geometry.place_followers;
const movement_rules = geometry.movement_rules;
const Board = geometry.Board;
const Circle = geometry.Circle;
const Obstacles = geometry.obstacles.Obstacles;
const Point = geometry.Point;
const Spot = place_followers.Spot;

/// Where a Deploying Unit comes in.
pub const Entry = struct {
    /// The Leading Model's centre, its Base touching `edge` from outside (R-033).
    from: Point,
    edge: geometry.Segment,
};

/// How a Unit's abilities change its moves (`Question.movement_rules` and `.coherency`).
pub const Rules = struct {
    movement: characteristics.MovementRules,
    /// Horizontal, in 1/100 inch.
    coherency_distance: i32 = geometry.limits.coherency_distance,
};

/// A Unit about to be repositioned: nothing has been emitted yet.
pub const Staged = struct {
    /// As it moves: without BURROWED; a Deploying one has every Model on `Entry.from`.
    unit: Unit,
    leader: ids.ModelIndex,
    /// The Leading Model's. Its board leaves out `removable`.
    obstacles: Obstacles,
    deploying: bool,
    /// Terrain the Unit crushes (Large): gone once the Leading Model passes through it or any
    /// Model ends on it.
    removable: geometry.TerrainMask = 0,
    /// A Move or Run leaves the Unit BURROWED (Tunneling Claws).
    keeps_burrowed: bool = false,

    pub fn start(staged: *const Staged) Point {
        return staged.unit.models[staged.leader].position;
    }
};

pub const Request = struct {
    /// The Leading Model's, start to end, already checked; allocated in the Exec's arena.
    path: []const Point,
    rule: movement_rules.EndRule,
    goal: place_followers.Goal = .keep_shape,
    /// Positions by follower order; empty places them automatically (R-001).
    manual: []const Point = &.{},
};

pub const PlaceOutcome = union(enum) {
    placed,
    /// Nothing was emitted.
    rejected: Rejection,
};

const Checked = union(enum) {
    spots: []const Spot,
    rejected: Rejection,
};

/// What the Unit's passives and Effects say of how it moves.
pub fn rulesOf(reader: *const Reader, unit: ids.UnitId) Rules {
    return rulesWith(abilities.ability, reader, unit);
}

/// `rulesOf` with the abilities' code from `lookup`, so tests can supply their own.
pub fn rulesWith(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    unit: ids.UnitId,
) Rules {
    var movement: characteristics.Question = .{ .movement_rules = .{ .unit = unit } };
    characteristics.askWith(lookup, reader, unit, &movement);
    var coherency: characteristics.Question = .{ .coherency = .{ .unit = unit } };
    characteristics.askWith(lookup, reader, unit, &coherency);
    const distance = coherency.coherency.distance orelse geometry.limits.coherency_distance;
    return .{
        .movement = movement.movement_rules,
        .coherency_distance = std.math.clamp(distance, 0, geometry.limits.distance_query_max),
    };
}

/// `leader` names one of the Unit's Models. A Deploy gives `entry`; the caller has checked that
/// the board has room for its Models.
pub fn stage(
    exec: *Exec,
    id: ids.UnitId,
    leader: ids.ModelIndex,
    entry: ?Entry,
) Exec.Error!Staged {
    const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
    var rules = rulesOf(&reader, id);
    // Only a Move or Run keeps BURROWED, and their callers stage with `stageRuled`.
    rules.movement.keeps_burrowed = false;
    return stageRuled(exec, id, leader, entry, rules);
}

/// `stage`, moving by `rules`.
pub fn stageRuled(
    exec: *Exec,
    id: ids.UnitId,
    leader: ids.ModelIndex,
    entry: ?Entry,
    rules: Rules,
) Exec.Error!Staged {
    const view = try exec.arena.create(GameView);
    view.* = exec.view().*;
    var unit = view.findUnit(id).?.*;
    unit.statuses.burrowed = false;
    if (entry) |deploy| {
        unit.statuses.hidden = false;
        // Only a first arrival: a Unit back from Reserves keeps its Models, and a lost Shield.
        const profile = content.unitProfile(view.rules_version, unit.profile);
        if (unit.models.len == 0) unit.statuses.shielded = profile.shield != null;
        unit.models = try modelsAt(exec, &unit, deploy.from);
    }
    assert(leader < unit.models.len);
    view.units = try replaced(exec, view.units, unit);
    const whole = try boardOf(exec, view, if (entry != null) &unit else null);
    const removable = if (rules.movement.removes_size_max) |size_max|
        movement_rules.removableTerrain(whole, size_max)
    else
        0;
    // The Unit goes through what it crushes, and may end on it.
    const board = try exec.arena.create(Board);
    board.* = whole.*;
    board.present &= ~removable;
    const body = scene.bodyOf(view.rules_version, &unit, leader);
    const mover = moverOf(&unit, body, rules);
    const obstacles: Obstacles = if (entry) |deploy|
        try .buildFromEntryEdge(exec.arena, board, mover, deploy.edge)
    else
        try .build(exec.arena, board, mover, &.{});
    return .{
        .unit = unit,
        .leader = leader,
        .obstacles = obstacles,
        .deploying = entry != null,
        .removable = removable,
        .keeps_burrowed = rules.movement.keeps_burrowed,
    };
}

/// Sets the Followers and emits the whole repositioning, or refuses and emits nothing.
pub fn placeAll(exec: *Exec, staged: *const Staged, request: Request) Exec.Error!PlaceOutcome {
    const checked = if (request.manual.len > 0)
        try checkManual(exec, staged, request)
    else
        try placeAutomatically(exec, staged, request);
    const spots = switch (checked) {
        .spots => |spots| spots,
        .rejected => |rejection| return .{ .rejected = rejection },
    };
    if (staged.deploying) {
        try emitDeploy(exec, staged, request.path, spots);
    } else {
        try emitMove(exec, staged, request.path, spots);
    }
    // The other Actions' callers say when their move has ended.
    if (request.goal == .close_ranks) try moveEnded(exec, staged.unit.id, .close_ranks);
    return .placed;
}

/// The move has ended: Reactions and passives that wait on it are offered.
pub fn moveEnded(exec: *Exec, unit: ids.UnitId, action: ActionKind) Exec.Error!void {
    return moveEndedWith(abilities.ability, exec, unit, action);
}

pub fn moveEndedWith(
    comptime lookup: abilities.Lookup,
    exec: *Exec,
    unit: ids.UnitId,
    action: ActionKind,
) Exec.Error!void {
    // A Model lost on the way may have Destroyed the Unit.
    if (!exec.view().findUnit(unit).?.onBattlefield()) return;
    try reactions.offerWith(lookup, exec, .{ .move_ended = .{ .unit = unit, .action = action } });
}

fn moverOf(unit: *const Unit, body: geometry.Body, rules: Rules) geometry.obstacles.Mover {
    const asked = rules.movement;
    return .{
        .unit = unit.id,
        .owner = unit.owner,
        .radius = body.circle.radius,
        .size = body.size,
        .flying = body.flying,
        .gap_clearance = asked.gap_clearance,
        .passes_size_max = asked.passes_size_max,
        .ignores_access_points = asked.ignores_access_points,
        .through_units = asked.through_units,
        .coherency_distance = rules.coherency_distance,
    };
}

fn modelsAt(exec: *Exec, unit: *const Unit, from: Point) Exec.Error![]const Model {
    const profile = content.unitProfile(exec.view().rules_version, unit.profile);
    const radius = geometry.baseRadiusFromMillimetres(profile.base_diameter_mm);
    const models = try exec.arena.alloc(Model, unit.modelCount());
    @memset(models, .{
        .position = from,
        .base = .{ .circle = .{ .radius = radius } },
        .damage = 0,
    });
    return models;
}

fn replaced(exec: *Exec, units: []const Unit, unit: Unit) Exec.Error![]const Unit {
    const copy = try exec.arena.dupe(Unit, units);
    for (copy) |*held| {
        if (held.id == unit.id) held.* = unit;
    }
    return copy;
}

/// The view's board, with the Models of a Deploying Unit, which is not on it yet.
fn boardOf(exec: *Exec, view: *const GameView, arriving: ?*const Unit) Exec.Error!*const Board {
    const board = scene.load(exec.arena, view) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // The server's own view always loads.
        else => unreachable,
    };
    const unit = arriving orelse return board;
    const bodies = try exec.arena.alloc(geometry.Body, board.bodies.len + unit.models.len);
    @memcpy(bodies[0..board.bodies.len], board.bodies);
    for (bodies[board.bodies.len..], 0..) |*body, index| {
        body.* = scene.bodyOf(view.rules_version, unit, @intCast(index));
    }
    const whole = try exec.arena.create(Board);
    const models: Board = .init(board.battlefield, board.present, bodies);
    whole.* = models.withTokens(board.tokens);
    return whole;
}

fn placeAutomatically(exec: *Exec, staged: *const Staged, request: Request) Exec.Error!Checked {
    const placement = place_followers.placeFollowers(
        exec.arena,
        &staged.obstacles,
        request.rule,
        request.goal,
        staged.leader,
        request.path,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.DeployRefused => return .{ .rejected = .deploy_refused },
    };
    // Close Ranks may not Disengage (rules 8.8.1).
    if (!placement.engagement_kept) return .{ .rejected = .end_illegal };
    return .{ .spots = placement.spots };
}

/// R-081: each position is a legal end, and the Unit is In Coherency there.
fn checkManual(exec: *Exec, staged: *const Staged, request: Request) Exec.Error!Checked {
    const count = staged.unit.models.len;
    if (request.manual.len != count - 1) return .{ .rejected = .end_illegal };
    const obstacles = &staged.obstacles;
    const radius = obstacles.mover.radius;
    const circles = try exec.arena.alloc(Circle, count);
    const spots = try exec.arena.alloc(Spot, count - 1);
    circles[staged.leader] = .{ .centre = request.path[request.path.len - 1], .radius = radius };
    var next: usize = 0;
    for (circles, 0..) |*circle, model| {
        if (model == staged.leader) continue;
        const to = request.manual[next];
        if (!scene.onBattlefield(obstacles.board.battlefield, to)) {
            return .{ .rejected = .end_illegal };
        }
        if (!movement_rules.followerEndpointLegal(obstacles, request.rule, to)) {
            return .{ .rejected = .end_illegal };
        }
        circle.* = .{ .centre = to, .radius = radius };
        spots[next] = .{ .model = @intCast(model), .at = to, .in_coherency = true };
        next += 1;
    }
    if (anyOverlap(circles)) return .{ .rejected = .end_illegal };
    const after = try exec.arena.create(Board);
    after.* = movement_rules.boardAfterPath(obstacles.board, obstacles.mover, request.path);
    const through: []const ids.UnitId = switch (request.rule) {
        .charge => |targets| targets,
        .move, .deploy => &.{},
    };
    const links: Obstacles = try .build(exec.arena, after, obstacles.mover, through);
    if (!geometry.coherency.unitInCoherency(&links, circles, @intCast(staged.leader))) {
        return .{ .rejected = .not_in_coherency };
    }
    return .{ .spots = spots };
}

fn anyOverlap(circles: []const Circle) bool {
    for (circles, 0..) |circle, index| {
        for (circles[0..index]) |other| {
            if (geometry.circlesOverlap(circle, other)) return true;
        }
    }
    return false;
}

/// `unit_deployed` comes first: until it, a Closed Lists Unit may not be named (ADR-0012).
fn emitDeploy(
    exec: *Exec,
    staged: *const Staged,
    path: []const Point,
    spots: []const Spot,
) Exec.Error!void {
    var unit = staged.unit;
    const models = try exec.arena.dupe(Model, unit.models);
    models[staged.leader].position = path[path.len - 1];
    // A Deploy sets every Model or is refused.
    for (spots) |spot| models[spot.model].position = spot.at.?;
    unit.models = models;
    unit.deployed = true;
    unit.in_coherency = true;
    try exec.emit(.{ .unit_deployed = unit });
    try emitLeader(exec, staged, path);
    try removeGrass(exec, staged, path, spots);
    try removeCrushed(exec, staged, path, spots);
}

fn emitMove(
    exec: *Exec,
    staged: *const Staged,
    path: []const Point,
    spots: []const Spot,
) Exec.Error!void {
    const id = staged.unit.id;
    if (!staged.keeps_burrowed) try statuses.remove(exec, id, .burrowed);
    try emitLeader(exec, staged, path);
    var in_coherency = true;
    for (spots) |spot| {
        const to = spot.at orelse continue;
        if (!spot.in_coherency) in_coherency = false;
        try exec.emit(.{ .model_moved = .{ .unit = id, .model = spot.model, .to = to } });
    }
    try removeGrass(exec, staged, path, spots);
    try removeCrushed(exec, staged, path, spots);
    var lost: [geometry.limits.unit_model_count_max]ids.ModelIndex = undefined;
    var lost_count: usize = 0;
    for (spots) |spot| {
        if (spot.at != null) continue;
        lost[lost_count] = spot.model;
        lost_count += 1;
    }
    try casualties.destroy(exec, id, lost[0..lost_count], false);
    try exec.emit(.{ .coherency_set = .{ .unit = id, .in_coherency = in_coherency } });
}

fn emitLeader(exec: *Exec, staged: *const Staged, path: []const Point) Exec.Error!void {
    try exec.emit(.{ .leading_model_moved = .{
        .unit = staged.unit.id,
        .model = staged.leader,
        .path = path,
    } });
}

/// Grass the Leading Model passed over or any Model ends on is gone (rules 8.5.3).
fn removeGrass(
    exec: *Exec,
    staged: *const Staged,
    path: []const Point,
    spots: []const Spot,
) Exec.Error!void {
    const board = staged.obstacles.board;
    const mover = staged.obstacles.mover;
    var gone = board.present & ~movement_rules.boardAfterPath(board, mover, path).present;
    for (spots) |spot| {
        const centre = spot.at orelse continue;
        gone |= geometry.traverse.grassUnder(board, .{ .centre = centre, .radius = mover.radius });
    }
    try emitTerrainRemoved(exec, board, gone);
}

/// What the Unit crushed (Large) and the Force Fields and Walls the Leading Model went over.
fn removeCrushed(
    exec: *Exec,
    staged: *const Staged,
    path: []const Point,
    spots: []const Spot,
) Exec.Error!void {
    const board = staged.obstacles.board;
    const mover = staged.obstacles.mover;
    if (staged.removable != 0) {
        var whole = board.*;
        whole.present |= staged.removable;
        const removable = staged.removable;
        var gone = movement_rules.piecesCrossed(&whole, mover, removable, path);
        const end: Circle = .{ .centre = path[path.len - 1], .radius = mover.radius };
        gone |= movement_rules.piecesUnder(&whole, removable, end);
        for (spots) |spot| {
            const centre = spot.at orelse continue;
            const base: Circle = .{ .centre = centre, .radius = mover.radius };
            gone |= movement_rules.piecesUnder(&whole, removable, base);
        }
        try emitTerrainRemoved(exec, &whole, gone);
    }
    const crossed = movement_rules.forceFieldsCrossed(board, mover, path);
    for (board.tokens, 0..) |token, index| {
        if (crossed & (@as(geometry.board.TokenMask, 1) << @intCast(index)) == 0) continue;
        try exec.emit(.{ .token_removed = .{ .id = token.id } });
    }
}

fn emitTerrainRemoved(
    exec: *Exec,
    board: *const Board,
    gone: geometry.TerrainMask,
) Exec.Error!void {
    for (0..board.battlefield.terrain.len) |id| {
        if (gone & (@as(geometry.TerrainMask, 1) << @intCast(id)) == 0) continue;
        try exec.emit(.{ .terrain_removed = .{ .terrain = @intCast(id) } });
    }
}
