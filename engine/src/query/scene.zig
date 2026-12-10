//! A `GameView` as the geometry's `Board`. The view may come from JavaScript, so everything the
//! geometry only asserts is checked here and refused.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const data = @import("data");
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const abilities = @import("../abilities.zig");
const content = @import("../content.zig");
const characteristics = @import("../rules/characteristics.zig");
const questions = @import("../rules/question.zig");
const asking = @import("../rules/ask.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const Battlefield = @import("../battlefield.zig").Battlefield;
const Reader = @import("../abilities/reader.zig").Reader;
const GameView = @import("../game_view.zig").GameView;
const token_file = @import("../token.zig");
const Unit = @import("../unit.zig").Unit;
const limits = geometry.limits;

pub const Error = Allocator.Error || error{
    InvalidMap,
    TooManyUnits,
    DuplicateUnit,
    TooManyModels,
    InvalidBase,
    OutsideBattlefield,
    UnknownUnit,
    UnitNotOnBattlefield,
    PlayerOutOfRange,
    InvalidToken,
};

/// Hard limit, bytes: what `load` allocates for the fullest view it accepts (the Board, a Body
/// per Model and a TokenBody per token), with room for the alignment padding of each. A caller
/// with no allocator builds the Board in a buffer of this size.
pub const board_bytes_max = @sizeOf(geometry.Board) +
    limits.board_model_count_max * @sizeOf(geometry.Body) +
    token_file.tokens_max * @sizeOf(geometry.board.TokenBody) + 3 * alignment_max;

const alignment_max = @max(
    @alignOf(geometry.Board),
    @alignOf(geometry.Body),
    @alignOf(geometry.board.TokenBody),
);

/// Every Model and token on the battlefield and the terrain still on it. The view must outlive
/// the result. Allocates exactly the Bodies and tokens the view holds.
pub fn load(arena: Allocator, view: *const GameView) Error!*const geometry.Board {
    view.map.validate() catch return error.InvalidMap;
    const body_count = try countBodies(view);
    const bodies = try arena.alloc(geometry.Body, body_count);
    var filled: usize = 0;
    for (view.units) |unit| {
        if (!unit.onBattlefield()) continue;
        for (unit.models, 0..) |_, index| {
            bodies[filled] = bodyOf(view.rules_version, &unit, @intCast(index));
            filled += 1;
        }
    }
    assert(filled == body_count);
    const board = try arena.create(geometry.Board);
    const models: geometry.Board = .init(&view.map, view.present(), bodies);
    board.* = models.withTokens(try tokenBodies(arena, view));
    return board;
}

/// Checks every Unit and Model of the view and counts the Bodies of the Units on the battlefield.
fn countBodies(view: *const GameView) Error!usize {
    // Also bounds the search for repeated ids.
    if (view.units.len > limits.unit_count_max) return error.TooManyUnits;
    var count: usize = 0;
    for (view.units, 0..) |unit, index| {
        for (view.units[0..index]) |other| {
            if (other.id == unit.id) return error.DuplicateUnit;
        }
        // The rules index the players by a Unit's owner.
        if (unit.owner >= ids.player_count) return error.PlayerOutOfRange;
        if (!unit.onBattlefield()) continue;
        try checkModels(view, unit, count);
        count += unit.models.len;
    }
    return count;
}

/// Tokens are Size 0 terrain (rules 7.3.1); a Force Field or Force Wall also bars small movers.
/// A Faction Indicator is a marker (rules 7.3.2): it blocks nothing and is not on the Board.
fn tokenBodies(arena: Allocator, view: *const GameView) Error![]const geometry.board.TokenBody {
    if (view.tokens.len > token_file.tokens_max) return error.InvalidToken;
    const bodies = try arena.alloc(geometry.board.TokenBody, view.tokens.len);
    var count: usize = 0;
    for (view.tokens) |token| {
        const radius = token.circle.radius;
        // As applying a token checks: what comes from JavaScript may not have been applied.
        if (radius < 1 or radius > limits.token_radius_max) return error.InvalidToken;
        if (!onBattlefield(&view.map, token.circle.centre)) return error.InvalidToken;
        if (token.kind == .faction_indicator) continue;
        bodies[count] = .{
            .id = token.id,
            .circle = token.circle,
            .force_field = token.kind == .force_field or token.kind == .force_wall,
            .displacement = token.displacement,
        };
        count += 1;
    }
    return bodies[0..count];
}

/// How a Unit's abilities change its moves (`Question.movement_rules` and `.coherency`).
pub const MoveRules = struct {
    movement: questions.MovementRules,
    /// Horizontal, in 1/100 inch.
    coherency_distance: i32 = limits.coherency_distance,
};

/// What the Unit's passives and Effects say of how it moves. The server's moves and the
/// previews both ask it, so they agree.
pub fn moveRulesOf(
    reader: *const Reader,
    unit: ids.UnitId,
) MoveRules {
    var movement: questions.Question = .{ .movement_rules = .{ .unit = unit } };
    asking.ask(reader, unit, &movement);
    var coherency: questions.Question = .{ .coherency = .{ .unit = unit } };
    asking.ask(reader, unit, &coherency);
    // R-172: `ask` leaves out the own passives of a Unit in Reserves.
    if (!reader.unit(unit).onBattlefield()) asking.askOwn(reader, unit, &coherency);
    const distance = coherency.coherency.distance orelse limits.coherency_distance;
    return .{
        .movement = movement.movement_rules,
        .coherency_distance = std.math.clamp(distance, 0, limits.distance_query_max),
    };
}

/// The mover a Model of the Unit is, moving by `rules`.
pub fn moverOf(body: geometry.Body, rules: MoveRules) geometry.obstacles.Mover {
    const asked = rules.movement;
    const base = body.circle.base();
    return .{
        .unit = body.unit,
        .owner = body.owner,
        .radius = base.pathRadius(),
        .base = if (base == .circle) null else base,
        .facing = body.circle.facing,
        .size = body.size,
        .flying = body.flying,
        .decoy = body.decoy,
        .gap_clearance = asked.gap_clearance,
        .passes_size_max = asked.passes_size_max,
        .ignores_access_points = asked.ignores_access_points,
        .through_units = asked.through_units,
        .coherency_distance = rules.coherency_distance,
    };
}

pub const Crushing = struct {
    /// The board without `removable`: the Unit goes through what it crushes, and may end on it.
    board: *const geometry.Board,
    /// Terrain the Unit crushes (Large).
    removable: geometry.TerrainMask,
};

pub fn crushingBoard(
    arena: Allocator,
    whole: *const geometry.Board,
    rules: MoveRules,
) Allocator.Error!Crushing {
    const size_max = rules.movement.removes_size_max orelse
        return .{ .board = whole, .removable = 0 };
    const removable = geometry.movement_rules.removableTerrain(whole, size_max);
    const board = try arena.create(geometry.Board);
    board.* = whole.*;
    board.present &= ~removable;
    return .{ .board = board, .removable = removable };
}

/// The Unit `id`, which has Models on the battlefield.
pub fn deployedUnit(view: *const GameView, id: ids.UnitId) Error!*const Unit {
    const unit = view.findUnit(id) orelse return error.UnknownUnit;
    if (!unit.onBattlefield()) return error.UnitNotOnBattlefield;
    return unit;
}

pub fn onBattlefield(map: *const Battlefield, point: geometry.Point) bool {
    if (point.x < 0 or point.x > map.width) return false;
    return point.y >= 0 and point.y <= map.height;
}

pub fn profileOf(version: RulesVersion, unit: *const Unit) *const data.UnitProfile {
    return content.unitProfile(version, unit.profile);
}

/// Whether the card prints the ability.
pub fn printsAbility(profile: *const data.UnitProfile, id: data.AbilityId) bool {
    for (profile.abilities) |printed| {
        if (printed.id == id) return true;
    }
    return false;
}

pub fn isFlying(profile: *const data.UnitProfile) bool {
    const tags = profile.combat_tags;
    return std.mem.findScalar(@TypeOf(tags[0]), tags, .flying) != null;
}

/// A Model of a deployed Unit, as the geometry sees it.
pub fn bodyOf(version: RulesVersion, unit: *const Unit, model: ids.ModelIndex) geometry.Body {
    const profile = profileOf(version, unit);
    const placed = unit.models[model];
    return .{
        .unit = unit.id,
        .owner = unit.owner,
        .model = model,
        .circle = placed.base.at(placed.position, placed.facing),
        .size = characteristics.sizeOf(version, unit),
        .flying = isFlying(profile),
        .burrowed = unit.statuses.burrowed,
        .decoy = printsAbility(profile, .decoy),
        .displacement = printsAbility(profile, .gliding),
    };
}

/// `placed` Bodies come before this Unit's.
fn checkModels(view: *const GameView, unit: Unit, placed: usize) Error!void {
    if (unit.models.len > limits.unit_model_count_max) return error.TooManyModels;
    if (placed + unit.models.len > limits.board_model_count_max) return error.TooManyModels;
    for (unit.models) |model| {
        if (!model.base.valid()) return error.InvalidBase;
        // A Unit's Models share one card, and so one Base.
        if (!std.meta.eql(model.base, unit.models[0].base)) return error.InvalidBase;
        if (!onBattlefield(&view.map, model.position)) return error.OutsideBattlefield;
    }
}

const test_models: []const @import("../unit.zig").Model = &.{.{
    .position = .{ .x = 500, .y = 500 },
    .base = .{ .circle = .{ .radius = 63 } },
    .damage = 0,
}};

fn testView(units: []const Unit, removed: []const ids.TerrainId) GameView {
    const grass: []const geometry.Point = &.{
        .{ .x = 1000, .y = 800 },  .{ .x = 1100, .y = 800 },
        .{ .x = 1100, .y = 1200 }, .{ .x = 1000, .y = 1200 },
    };
    return .{
        .rules_version = .current,
        .round = 1,
        .phase = .movement,
        .map = .{
            .width = 4400,
            .height = 3000,
            .terrain = &.{.{ .kind = .grass, .size = 2, .footprint = grass }},
        },
        .units = units,
        .decisions = &.{},
        .removed_terrain = removed,
    };
}

fn testUnit(id: ids.UnitId, profile: data.UnitProfileId) Unit {
    return .{ .id = id, .owner = 0, .profile = profile, .deployed = true, .models = test_models };
}

test "the Board resolves BURROWED and SIEGE MODE into each Body" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var burrowed = testUnit(1, .marine);
    burrowed.statuses.burrowed = true;
    var sieged = testUnit(2, .siege_tank);
    sieged.statuses.siege_mode = true;
    const view = testView(&.{ burrowed, sieged }, &.{});
    const board = try load(arena.allocator(), &view);
    try std.testing.expectEqual(@as(u8, 0), board.bodies[0].size);
    try std.testing.expect(board.bodies[0].burrowed);
    try std.testing.expectEqual(@as(u8, 3), board.bodies[1].size);
    try std.testing.expect(!board.bodies[1].burrowed);
}

test "the Board holds the tokens, Force Fields and Walls marked" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var view = testView(&.{}, &.{});
    const circle: geometry.Circle = .{ .centre = .{ .x = 2000, .y = 1000 }, .radius = 50 };
    view.tokens = &.{
        .{ .id = 4, .kind = .creep_tumor, .owner = 0, .from_unit = null, .circle = circle },
        .{ .id = 5, .kind = .force_field, .owner = 1, .from_unit = null, .circle = circle },
        .{ .id = 6, .kind = .force_wall, .owner = 1, .from_unit = null, .circle = circle },
        .{
            .id = 7,
            .kind = .shade,
            .owner = 1,
            .from_unit = null,
            .circle = circle,
            .displacement = true,
        },
    };
    const board = try load(arena.allocator(), &view);
    try std.testing.expectEqual(4, board.tokens.len);
    try std.testing.expectEqual(4, board.tokens[0].id);
    try std.testing.expect(!board.tokens[0].force_field);
    try std.testing.expect(board.tokens[1].force_field);
    try std.testing.expect(board.tokens[2].force_field);
    try std.testing.expect(board.tokens[3].displacement);
    view.tokens = &.{.{
        .id = 4,
        .kind = .creep_tumor,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = circle.centre, .radius = limits.token_radius_max + 1 },
    }};
    try std.testing.expectError(error.InvalidToken, load(arena.allocator(), &view));
}

test "the Board refuses a bad Base shape, and one Unit's mixed shapes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const Model = @import("../unit.zig").Model;
    const bad = [_]geometry.Base{
        .{ .oval = .{ .radius = 40, .half_spine = 0 } },
        .{ .cross = .{ .radius = 4, .half_spine = 300 } },
    };
    for (bad) |base| {
        var shaped = test_models[0];
        shaped.base = base;
        var unit = testUnit(1, .marine);
        unit.models = &.{shaped};
        const view = testView(&.{unit}, &.{});
        try std.testing.expectError(error.InvalidBase, load(arena.allocator(), &view));
    }
    var oval = test_models[0];
    oval.base = .{ .oval = .{ .radius = 40, .half_spine = 100 } };
    const mixed: []const Model = &.{ oval, test_models[0] };
    var unit = testUnit(1, .marine);
    unit.models = mixed;
    const view = testView(&.{unit}, &.{});
    try std.testing.expectError(error.InvalidBase, load(arena.allocator(), &view));
}

test "the Board leaves out removed terrain and destroyed Units" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var destroyed = testUnit(1, .marine);
    destroyed.destroyed = true;
    const view = testView(&.{destroyed}, &.{0});
    const board = try load(arena.allocator(), &view);
    try std.testing.expectEqual(@as(usize, 0), board.bodies.len);
    try std.testing.expect(!board.isPresent(0));
    try std.testing.expectError(error.UnitNotOnBattlefield, deployedUnit(&view, 1));
}

test "the fullest view loads in exactly board_bytes_max" {
    const model_count = limits.unit_model_count_max;
    const unit_count = limits.board_model_count_max / model_count;
    const models: [model_count]@import("../unit.zig").Model = @splat(test_models[0]);
    var units: [unit_count]Unit = undefined;
    for (&units, 0..) |*unit, index| {
        unit.* = testUnit(@intCast(index + 1), .marine);
        unit.models = &models;
    }
    var tokens: [token_file.tokens_max]token_file.Token = undefined;
    for (&tokens, 0..) |*token, index| {
        token.* = .{
            .id = @intCast(index + 1),
            .kind = .force_field,
            .owner = 0,
            .from_unit = null,
            .circle = .{ .centre = .{ .x = 2000, .y = 1000 }, .radius = 50 },
        };
    }
    var view = testView(&units, &.{});
    view.tokens = &tokens;
    var buffer: [board_bytes_max]u8 align(alignment_max) = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    const board = try load(fixed.allocator(), &view);
    try std.testing.expectEqual(limits.board_model_count_max, board.bodies.len);
    try std.testing.expectEqual(token_file.tokens_max, board.tokens.len);
}
