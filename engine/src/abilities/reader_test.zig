//! The Reader's questions about distance, sight and Creep.

const std = @import("std");
const data = @import("data");
const command = @import("../command.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const unit_file = @import("../unit.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("reader.zig").Reader;
const Scratch = @import("../query/Scratch.zig");
const Rejection = @import("../rejection.zig").Rejection;
const Token = @import("../token.zig").Token;
const Unit = unit_file.Unit;

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

/// 32 mm Bases: two centres `base_width + gap` apart leave `gap` between the edges.
const radius = 63;
const base_width = 2 * radius;

/// Units in a row on an open field, for a Reader to look at.
const Field = struct {
    arena: std.heap.ArenaAllocator,
    units: [4]Unit,
    models: [4][3]unit_file.Model,
    count: u8,
    view: GameView,
    scratch: Scratch,

    fn init(field: *Field) void {
        field.arena = .init(std.testing.allocator);
        field.scratch = .{ .arena = field.arena.allocator() };
        field.count = 0;
        field.view = .{
            .rules_version = .current,
            .round = 1,
            .phase = .movement,
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{},
            .decisions = &.{},
        };
    }

    fn deinit(field: *Field) void {
        field.arena.deinit();
    }

    /// A Unit with one Model per entry of `xs`, all at y = 1000. Ids count up from 1.
    fn add(
        field: *Field,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        xs: []const i32,
    ) ids.UnitId {
        const index = field.count;
        for (xs, field.models[index][0..xs.len]) |x, *model| model.* = .{
            .position = .{ .x = x, .y = 1000 },
            .base = .{ .circle = .{ .radius = radius } },
            .damage = 0,
        };
        field.units[index] = .{
            .id = index + 1,
            .owner = owner,
            .profile = profile,
            .deployed = true,
            .models = field.models[index][0..xs.len],
        };
        field.count += 1;
        field.view.units = field.units[0..field.count];
        field.scratch.forget();
        return index + 1;
    }

    fn reader(field: *Field) Reader {
        return .{ .view = &field.view, .scratch = &field.scratch };
    }
};

test "a target is in range at 8.00 inches and out of it at 8.01" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const user: command.AbilityOwner = .{ .unit = field.add(0, .marine, &.{500}) };
    const near = field.add(1, .marine, &.{500 + base_width + 800});
    const far = field.add(1, .marine, &.{500 + base_width + 801});
    const reader = field.reader();
    try expectEqual(null, reader.targetRefusal(user, near, 800, .{}));
    try expectEqual(Rejection.target_out_of_range, reader.targetRefusal(user, far, 800, .{}));
    try expectEqual(null, reader.targetRefusal(user, far, null, .{}));
}

test "a HIDDEN Unit is targeted from 4 inches, not from 5" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const user: command.AbilityOwner = .{ .unit = field.add(0, .marine, &.{500}) };
    const near = field.add(1, .marine, &.{500 + base_width + 400});
    const far = field.add(1, .marine, &.{500 + base_width + 500});
    field.units[near - 1].statuses.hidden = true;
    field.units[far - 1].statuses.hidden = true;
    const reader = field.reader();
    try expectEqual(null, reader.targetRefusal(user, near, 800, .{}));
    try expectEqual(Rejection.target_not_visible, reader.targetRefusal(user, far, 800, .{}));
}

test "R-126 a HIDDEN friend is no easier to target, unless Line of Sight is waived" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const user: command.AbilityOwner = .{ .unit = field.add(0, .marine, &.{500}) };
    const friend = field.add(0, .marine, &.{500 + base_width + 500});
    field.units[friend - 1].statuses.hidden = true;
    const reader = field.reader();
    try expectEqual(Rejection.target_not_visible, reader.targetRefusal(user, friend, 800, .{}));
    const waived: Reader.TargetOptions = .{ .line_of_sight = false };
    try expectEqual(null, reader.targetRefusal(user, friend, 800, waived));
}

test "a card targets what no Unit can see, and nothing in Reserves" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const user: command.AbilityOwner = .{ .unit = field.add(0, .marine, &.{500}) };
    const target = field.add(1, .marine, &.{3000});
    field.units[target - 1].statuses.hidden = true;
    const reader = field.reader();
    const card: command.AbilityOwner = .{ .card = 0 };
    try expectEqual(Rejection.target_not_visible, reader.targetRefusal(user, target, null, .{}));
    try expectEqual(null, reader.targetRefusal(card, target, null, .{}));
    field.units[target - 1].deployed = false;
    try expectEqual(Rejection.target_illegal, reader.targetRefusal(card, target, null, .{}));
}

test "ON CREEP is within 6 inches of any Creep Tumor, an enemy's too" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const near = field.add(0, .roach, &.{500});
    const far = field.add(0, .roach, &.{499});
    field.view.tokens = &.{tumorAt(500 + base_width + 600, 1)};
    field.scratch.forget();
    const reader = field.reader();
    try expect(reader.onCreep(near));
    try expect(!reader.onCreep(far));
}

test "a Source of Creep puts Ground Zerg Units ON CREEP" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const roach = field.add(0, .roach, &.{500});
    _ = field.add(1, .bile_launcher, &.{500 + base_width + 600});
    const reader = field.reader();
    try expect(reader.onCreep(roach));
    field.units[1].deployed = false;
    try expect(!reader.onCreep(roach));
}

test "a Flying or non-Zerg Unit is never ON CREEP" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const marine = field.add(0, .marine, &.{500});
    const raven = field.add(0, .raven, &.{900});
    field.view.tokens = &.{tumorAt(700, 0)};
    field.scratch.forget();
    const reader = field.reader();
    try expect(!reader.onCreep(marine));
    try expect(!reader.onCreep(raven));
}

test "the closest enemies are every one at the smallest distance, from any Model" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const user = field.add(0, .marine, &.{ 500, 1500 });
    const left = field.add(1, .marine, &.{500 - base_width - 200});
    const right = field.add(1, .marine, &.{1500 + base_width + 200});
    _ = field.add(1, .marine, &.{1500 + base_width + 900});
    const reader = field.reader();
    var found: [geometry.limits.board_model_count_max]ids.UnitId = undefined;
    const closest = reader.closestEnemies(user, &found);
    try std.testing.expectEqualSlices(ids.UnitId, &.{ left, right }, closest);
}

test "the Models of one Unit within a distance of another are counted" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const medics = field.add(0, .medic, &.{ 500, 700, 900 });
    const marines = field.add(0, .marine, &.{900 + base_width + 300});
    const reader = field.reader();
    try expectEqual(1, reader.modelsWithin(medics, marines, 300));
    try expectEqual(2, reader.modelsWithin(medics, marines, 500));
    try expectEqual(1, reader.modelsWithin(marines, medics, 500));
}

test "an enemy Model within a distance of a circle is found, a friend's is not" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    _ = field.add(0, .marine, &.{500});
    _ = field.add(1, .marine, &.{2000});
    const reader = field.reader();
    const spot: geometry.Circle = .{ .centre = .{ .x = 1000, .y = 1000 }, .radius = radius };
    const gap = 2000 - 1000 - 2 * radius;
    try expect(reader.enemyModelWithin(0, spot, gap));
    try expect(!reader.enemyModelWithin(0, spot, gap - 1));
    try expect(!reader.enemyModelWithin(1, spot, 300));
}

test "a Unit is within a token's distance by any Model, measured to the token's edge" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const unit = field.add(0, .roach, &.{ 100, 500 });
    field.view.tokens = &.{tumorAt(500 + base_width + 100, 0)};
    field.scratch.forget();
    const reader = field.reader();
    try expect(reader.tokenWithin(unit, 7, 100));
    try expect(!reader.tokenWithin(unit, 7, 99));
    try expect(!reader.tokenWithin(unit, 8, 100));
}

/// A Creep Tumor with the id 7, as wide as a 32 mm Base.
fn tumorAt(x: i32, owner: ids.PlayerId) Token {
    return .{
        .id = 7,
        .kind = .creep_tumor,
        .owner = owner,
        .from_unit = null,
        .circle = .{ .centre = .{ .x = x, .y = 1000 }, .radius = radius },
    };
}
