//! A `GameView` as the geometry's `Board`. The view may come from JavaScript, so everything the
//! geometry only asserts is checked here and refused.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const Battlefield = @import("../battlefield.zig").Battlefield;
const GameView = @import("../game_view.zig").GameView;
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
};

/// Hard limit, rules: the Size of a Unit with the SIEGE MODE Status (Mode Transformation).
const siege_mode_size = 3;

/// Every Model on the battlefield and the terrain still on it. The view must outlive the result.
pub fn load(arena: Allocator, view: *const GameView) Error!*const geometry.Board {
    view.map.validate() catch return error.InvalidMap;
    // Also bounds the search for repeated ids.
    if (view.units.len > limits.board_model_count_max) return error.TooManyUnits;
    var bodies: std.ArrayList(geometry.Body) = .empty;
    for (view.units, 0..) |unit, index| {
        for (view.units[0..index]) |other| {
            if (other.id == unit.id) return error.DuplicateUnit;
        }
        if (unit.deployed and !unit.destroyed) try appendBodies(arena, &bodies, view, unit);
    }
    const board = try arena.create(geometry.Board);
    board.* = .init(&view.map, view.present(), bodies.items);
    return board;
}

/// The Unit `id`, which has Models on the battlefield.
pub fn deployedUnit(view: *const GameView, id: ids.UnitId) Error!*const Unit {
    const unit = view.findUnit(id) orelse return error.UnknownUnit;
    if (!unit.deployed or unit.destroyed) return error.UnitNotOnBattlefield;
    if (unit.models.len == 0) return error.UnitNotOnBattlefield;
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
        .size = sizeOf(profile, unit),
        .flying = isFlying(profile),
        .burrowed = unit.statuses.burrowed,
    };
}

/// The printed Size as the Unit's Statuses change it.
fn sizeOf(profile: *const data.UnitProfile, unit: *const Unit) u8 {
    if (unit.statuses.burrowed) return 0;
    if (unit.statuses.siege_mode) return siege_mode_size;
    // Only a Flying card has no Size.
    return profile.size orelse 0;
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
