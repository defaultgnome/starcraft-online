//! Move shading: every cell of a grid a Leading Model, or a Follower, may end in.

const std = @import("std");
const Allocator = std.mem.Allocator;
const abilities = @import("../abilities.zig");
const close_combat = @import("../actions/close_combat.zig");
const command = @import("../command.zig");
const data = @import("data");
const geometry = @import("../geometry.zig");
const Battlefield = @import("../battlefield.zig").Battlefield;
const ids = @import("../ids.zig");
const GameView = @import("../game_view.zig").GameView;
const Model = @import("../unit.zig").Model;
const scene = @import("scene.zig");
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");
const movement = @import("movement.zig");
const place_query = @import("place.zig");
const summon_query = @import("summon.zig");
const use_file = @import("../abilities/use.zig");
const preview = @import("preview.zig");
const deploy_reach = @import("deploy_reach.zig");
const followers_action = @import("../actions/followers.zig");
const Obstacles = geometry.obstacles.Obstacles;
const Circle = geometry.Circle;
const Point = geometry.Point;

/// The spacing of the cells, in 1/100 inch. Deliberately its own number: it sets how fine the
/// preview is, not the grid the rules search for a legal spot (`limits.grid_step_hundredths`).
pub const cell_step = 25;
/// Soft limit, in 1/100 inch: the furthest move that is shaded, which keeps the cells and the
/// time they take within reason.
pub const shading_distance_max = 3000;

pub const Error = movement.Error || error{CardOutOfRange};

/// An ability aimed at a point, before the next one is named.
pub const PointAim = struct {
    /// The acting Unit.
    unit: ids.UnitId,
    owner: command.AbilityOwner,
    ability: data.AbilityId,
    option: u8 = 0,
    /// The points named before this one, for an ability that takes several.
    targets: []const command.Target = &.{},
    /// Which way each token at `targets` and at the next point faces (R-195).
    facings: []const geometry.Facing = &.{},
};

pub const Reach = struct {
    unit: ids.UnitId,
    /// The Leading Model: an index into the Unit's models. Null shades where any of them,
    /// leading, could end.
    leader: ?ids.ModelIndex = null,
    /// How far it may go, at most 3000 (1/100 inch); null is the card's Speed.
    distance: ?u32 = null,
    /// Which way the Leading Model ends facing; null keeps its facing (R-192).
    facing: ?geometry.Facing = null,
    /// The ability whose path this is (Blink, Go! Go! Go!), shaded by its own rule. `distance`
    /// is then ignored and `leader` null means Model 0.
    ability: ?data.AbilityId = null,
    /// The path of a Close Ranks: 3 inches, ending closer (rules 8.8.1). `distance` is then
    /// ignored.
    close_ranks: bool = false,
    /// A Charge's declared targets: a cell is shaded only where the Leading Model ends Engaged
    /// with each of them (rules 8.7.7). Empty shades as a Move.
    charge_targets: []const ids.UnitId = &.{},
};

pub const Shading = struct {
    /// The centre of the first cell; the others are `step` apart.
    first: Point,
    step: u32,
    columns: u32,
    rows: u32,
    /// Row by row, one character a cell: '#' the Model may end its move with its centre there,
    /// '.' it may not.
    cells: []const u8,
    /// The Base the cells are centres of, where it is not the Unit's own (SUMMON).
    base: ?geometry.Base = null,
};

/// For Move, Run, Disengage and an ability's path.
pub fn moveReach(arena: Allocator, view: *const GameView, reach: Reach) movement.Error!Shading {
    var scratch: Scratch = .{ .arena = arena };
    const board = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const shaded = if (reach.ability) |ability|
        try abilityReach(&reader, board, reach, ability)
    else
        try ordinaryReach(&reader, board, reach);
    try scratch.check();
    return shaded;
}

fn ordinaryReach(
    reader: *const Reader,
    board: *const geometry.Board,
    reach: Reach,
) movement.Error!Shading {
    const named = reach.leader;
    const leader =
        try movement.leadingModel(reader, board, reach.unit, named orelse 0, reach.facing);
    const asked = if (reach.close_ranks)
        close_combat.close_ranks_distance_max
    else
        reach.distance;
    const distance = try movement.distanceOf(reader, &leader, asked);
    const ending = if (reach.close_ranks)
        try movement.closeRanksEnding(reader, &leader)
    else if (reach.charge_targets.len > 0)
        try movement.chargeEnding(reader, &leader, reach.charge_targets)
    else
        null;
    const all = leader.unit.models;
    const first = named orelse 0;
    const models = if (named != null) all[first..][0..1] else all;
    const led: Led = .{ .first = first, .models = models, .ending = ending };
    return movesShading(reader.arena, &leader, led, distance, reach.facing);
}

fn abilityReach(
    reader: *const Reader,
    board: *const geometry.Board,
    reach: Reach,
    ability: data.AbilityId,
) movement.Error!Shading {
    const model = reach.leader orelse 0;
    const path =
        try movement.abilityPath(reader, board, reach.unit, model, ability, reach.facing);
    const leader = &path.leader;
    switch (path.way) {
        .move => |distance| {
            const led: Led = .{ .first = model, .models = leader.unit.models[model..][0..1] };
            const most: u32 = @intCast(@max(distance, 0));
            return movesShading(reader.arena, leader, led, most, reach.facing);
        },
        .place => return placeShading(reader, leader, reach, ability, path.way),
        .summon, .morph => return contactShading(reader, leader, reach, ability, path.way),
        .set_unit => return setUnitShading(reader, leader, reach, ability, path.way),
        .at_token, .near_token, .near_owner => {
            return answerShading(reader, leader, reach, ability, path.way);
        },
        // `abilityPath` refuses the rest.
        .ordinary, .no_path => unreachable,
    }
}

/// The move of the Leading Model `reach` names, as each cell of its shading is judged.
fn abilityMove(
    reach: Reach,
    leader: *const movement.Leader,
    ability: data.AbilityId,
) movement.Move {
    return .{
        .unit = reach.unit,
        .leader = reach.leader orelse 0,
        .to = leader.start,
        .ability = ability,
        .facing = reach.facing,
    };
}

fn placeShading(
    reader: *const Reader,
    leader: *const movement.Leader,
    reach: Reach,
    ability: data.AbilityId,
    way: movement.Way,
) movement.Error!Shading {
    const span = std.math.clamp(way.place.distance, 0, shading_distance_max);
    const map = leader.obstacles.board.battlefield;
    const grid = try Grid.init(reader.arena, map, leader.start, leader.start, span);
    var move = abilityMove(reach, leader, ability);
    // ponytail: one judge per cell, endRule included; cache the rule if a PLACE shading
    // shows in a profile.
    for (grid.cells, 0..) |*cell, index| {
        move.to = grid.centre(index);
        if (try movement.placeable(reader, leader, move, way)) cell.* = '#';
    }
    return grid.shading();
}

/// A SUMMON or MORPH: Base contact is a ring far thinner than a cell, so a cell is open when a
/// legal end rounds to it, and the snap finds the end itself.
fn contactShading(
    reader: *const Reader,
    leader: *const movement.Leader,
    reach: Reach,
    ability: data.AbilityId,
    way: movement.Way,
) movement.Error!Shading {
    const setting: summon_query.Setting =
        try .init(reader, leader, abilityMove(reach, leader, ability), way);
    const ends = try summon_query.legalEnds(reader.arena, setting);
    var low = setting.parent.models[0].position;
    var high = low;
    for (setting.parent.models) |one| {
        low = .{ .x = @min(low.x, one.position.x), .y = @min(low.y, one.position.y) };
        high = .{ .x = @max(high.x, one.position.x), .y = @max(high.y, one.position.y) };
    }
    const map = leader.obstacles.board.battlefield;
    const grid = try Grid.init(reader.arena, map, low, high, summon_query.spanOf(setting));
    for (ends) |end| {
        const column = @divFloor(end.x - grid.x.first + cell_step / 2, cell_step);
        const row = @divFloor(end.y - grid.y.first + cell_step / 2, cell_step);
        if (column < 0 or column >= grid.x.count) continue;
        if (row < 0 or row >= grid.y.count) continue;
        const across: usize = @intCast(column);
        grid.cells[@as(usize, @intCast(row)) * grid.x.count + across] = '#';
    }
    var shaded = grid.shading();
    shaded.base = summon_query.baseOf(reader, ability);
    return shaded;
}

/// A Unit a card sets: anywhere its `check` and the end rule allow.
// ponytail: the whole battlefield, every call, as `pointTargets`; coarser cells if it shows in
// a profile.
fn setUnitShading(
    reader: *const Reader,
    leader: *const movement.Leader,
    reach: Reach,
    ability: data.AbilityId,
    way: movement.Way,
) movement.Error!Shading {
    const setting: summon_query.Setting =
        try .init(reader, leader, abilityMove(reach, leader, ability), way);
    const map = leader.obstacles.board.battlefield;
    const size: Point = .{ .x = map.width, .y = map.height };
    const grid = try Grid.init(reader.arena, map, .{ .x = 0, .y = 0 }, size, 0);
    for (grid.cells, 0..) |*cell, index| {
        if (setting.allows(grid.centre(index))) cell.* = '#';
    }
    var shaded = grid.shading();
    shaded.base = summon_query.baseOf(reader, ability);
    return shaded;
}

/// Where an answer may set the Unit: on its token, near it, or near the Unit that owns the
/// ability. A token's centre is one point, thinner than a cell: where only the centre is allowed
/// (`place_query.centreOnly`), a cell within a step of it is open when the centre is legal.
// ponytail: one judge per cell, links and Engagement rule built each time; cache them if this
// shows in a profile.
fn answerShading(
    reader: *const Reader,
    leader: *const movement.Leader,
    reach: Reach,
    ability: data.AbilityId,
    way: movement.Way,
) movement.Error!Shading {
    var move = abilityMove(reach, leader, ability);
    const map = leader.obstacles.board.battlefield;
    const box = try answerBox(reader, move, way);
    const mover = leader.obstacles.mover;
    const grid = try Grid.init(reader.arena, map, box.low, box.high, box.span + mover.reach());
    const centre_only = place_query.centreOnly(reader, move.unit, way);
    for (grid.cells, 0..) |*cell, index| {
        const at = grid.centre(index);
        move.to = at;
        if (centre_only) {
            const centre = box.low;
            if (geometry.int_math.lengthFloor(at, centre) > cell_step) continue;
            move.to = centre;
        }
        if (try movement.placeable(reader, leader, move, way)) cell.* = '#';
    }
    return grid.shading();
}

/// The box the answer's ends lie round, and how far round.
fn answerBox(
    reader: *const Reader,
    move: movement.Move,
    way: movement.Way,
) movement.Error!struct { low: Point, high: Point, span: i32 } {
    const distance = geometry.limits.coherency_distance;
    switch (way) {
        .at_token => |kind| {
            const centre = place_query.tokenCentre(reader, move.unit, kind) orelse
                return error.UnitCannotMove;
            return .{ .low = centre, .high = centre, .span = cell_step };
        },
        .near_token => |kind| {
            const held = reader.view.findToken(place_query.tokenOf(reader, move.unit, kind) orelse
                return error.UnitCannotMove).?;
            const centre = held.circle.centre;
            return .{ .low = centre, .high = centre, .span = distance + held.circle.reach() };
        },
        .near_owner => {
            const models = reader.view.findUnit(move.unit).?.models;
            var low = models[0].position;
            var high = low;
            for (models) |one| {
                low = .{ .x = @min(low.x, one.position.x), .y = @min(low.y, one.position.y) };
                high = .{ .x = @max(high.x, one.position.x), .y = @max(high.y, one.position.y) };
            }
            return .{ .low = low, .high = high, .span = distance + models[0].base.reach() };
        },
        else => unreachable,
    }
}

/// The Models a shading is of: `models` of the Unit from its Model `first` on.
const Led = struct {
    first: ids.ModelIndex,
    models: []const Model,
    /// A Close Ranks' or Charge's end rule; null is a move's.
    ending: ?movement.Ending = null,
};

/// Where any of `led`, leading, may end a move of `distance`.
fn movesShading(
    arena: Allocator,
    leader: *const movement.Leader,
    led: Led,
    distance: u32,
    facing: ?geometry.Facing,
) movement.Error!Shading {
    if (distance > shading_distance_max) return error.DistanceTooLong;
    const models = led.models;
    var low = models[0].position;
    var high = low;
    for (models) |model| {
        low = .{ .x = @min(low.x, model.position.x), .y = @min(low.y, model.position.y) };
        high = .{ .x = @max(high.x, model.position.x), .y = @max(high.y, model.position.y) };
    }
    const map = leader.obstacles.board.battlefield;
    const grid = try Grid.init(arena, map, low, high, @intCast(distance));
    for (models, led.first..) |model, index_of_model| {
        const obstacles = try arena.create(Obstacles);
        obstacles.* = leader.obstacles.faced(facing orelse model.facing);
        const found =
            try geometry.reach.reachFrom(arena, obstacles, model.position, distance);
        const judge: Judge = .{
            .obstacles = obstacles,
            .ending = led.ending,
            // ponytail: Grass along the way is ignored per cell, as the snap does; Confirm
            // judges the real path.
            .optimistic = if (engages(led.ending))
                try movement.withoutGrass(arena, obstacles)
            else
                null,
            .index = @intCast(index_of_model),
            .model = model,
        };
        for (grid.cells, 0..) |*cell, index| {
            if (cell.* == '#') continue;
            const end = grid.centre(index);
            // The reach first: its straight-line check turns a cell out of range down at once.
            if (geometry.reach.reachable(&found, end) and judge.allows(end)) cell.* = '#';
        }
    }
    return grid.shading();
}

fn engages(ending: ?movement.Ending) bool {
    return if (ending) |one| one.engaged.len > 0 else false;
}

/// How the cells of one Model's shading are judged.
const Judge = struct {
    obstacles: *const Obstacles,
    ending: ?movement.Ending,
    /// The same without Grass, set for a Charge whose targets are known.
    optimistic: ?*const Obstacles,
    index: ids.ModelIndex,
    model: Model,

    fn allows(judge: Judge, end: Point) bool {
        const ending = judge.ending orelse
            return geometry.movement_rules.moveEndpointLegal(judge.obstacles, end);
        if (!movement.endAllowed(ending, judge.obstacles, judge.index, judge.model, end)) {
            return false;
        }
        const bare = judge.optimistic orelse return true;
        return geometry.movement_rules.chargeEndpointLegal(bare, &.{end}, ending.engaged);
    }
};

/// Where the Follower `model` may be set in Coherency range after a legal `move`: a legal end,
/// Wholly Within the Coherency distance of the Leading Model's, clear of it and of the other
/// Models of `placed`, and joined to the Leading Model by Coherency Links, through those placed
/// and those the engine sets for the rest.
pub fn followerReach(
    arena: Allocator,
    view: *const GameView,
    move: movement.Move,
    placed: []const preview.HandPlaced,
    model: ids.ModelIndex,
    deploy: ?deploy_reach.Deploying,
) movement.Error!Shading {
    var scratch: Scratch = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const found = if (deploy) |deploying|
        try deploy_reach.judged(&reader, move, deploying)
    else
        try movement.judged(&reader, move);
    try scratch.check();
    const legal = found.legal orelse return error.IllegalMove;
    const count = legal.leader.unit.models.len;
    if (model >= count or model == move.leader) return error.UnknownModel;
    const obstacles = &legal.leader.obstacles;
    const end = found.check.path[found.check.path.len - 1];
    const facing = if (preview.handOf(placed, model)) |hand| hand.facing else null;
    const own = obstacles.faced(facing);
    const others = try othersOf(arena, &legal, move, found.check.path, placed, model);
    const taken = others.linking[0..others.taken];
    const asked = others.linking.len - 1;
    const leader = obstacles.mover.at(end);
    const distance = obstacles.mover.coherency_distance;
    const span = distance + obstacles.mover.reach();
    const links =
        try followers_action.linkObstacles(arena, obstacles, legal.rule, found.check.path);
    const grid = try Grid.init(arena, obstacles.board.battlefield, end, end, span);
    const charging = deploy == null and move.kind == .charge and move.charge_targets.len > 0;
    const tiers = try arena.alloc(u8, if (charging) grid.cells.len else 0);
    @memset(tiers, 0);
    var top: u8 = 0;
    for (grid.cells, 0..) |*cell, index| {
        const at = grid.centre(index);
        const base = own.mover.at(at);
        if (!geometry.coherency.modelInCoherencyRange(leader, base, distance)) continue;
        if (!geometry.movement_rules.followerEndpointLegal(&own, legal.rule, at)) continue;
        if (preview.overlapsAny(taken, base)) continue;
        const level = geometry.movement_rules.levelWithUnit;
        if (!level(obstacles.board, own.mover, taken, base)) continue;
        if (!level(obstacles.board, own.mover, &.{leader}, base)) continue;
        others.linking[asked] = base;
        const linked = geometry.coherency.modelsInCoherency(&links, others.linking, 0);
        if (!linked.isSet(asked)) continue;
        cell.* = '#';
        if (!charging) continue;
        tiers[index] = chargeTier(links.board, own.mover, at, move.charge_targets);
        top = @max(top, tiers[index]);
    }
    if (charging) keepTop(grid.cells, tiers, top);
    return grid.shading();
}

/// 3 where a Model at `at` is in Base-to-Base contact with a target, 2 where it is within
/// Engagement Range of one, else 1 (rules 12.4).
fn chargeTier(
    board: *const geometry.Board,
    mover: geometry.obstacles.Mover,
    at: Point,
    targets: []const ids.UnitId,
) u8 {
    var tier: u8 = 1;
    for (targets) |target| {
        if (!geometry.movement_rules.engagesUnit(board, mover, at, target)) continue;
        tier = @max(tier, 2);
        for (board.bodies) |body| {
            if (body.unit != target) continue;
            // Contact is a ring thinner than a cell: a cell counts when contact rounds to it.
            if (geometry.shapes.edgeDistanceFloor(mover.at(at), body.circle) <= cell_step / 2) {
                return 3;
            }
        }
    }
    return tier;
}

/// Unshades the cells whose tier is below `top`.
fn keepTop(cells: []u8, tiers: []const u8, top: u8) void {
    for (cells, tiers) |*cell, tier| {
        if (tier < top) cell.* = '.';
    }
}

/// The points of the battlefield the ability's `check` takes as its next target. None for an
/// ability not aimed at a point; one that takes several takes only the last.
// ponytail: the whole battlefield, every call; coarser cells if it shows in a profile.
pub fn pointTargets(arena: Allocator, view: *const GameView, aim: PointAim) Error!Shading {
    var scratch: Scratch = .{ .arena = arena };
    const board = try scratch.boardOf(view);
    const reader: Reader = .{ .view = view, .arena = arena, .scratch = &scratch };
    const map = board.battlefield;
    const size: Point = .{ .x = map.width, .y = map.height };
    const grid = try Grid.init(arena, map, .{ .x = 0, .y = 0 }, size, 0);
    const unit = view.findUnit(aim.unit) orelse return error.UnknownUnit;
    switch (aim.owner) {
        .unit => |id| _ = view.findUnit(id) orelse return error.UnknownUnit,
        .card => |index| {
            if (index >= view.players[unit.owner].cards.len) return error.CardOutOfRange;
        },
    }
    for (aim.targets) |target| {
        if (target != .point) return grid.shading();
        if (!scene.onBattlefield(map, target.point)) return error.OutsideBattlefield;
    }
    const written = reader.lookup(aim.ability);
    const aimed = written.implemented and written.target_kind == .point;
    if (!aimed or aim.option >= written.option_count) return grid.shading();
    if (aim.targets.len >= use_file.command_targets_max) return grid.shading();
    const targets = try arena.alloc(command.Target, aim.targets.len + 1);
    @memcpy(targets[0..aim.targets.len], aim.targets);
    const use: abilities.Use = .{
        .player = unit.owner,
        .owner = aim.owner,
        .ability = aim.ability,
        .acting_unit = aim.unit,
        .targets = targets,
        // A variable cost: the least one pays.
        .paid = 1,
        .option = aim.option,
        .facings = aim.facings,
        .partial = true,
    };
    for (grid.cells, 0..) |*cell, index| {
        targets[aim.targets.len] = .{ .point = grid.centre(index) };
        if (written.check.?(&reader, use) == null) cell.* = '#';
    }
    try scratch.check();
    return grid.shading();
}

/// The Bases a Follower is shaded against.
const Others = struct {
    /// The Leading Model's and those of the placed Models, then those the engine sets for the
    /// rest, then one slot for the Model asked about.
    linking: []Circle,
    /// How many of `linking`, from the first, are in the way; a Model not placed may still move.
    taken: usize,
};

/// Every Model but `model` once, however often `placed` names it.
fn othersOf(
    arena: Allocator,
    legal: *const movement.Judged.Legal,
    move: movement.Move,
    path: []const Point,
    placed: []const preview.HandPlaced,
    model: ids.ModelIndex,
) movement.Error!Others {
    const obstacles = &legal.leader.obstacles;
    const spots = try movement.followersOf(arena, legal, move, path);
    var linking: std.ArrayList(Circle) = .empty;
    try linking.append(arena, obstacles.mover.at(path[path.len - 1]));
    var set: std.ArrayList(Circle) = .empty;
    for (spots) |spot| {
        if (spot.model == model) continue;
        if (preview.handOf(placed, spot.model)) |hand| {
            if (!scene.onBattlefield(obstacles.board.battlefield, hand.at)) continue;
            try linking.append(arena, obstacles.faced(hand.facing).mover.at(hand.at));
        } else if (spot.at) |at| {
            try set.append(arena, obstacles.faced(spot.facing).mover.at(at));
        }
    }
    const taken = linking.items.len;
    try linking.appendSlice(arena, set.items);
    _ = try linking.addOne(arena);
    return .{ .linking = linking.items, .taken = taken };
}

pub const Grid = struct {
    x: Axis,
    y: Axis,
    cells: []u8,

    /// Every cell '.', covering `span` round the box from `low` to `high`.
    pub fn init(
        arena: Allocator,
        battlefield: *const Battlefield,
        low: Point,
        high: Point,
        span: i32,
    ) Allocator.Error!Grid {
        const x = axis(low.x - span, high.x + span, battlefield.width);
        const y = axis(low.y - span, high.y + span, battlefield.height);
        const cells = try arena.alloc(u8, x.count * y.count);
        @memset(cells, '.');
        return .{ .x = x, .y = y, .cells = cells };
    }

    pub fn centre(grid: Grid, index: usize) Point {
        return .{
            .x = grid.x.first + @as(i32, @intCast(index % grid.x.count)) * cell_step,
            .y = grid.y.first + @as(i32, @intCast(index / grid.x.count)) * cell_step,
        };
    }

    pub fn shading(grid: Grid) Shading {
        return .{
            .first = .{ .x = grid.x.first, .y = grid.y.first },
            .step = cell_step,
            .columns = @intCast(grid.x.count),
            .rows = @intCast(grid.y.count),
            .cells = grid.cells,
        };
    }
};

const Axis = struct { first: i32, count: usize };

/// The multiples of the step from `from` to `to` and on the battlefield.
fn axis(from: i32, to: i32, side: i32) Axis {
    const low = @max(0, from);
    const high = @min(side, to);
    const first = @divFloor(low + cell_step - 1, cell_step);
    const last = @divFloor(high, cell_step);
    return .{ .first = first * cell_step, .count = @intCast(@max(0, last - first + 1)) };
}

test "keepTop keeps only the shaded cells of the top tier" {
    var cells = "###.#".*;
    keepTop(&cells, &.{ 1, 3, 2, 0, 3 }, 3);
    try std.testing.expectEqualStrings(".#..#", &cells);
}

test "chargeTier ranks contact above Engagement Range above the rest" {
    const field: Battlefield = .{ .width = 2000, .height = 2000, .terrain = &.{} };
    const target: geometry.Circle = .{ .centre = .{ .x = 1000, .y = 1000 }, .radius = 63 };
    const bodies = [_]geometry.board.Body{.{
        .unit = 2,
        .owner = 1,
        .model = 0,
        .circle = target,
        .size = 1,
        .flying = false,
    }};
    const board: geometry.Board = .init(&field, 0, &bodies);
    const mover: geometry.obstacles.Mover = .{
        .unit = 1,
        .owner = 0,
        .radius = 63,
        .size = 1,
        .flying = false,
    };
    const targets = [_]ids.UnitId{2};
    // Contact is 126 away; 40 more is within the 100 of Engagement Range; 300 more is not.
    const at = [_]i32{ 126, 166, 426 };
    const expected = [_]u8{ 3, 2, 1 };
    for (at, expected) |distance, tier| {
        const spot: Point = .{ .x = 1000 + distance, .y = 1000 };
        try std.testing.expectEqual(tier, chargeTier(&board, mover, spot, &targets));
    }
}
