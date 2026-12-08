//! A `GameView` as the geometry's `Board`. The view may come from JavaScript, so everything the
//! geometry only asserts is checked here and refused.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const abilities = @import("../abilities.zig");
const content = @import("../content.zig");
const characteristics = @import("../rules/characteristics.zig");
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

/// Every Model and token on the battlefield and the terrain still on it. The view must outlive
/// the result.
pub fn load(arena: Allocator, view: *const GameView) Error!*const geometry.Board {
    view.map.validate() catch return error.InvalidMap;
    // Also bounds the search for repeated ids.
    if (view.units.len > limits.board_model_count_max) return error.TooManyUnits;
    var bodies: std.ArrayList(geometry.Body) = .empty;
    for (view.units, 0..) |unit, index| {
        for (view.units[0..index]) |other| {
            if (other.id == unit.id) return error.DuplicateUnit;
        }
        // The rules index the players by a Unit's owner.
        if (unit.owner >= ids.player_count) return error.PlayerOutOfRange;
        if (unit.onBattlefield()) try appendBodies(arena, &bodies, view, unit);
    }
    const board = try arena.create(geometry.Board);
    const models: geometry.Board = .init(&view.map, view.present(), bodies.items);
    board.* = models.withTokens(try tokenBodies(arena, view));
    return board;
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
    movement: characteristics.MovementRules,
    /// Horizontal, in 1/100 inch.
    coherency_distance: i32 = limits.coherency_distance,
};

/// What the Unit's passives and Effects say of how it moves. The server's moves and the
/// previews both ask it, so they agree.
pub fn moveRulesOf(reader: *const Reader, unit: ids.UnitId) MoveRules {
    return moveRulesWith(abilities.ability, reader, unit);
}

/// `moveRulesOf` with the abilities' code from `lookup`, so tests can supply their own.
pub fn moveRulesWith(
    comptime lookup: abilities.Lookup,
    reader: *const Reader,
    unit: ids.UnitId,
) MoveRules {
    var movement: characteristics.Question = .{ .movement_rules = .{ .unit = unit } };
    characteristics.askWith(lookup, reader, unit, &movement);
    var coherency: characteristics.Question = .{ .coherency = .{ .unit = unit } };
    characteristics.askWith(lookup, reader, unit, &coherency);
    const distance = coherency.coherency.distance orelse limits.coherency_distance;
    return .{
        .movement = movement.movement_rules,
        .coherency_distance = std.math.clamp(distance, 0, limits.distance_query_max),
    };
}

/// The mover a Model of the Unit is, moving by `rules`.
pub fn moverOf(body: geometry.Body, rules: MoveRules) geometry.obstacles.Mover {
    const asked = rules.movement;
    return .{
        .unit = body.unit,
        .owner = body.owner,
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

pub fn isFlying(profile: *const data.UnitProfile) bool {
    const tags = profile.combat_tags;
    return std.mem.findScalar(@TypeOf(tags[0]), tags, .flying) != null;
}

/// A Model of a deployed Unit, as the geometry sees it.
pub fn bodyOf(version: RulesVersion, unit: *const Unit, model: ids.ModelIndex) geometry.Body {
    const profile = profileOf(version, unit);
    return .{
        .unit = unit.id,
        .owner = unit.owner,
        .model = model,
        .circle = .{
            .centre = unit.models[model].position,
            .radius = unit.models[model].base.circle.radius,
        },
        .size = characteristics.sizeOf(version, unit),
        .flying = isFlying(profile),
        .burrowed = unit.statuses.burrowed,
    };
}

fn appendBodies(
    arena: Allocator,
    bodies: *std.ArrayList(geometry.Body),
    view: *const GameView,
    unit: Unit,
) Error!void {
    if (unit.models.len > limits.unit_model_count_max) return error.TooManyModels;
    if (bodies.items.len + unit.models.len > limits.board_model_count_max) {
        return error.TooManyModels;
    }
    for (unit.models, 0..) |model, index| {
        const radius = model.base.circle.radius;
        if (radius < 1 or radius > limits.base_radius_max) return error.InvalidBase;
        // A Unit's Models share one card, and so one Base.
        if (radius != unit.models[0].base.circle.radius) return error.InvalidBase;
        if (!onBattlefield(&view.map, model.position)) return error.OutsideBattlefield;
        try bodies.append(arena, bodyOf(view.rules_version, &unit, @intCast(index)));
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
