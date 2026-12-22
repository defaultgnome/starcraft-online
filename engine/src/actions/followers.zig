//! Repositioning a Unit (rules 8.5.3): the Leading Model goes along its path, the Followers are
//! set around it, and what that costs (Grass, Models with no position, BURROWED) follows.

const std = @import("std");
const base_size = @import("../base_size.zig");
const assert = std.debug.assert;
const abilities = @import("../abilities.zig");
const artefact_hunt = @import("../missions/artefact_hunt.zig");
const displacement = @import("displacement.zig");
const fire_wall = @import("../abilities/fire_wall.zig");
const casualties = @import("../attack/casualties.zig");
const characteristics = @import("../rules/characteristics.zig");
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const notify = @import("../abilities/notify.zig");
const scene = @import("../query/scene.zig");
const reactions = @import("../reactions.zig");
const statuses = @import("../statuses.zig");
const ActionKind = @import("../action.zig").ActionKind;
const Exec = @import("../exec.zig").Exec;
const Scratch = @import("../query/Scratch.zig");
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const Allocator = std.mem.Allocator;
const Reader = @import("../abilities/reader.zig").Reader;
const GameView = @import("../game_view.zig").GameView;
const Rejection = @import("../rejection.zig").Rejection;
const Token = @import("../token.zig").Token;
const Trigger = @import("../trigger.zig").Trigger;
const Model = @import("../unit.zig").Model;
const Unit = @import("../unit.zig").Unit;
const place_followers = geometry.place_followers;
const movement_rules = geometry.movement_rules;
const Board = geometry.Board;
const Circle = geometry.Circle;
const Facing = geometry.Facing;
const Obstacles = geometry.obstacles.Obstacles;
const Mover = geometry.obstacles.Mover;
const Point = geometry.Point;
const Spot = place_followers.Spot;

/// Where a Deploying Unit comes in.
pub const Entry = struct {
    /// The Leading Model's centre, its Base touching `edge` from outside (R-033).
    from: Point,
    /// Null where the Unit comes in on the battlefield itself, at `from` (a Unit serving as the
    /// Entry Edge, or a PLACE from Reserves).
    edge: ?geometry.Segment,
};

pub const Rules = scene.MoveRules;
pub const rulesOf = scene.moveRulesOf;
pub const rulesWith = scene.moveRulesOf;

/// A Unit about to be repositioned: nothing has been emitted yet.
pub const Staged = struct {
    /// The view it was staged on: a copy with `unit` in it.
    view: *const GameView,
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
    /// The Unit is set down, not moved: only where it ends counts, and a carried Artefact is
    /// dropped first.
    set_directly: bool = false,

    /// Which way each Follower ends facing, by follower order; empty is the Leading Model's way
    /// (R-192).
    follower_facings: []const Facing = &.{},

    pub fn start(staged: *const Staged) Point {
        return staged.unit.models[staged.leader].position;
    }

    /// The Unit ending its move as `facing` and `follower_facings` say; null keeps the Leading
    /// Model's facing.
    pub fn turned(staged: Staged, facing: ?Facing, follower_facings: []const Facing) Staged {
        var copy = staged;
        copy.obstacles = staged.obstacles.faced(facing);
        copy.follower_facings = follower_facings;
        return copy;
    }
};

pub const Request = struct {
    /// The Leading Model's, start to end, already checked; allocated in the Exec's arena.
    path: []const Point,
    rule: movement_rules.EndRule,
    goal: place_followers.Goal = .keep_shape,
    /// Positions by follower order; empty places them automatically (R-001).
    manual: []const Point = &.{},
    /// Coherency is measured from this circle, as if it were the Leading Model (a token that
    /// stands in for it), and the Models are placed by hand even when there are no Followers.
    coherent_with: ?Circle = null,
    /// Hand placement: a Follower not In Coherency gets no spot, so is removed, instead of the
    /// placement being refused (R-201). Not with `coherent_with`.
    removes_out_of_coherency: bool = false,
};

pub const PlaceOutcome = union(enum) {
    placed,
    /// Nothing was emitted.
    rejected: Rejection,
};

pub const Checked = union(enum) {
    spots: []const Spot,
    rejected: Rejection,
};

/// `leader` names one of the Unit's Models. A Deploy gives `entry`; the caller has checked that
/// the board has room for its Models.
pub fn stage(
    exec: *Exec,
    id: ids.UnitId,
    leader: ids.ModelIndex,
    entry: ?Entry,
) Exec.Error!Staged {
    const reader = exec.reader();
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
    return stageOn(exec, view, unit, leader, entry, rules);
}

/// For a Unit set down rather than moved (PLACE): Gap Clearance and access points do not apply,
/// nothing is crushed and BURROWED stays. `without` is a token it is set on, which is to go.
pub fn stageSet(
    exec: *Exec,
    id: ids.UnitId,
    leader: ids.ModelIndex,
    without: ?u16,
) Exec.Error!Staged {
    const reader = exec.reader();
    return stageSetIn(&reader, &exec.scratch, id, leader, without) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // The server's own view always loads.
        else => unreachable,
    };
}

/// `stageSet` without an Exec, for a query. `scratch` is the staged view's own: it holds the
/// Board of the copy, which `reader.scratch` must not lose.
pub fn stageSetIn(
    reader: *const Reader,
    scratch: *Scratch,
    id: ids.UnitId,
    leader: ids.ModelIndex,
    without: ?u16,
) (Allocator.Error || scene.Error)!Staged {
    const view = try reader.arena.create(GameView);
    view.* = reader.view.*;
    var tokens: std.ArrayList(Token) = .empty;
    for (view.tokens) |token| {
        if (token.id != without) try tokens.append(reader.arena, token);
    }
    view.tokens = tokens.items;
    const rules = setRules(reader, id);
    const unit = view.findUnit(id).?.*;
    var staged = try stageIn(reader.arena, scratch, view, unit, leader, null, rules);
    staged.set_directly = true;
    return staged;
}

/// For a Unit in Reserves set down at `at` (a PLACE from Reserves), as `stageSet` sets one.
pub fn stageArrival(
    exec: *Exec,
    id: ids.UnitId,
    leader: ids.ModelIndex,
    at: Point,
) Exec.Error!Staged {
    const view = try exec.arena.create(GameView);
    view.* = exec.view().*;
    const entry: Entry = .{ .from = at, .edge = null };
    const unit = view.findUnit(id).?.*;
    const reader = exec.reader();
    var staged = try stageOn(exec, view, unit, leader, entry, setRules(&reader, id));
    staged.set_directly = true;
    return staged;
}

/// For a Unit not in the game yet (SUMMON, MORPH), with no Models, set down at `at` as
/// `stageArrival` sets one from Reserves.
pub fn stageNew(
    exec: *Exec,
    unit: Unit,
    leader: ids.ModelIndex,
    at: Point,
) Exec.Error!Staged {
    const reader = exec.reader();
    return stageNewIn(&reader, &exec.scratch, unit, leader, at) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // The server's own view always loads.
        else => unreachable,
    };
}

/// `stageNew` without an Exec, for a query; `scratch` as for `stageSetIn`.
pub fn stageNewIn(
    reader: *const Reader,
    scratch: *Scratch,
    unit: Unit,
    leader: ids.ModelIndex,
    at: Point,
) (Allocator.Error || scene.Error)!Staged {
    assert(reader.view.findUnit(unit.id) == null);
    assert(unit.models.len == 0);
    // A full board has no room to stage on; Confirm refuses it as `board_full`.
    if (reader.view.units.len >= geometry.limits.unit_count_max) return error.TooManyUnits;
    var on_board: usize = unit.model_count_starting;
    for (reader.view.units) |held| {
        if (held.onBattlefield()) on_board += held.models.len;
    }
    if (on_board > geometry.limits.board_model_count_max) return error.TooManyModels;
    const view = try reader.arena.create(GameView);
    view.* = reader.view.*;
    // Units ascend by id, and a new one has the highest.
    if (view.units.len > 0) assert(view.units[view.units.len - 1].id < unit.id);
    var units: std.ArrayList(Unit) = .empty;
    try units.appendSlice(reader.arena, view.units);
    try units.append(reader.arena, unit);
    view.units = units.items;
    const entry: Entry = .{ .from = at, .edge = null };
    var seen = reader.*;
    seen.view = view;
    const rules = setRules(&seen, unit.id);
    var staged = try stageIn(reader.arena, scratch, view, unit, leader, entry, rules);
    staged.set_directly = true;
    return staged;
}

/// Being set down is no move: Gap Clearance and access points do not apply, nothing is crushed
/// and BURROWED stays.
pub fn setRules(reader: *const Reader, id: ids.UnitId) Rules {
    var rules = rulesOf(reader, id);
    rules.movement.gap_clearance = 0;
    rules.movement.ignores_access_points = true;
    rules.movement.ends_level = true;
    rules.movement.removes_size_max = null;
    rules.movement.keeps_burrowed = true;
    return rules;
}

/// `view` is the arena's own copy; `staging` is the Unit as it is repositioned.
fn stageOn(
    exec: *Exec,
    view: *GameView,
    staging: Unit,
    leader: ids.ModelIndex,
    entry: ?Entry,
    rules: Rules,
) Exec.Error!Staged {
    return stageIn(exec.arena, &exec.scratch, view, staging, leader, entry, rules) catch |err|
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // The server's own view always loads.
            else => unreachable,
        };
}

/// `stageOn` without an Exec, for a query: the same staging of the Unit.
pub fn stageIn(
    arena: Allocator,
    scratch: *Scratch,
    view: *GameView,
    staging: Unit,
    leader: ids.ModelIndex,
    entry: ?Entry,
    rules: Rules,
) (Allocator.Error || scene.Error)!Staged {
    var unit = staging;
    if (entry) |deploy| {
        unit.statuses.hidden = false;
        // Only a first arrival: a Unit back from Reserves keeps its Models, and a lost Shield.
        const profile = content.unitProfile(view.rules_version, unit.profile);
        if (unit.models.len == 0) unit.statuses.shielded = profile.shield != null;
        unit.models = try modelsAt(arena, &unit, view.rules_version, deploy.from);
    }
    assert(leader < unit.models.len);
    view.units = try replaced(arena, view.units, unit);
    const whole = try boardOf(scratch, view, if (entry != null) &unit else null);
    const crushing = try scene.crushingBoard(scratch.arena, whole, rules);
    const board = crushing.board;
    const removable = crushing.removable;
    const body = scene.bodyOf(view.rules_version, &unit, leader);
    const mover = scene.moverOf(body, rules);
    const edge = if (entry) |deploy| deploy.edge else null;
    const obstacles: Obstacles = if (edge) |crossed|
        try .buildFromEntryEdge(arena, board, mover, crossed)
    else
        try .build(arena, board, mover, &.{});
    return .{
        .view = view,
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
    if (facingsMismatch(request.manual, staged.follower_facings)) {
        return .{ .rejected = .end_illegal };
    }
    const checked = if (request.manual.len > 0 or request.coherent_with != null)
        try checkManual(exec, staged, request)
    else
        try placeAutomatically(exec, staged, request);
    const spots = switch (checked) {
        .spots => |spots| spots,
        .rejected => |rejection| return .{ .rejected = rejection },
    };
    if (staged.deploying) {
        // A Deploy sets every Model; a Unit staged under the Move rule (a morph) may leave one.
        if (!allSet(spots)) return .{ .rejected = .end_illegal };
        try emitDeploy(exec, staged, request.path, spots);
    } else {
        if (staged.set_directly) {
            // R-095: under its first Model, whichever leads.
            try artefact_hunt.drop(exec, staged.unit.id, staged.unit.models[0].position);
        }
        try emitMove(exec, staged, request.path, spots);
    }
    // The other Actions' callers say when their move has ended.
    if (request.goal == .close_ranks) {
        try moveEnded(exec, staged.unit.id, staged.leader, .close_ranks);
    }
    return .placed;
}

/// The move has ended: Reactions and passives that wait on it are offered.
pub fn moveEnded(
    exec: *Exec,
    unit: ids.UnitId,
    leader: ids.ModelIndex,
    action: ActionKind,
) Exec.Error!void {
    // A Model lost on the way may have Destroyed the Unit.
    if (!exec.view().findUnit(unit).?.onBattlefield()) return;
    try displacement.displace(exec, unit, leader, .{ .move_ended = action });
}

/// What waits on the end of a move once what it pushed aside is set: Reactions and passives.
pub fn endMove(
    exec: *Exec,
    unit: ids.UnitId,
    leader: ids.ModelIndex,
    action: ActionKind,
) Exec.Error!void {
    // A Model lost on the way may have Destroyed the Unit.
    if (!exec.view().findUnit(unit).?.onBattlefield()) return;
    const ended: Trigger = .{ .move_ended = .{
        .unit = unit,
        .action = action,
        .leader = leader,
    } };
    try reactions.offer(exec, ended);
    try notify.notify(exec, ended);
}

fn modelsAt(
    arena: Allocator,
    unit: *const Unit,
    version: RulesVersion,
    from: Point,
) Allocator.Error![]const Model {
    const profile = content.unitProfile(version, unit.profile);
    const models = try arena.alloc(Model, unit.modelCount());
    @memset(models, .{
        .position = from,
        .base = base_size.baseOf(profile),
        .damage = 0,
    });
    return models;
}

fn replaced(arena: Allocator, units: []const Unit, unit: Unit) Allocator.Error![]const Unit {
    const copy = try arena.dupe(Unit, units);
    for (copy) |*held| {
        if (held.id == unit.id) held.* = unit;
    }
    return copy;
}

/// The view's board, with the Models of a Deploying Unit, which is not on it yet.
fn boardOf(
    scratch: *Scratch,
    view: *const GameView,
    arriving: ?*const Unit,
) (Allocator.Error || scene.Error)!*const Board {
    const board = try scratch.boardOf(view);
    const unit = arriving orelse return board;
    const bodies = try scratch.arena.alloc(
        geometry.Body,
        board.bodies.len + unit.models.len,
    );
    @memcpy(bodies[0..board.bodies.len], board.bodies);
    for (bodies[board.bodies.len..], 0..) |*body, index| {
        body.* = scene.bodyOf(view.rules_version, unit, @intCast(index));
    }
    const whole = try scratch.arena.create(Board);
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

fn checkManual(exec: *Exec, staged: *const Staged, request: Request) Exec.Error!Checked {
    const checked = try manualSpots(
        exec.arena,
        &staged.obstacles,
        staged.unit.models,
        staged.leader,
        request,
        staged.follower_facings,
    );
    const spots = switch (checked) {
        .spots => |spots| spots,
        .rejected => return checked,
    };
    const unplaced = try outOfPriority(exec.arena, &staged.obstacles, request, spots);
    if (unplaced.len > 0) return .{ .rejected = .charge_priority };
    return checked;
}

/// A facing for some Followers but not one each, or for Followers not placed by hand (R-192).
pub fn facingsMismatch(manual: []const Point, facings: []const Facing) bool {
    return facings.len != 0 and facings.len != manual.len;
}

/// R-217: every Model of a Unit being set is level with the others.
fn allLevel(board: *const Board, mover: Mover, set: []const Circle) bool {
    for (set) |circle| {
        // A Model is level with itself, so the whole set may be compared.
        if (!movement_rules.levelWithUnit(board, mover, set, circle)) return false;
    }
    return true;
}

/// R-081: each position is a legal end, and the Unit is In Coherency there. `models` are the
/// Unit's Models as they stand before the move. The web asks this before Confirm. `facings` are
/// the Followers' own end facings, by follower order, or none (R-192). With
/// `removes_out_of_coherency`, a Follower out of Coherency gets no spot and is not judged.
pub fn manualSpots(
    arena: std.mem.Allocator,
    obstacles: *const Obstacles,
    models: []const Model,
    leader: ids.ModelIndex,
    request: Request,
    facings: []const Facing,
) std.mem.Allocator.Error!Checked {
    const count = models.len;
    const removes = request.removes_out_of_coherency;
    assert(!removes or request.coherent_with == null);
    if (request.manual.len != count - 1) return .{ .rejected = .end_illegal };
    if (facingsMismatch(request.manual, facings)) return .{ .rejected = .end_illegal };
    const mover = obstacles.mover;
    const circles = try arena.alloc(Circle, count);
    const spots = try arena.alloc(Spot, count - 1);
    var illegal: geometry.coherency.Models = .empty;
    circles[leader] = mover.at(request.path[request.path.len - 1]);
    var next: usize = 0;
    for (circles, 0..) |*circle, model| {
        if (model == leader) continue;
        const to = request.manual[next];
        if (!scene.onBattlefield(obstacles.board.battlefield, to)) {
            return .{ .rejected = .end_illegal };
        }
        // A pinned Model is not moved: where it stands needs no new check (rules 8.8.1), and it
        // keeps its facing (R-192), so a different one named for it is refused.
        const pinned = isPinned(request.goal, @intCast(model));
        const stays = pinned and std.meta.eql(to, models[model].position);
        if (pinned and facings.len > 0 and facings[next] != models[model].facing) {
            return .{ .rejected = .end_illegal };
        }
        const kept: ?Facing = if (stays) models[model].facing else null;
        const own = obstacles.faced(if (facings.len > 0) facings[next] else kept);
        if (!stays and !movement_rules.followerEndpointLegal(&own, request.rule, to)) {
            illegal.set(model);
        }
        circle.* = own.mover.at(to);
        spots[next] = .{
            .model = @intCast(model),
            .at = to,
            .in_coherency = true,
            .facing = own.mover.facing,
        };
        next += 1;
    }
    if (!allLevel(obstacles.board, mover, circles)) return .{ .rejected = .end_illegal };
    const linked = try linkedModels(arena, obstacles, request, circles, leader);
    // The Models that are set: all of them, or only those In Coherency.
    var set: geometry.coherency.Models = .empty;
    for (circles, 0..) |_, model| {
        if (!removes or linked.isSet(model)) set.set(model);
    }
    if (set.intersectWith(illegal).count() > 0 or anyOverlap(circles, set)) {
        return .{ .rejected = .end_illegal };
    }
    // A token standing in for the Leading Model is one more.
    const needed = count + @intFromBool(request.coherent_with != null);
    if (!removes and linked.count() != needed) return .{ .rejected = .not_in_coherency };
    for (spots) |*spot| {
        if (set.isSet(spot.model)) continue;
        spot.at = null;
        spot.in_coherency = false;
    }
    return .{ .spots = spots };
}

/// The cells of the grid the Models are set on (R-218), in 1/100 inch.
const lattice_step = geometry.limits.grid_step_hundredths;

/// What judging one Follower's spot against the others (R-218) needs.
pub const Standing = struct {
    /// The Follower's own: for where it may end.
    ends: *const Obstacles,
    /// For Coherency Links, once the Leading Model has gone along its path.
    links: *const Obstacles,
    rule: movement_rules.EndRule,
    targets: []const ids.UnitId,
    /// The Bases of the Models set, the Leading Model first: slot `slot` is the Follower, and
    /// judging a spot writes its Base there.
    circles: []Circle,
    slot: usize,

    /// The Follower may be set at `at` with every other Model where it is: a legal end, Wholly
    /// Within the Coherency distance of the Leading Model, touching no other Model, and with the
    /// whole Unit In Coherency.
    fn isFree(standing: *const Standing, at: Point) bool {
        const circles = standing.circles;
        const base = standing.ends.mover.at(at);
        const distance = standing.ends.mover.coherency_distance;
        if (!geometry.coherency.modelInCoherencyRange(circles[0], base, distance)) return false;
        if (!movement_rules.followerEndpointLegal(standing.ends, standing.rule, at)) return false;
        for (circles, 0..) |other, slot| {
            if (slot == standing.slot) continue;
            if (geometry.circlesOverlap(other, base)) return false;
            // R-217, as `manualSpots` judges it (no change for a Charge, which is no set-down).
            const level = movement_rules.levelWithUnit;
            if (!level(standing.ends.board, standing.ends.mover, &.{other}, base)) return false;
        }
        circles[standing.slot] = base;
        const linked = geometry.coherency.modelsInCoherency(standing.links, circles, 0);
        return linked.count() == circles.len;
    }

    fn tierAt(standing: *const Standing, at: Point) u8 {
        const board = standing.links.board;
        return movement_rules.chargeTier(board, standing.ends.mover, at, standing.targets);
    }
};

/// 0 where the Follower could not be set at `at`; else 3 where it would be in Base-to-Base
/// contact with a target, 2 within Engagement Range of one, 1 otherwise.
pub fn freeTier(standing: *const Standing, at: Point) u8 {
    if (!standing.isFree(at)) return 0;
    return standing.tierAt(at);
}

/// R-218: the Followers of a Charge that could stand in a higher tier (Base-to-Base contact, then
/// Engagement Range, then Coherency), the others where `spots` put them. A Follower with no spot
/// is not judged. Empty unless the goal is a Charge.
pub fn outOfPriority(
    arena: std.mem.Allocator,
    obstacles: *const Obstacles,
    request: Request,
    spots: []const Spot,
) std.mem.Allocator.Error![]const ids.ModelIndex {
    const targets = switch (request.goal) {
        .charge => |targets| targets,
        .keep_shape, .close_ranks, .directly => return &.{},
    };
    const mover = obstacles.mover;
    const links = try linkObstacles(arena, obstacles, request.rule, request.path);
    var circles: std.ArrayList(Circle) = .empty;
    var models: std.ArrayList(ids.ModelIndex) = .empty;
    try circles.append(arena, mover.at(request.path[request.path.len - 1]));
    for (spots) |spot| {
        const at = spot.at orelse continue;
        try circles.append(arena, obstacles.faced(spot.facing).mover.at(at));
        try models.append(arena, spot.model);
    }
    var found: std.ArrayList(ids.ModelIndex) = .empty;
    for (models.items, 1..) |model, slot| {
        const own = obstacles.faced(circles.items[slot].facing);
        const standing: Standing = .{
            .ends = &own,
            .links = &links,
            .rule = request.rule,
            .targets = targets,
            .circles = circles.items,
            .slot = slot,
        };
        const kept = circles.items[slot];
        const here = standing.tierAt(kept.centre);
        defer circles.items[slot] = kept;
        if (here < 3 and betterSpot(&standing, here)) try found.append(arena, model);
    }
    return found.items;
}

/// A cell of the grid within Coherency range of the Leading Model where the Follower would stand
/// in a tier above `here`.
fn betterSpot(standing: *const Standing, here: u8) bool {
    const leader = standing.circles[0];
    const mover = standing.ends.mover;
    const span = mover.coherency_distance + mover.reach() + leader.reach();
    // A better tier needs a target within Engagement Range of some cell of the box.
    if (!targetNear(standing, leader.centre, span)) return false;
    var y = firstLattice(leader.centre.y - span);
    while (y <= leader.centre.y + span) : (y += lattice_step) {
        var x = firstLattice(leader.centre.x - span);
        while (x <= leader.centre.x + span) : (x += lattice_step) {
            const at: Point = .{ .x = x, .y = y };
            if (!scene.onBattlefield(standing.ends.board.battlefield, at)) continue;
            // The tier first: it costs least, and few cells beat the Follower's.
            if (standing.tierAt(at) <= here) continue;
            if (standing.isFree(at)) return true;
        }
    }
    return false;
}

/// Whether a Model of a target is near enough to the box of `span` round `centre` to Engage a
/// Model standing in it.
fn targetNear(standing: *const Standing, centre: Point, span: i32) bool {
    const reach = span + standing.ends.mover.reach() + geometry.limits.engagement_range;
    for (standing.links.board.bodies) |body| {
        if (std.mem.findScalar(ids.UnitId, standing.targets, body.unit) == null) continue;
        const gap = reach + body.circle.reach();
        if (@abs(body.circle.centre.x - centre.x) <= gap and
            @abs(body.circle.centre.y - centre.y) <= gap) return true;
    }
    return false;
}

/// The first multiple of the grid step at or after `low`, and not before the edge.
fn firstLattice(low: i32) i32 {
    return @divFloor(@max(0, low) + lattice_step - 1, lattice_step) * lattice_step;
}

/// What a Coherency Link may not cross once the Leading Model has gone along `path`.
pub fn linkObstacles(
    arena: std.mem.Allocator,
    obstacles: *const Obstacles,
    rule: movement_rules.EndRule,
    path: []const Point,
) std.mem.Allocator.Error!Obstacles {
    const after = try arena.create(Board);
    after.* = movement_rules.boardAfterPath(obstacles.board, obstacles.mover, path);
    const through: []const ids.UnitId = switch (rule) {
        .charge => |targets| targets,
        .move, .deploy => &.{},
    };
    return .build(arena, after, obstacles.mover.linking(), through);
}

/// The Models In Coherency once the move has ended with each at its circle.
pub fn linkedModels(
    arena: std.mem.Allocator,
    obstacles: *const Obstacles,
    request: Request,
    circles: []const Circle,
    leader: ids.ModelIndex,
) std.mem.Allocator.Error!geometry.coherency.Models {
    const links = try linkObstacles(arena, obstacles, request.rule, request.path);
    const token = request.coherent_with orelse
        return geometry.coherency.modelsInCoherency(&links, circles, leader);
    const measured = try arena.alloc(Circle, circles.len + 1);
    @memcpy(measured[0..circles.len], circles);
    measured[circles.len] = token;
    return geometry.coherency.modelsInCoherency(&links, measured, @intCast(circles.len));
}

fn isPinned(goal: place_followers.Goal, model: ids.ModelIndex) bool {
    return switch (goal) {
        .close_ranks => |close| std.mem.findScalar(ids.ModelIndex, close.pinned, model) != null,
        .keep_shape, .charge, .directly => false,
    };
}

/// Whether two of the Bases in `set` overlap.
fn anyOverlap(circles: []const Circle, set: geometry.coherency.Models) bool {
    for (circles, 0..) |circle, index| {
        if (!set.isSet(index)) continue;
        for (circles[0..index], 0..) |other, earlier| {
            if (!set.isSet(earlier)) continue;
            if (geometry.circlesOverlap(circle, other)) return true;
        }
    }
    return false;
}

fn allSet(spots: []const Spot) bool {
    for (spots) |spot| if (spot.at == null) return false;
    return true;
}

test "a Deploy with a Follower left without a spot is not set" {
    const set: Spot = .{ .model = 1, .at = .{ .x = 0, .y = 0 }, .in_coherency = true };
    const unset: Spot = .{ .model = 2, .at = null, .in_coherency = false };
    try std.testing.expect(allSet(&.{set}));
    try std.testing.expect(!allSet(&.{ set, unset }));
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
    models[staged.leader].facing = staged.obstacles.mover.facing;
    for (spots) |spot| {
        models[spot.model].position = spot.at.?;
        models[spot.model].facing = spot.facing;
    }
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
    // A Model set down passes over nothing.
    const travelled = if (staged.set_directly) path[path.len - 1 ..] else path;
    try emitLeader(exec, staged, travelled);
    var in_coherency = true;
    for (spots) |spot| {
        const to = spot.at orelse continue;
        if (!spot.in_coherency) in_coherency = false;
        try exec.emit(.{ .model_moved = .{
            .unit = id,
            .model = spot.model,
            .to = to,
            .facing = spot.facing,
        } });
    }
    try removeGrass(exec, staged, travelled, spots);
    try removeCrushed(exec, staged, travelled, spots);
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
        .facing = staged.obstacles.mover.facing,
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
        gone |= geometry.traverse.grassUnder(board, mover.at(centre));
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
        const end = mover.at(path[path.len - 1]);
        gone |= movement_rules.piecesUnder(&whole, removable, end);
        for (spots) |spot| {
            const centre = spot.at orelse continue;
            const base = mover.at(centre);
            gone |= movement_rules.piecesUnder(&whole, removable, base);
        }
        try emitTerrainRemoved(exec, &whole, gone);
    }
    const crossed = movement_rules.forceFieldsCrossed(board, mover, path);
    for (board.tokens, 0..) |token, index| {
        if (crossed & (@as(geometry.board.TokenMask, 1) << @intCast(index)) == 0) continue;
        try exec.emit(.{ .token_removed = .{ .id = token.id } });
    }
    try burnFireWalls(exec, staged, path);
}

/// A Fire Wall the Leading Model's path passes through burns the moving Unit, Flying or not.
fn burnFireWalls(exec: *Exec, staged: *const Staged, path: []const Point) Exec.Error!void {
    const mover = staged.obstacles.mover;
    for (staged.obstacles.board.tokens) |body| {
        const held = exec.view().findToken(body.id) orelse continue;
        if (held.kind != .fire_wall) continue;
        if (!movement_rules.sweepTouches(mover, path, body.circle)) continue;
        try fire_wall.burn(exec, exec.state.resolving.len, staged.unit.id, held.*);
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
