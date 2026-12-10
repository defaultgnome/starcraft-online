//! What an ability's `check` and `gate` ask about the targets a use names, shared by the ability
//! files. Each function has the `check`/`gate` shape (`fn (*const Reader, Use) ?Rejection`) so it
//! can be set as one directly; the ones that take a rule take one extra argument.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const eligibility = @import("../query/eligibility.zig");
const GameView = @import("../game_view.zig").GameView;
const ids = @import("../ids.zig");
const unit_file = @import("../unit.zig");
const Reader = @import("reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Scratch = @import("../query/Scratch.zig");
const tokens = @import("tokens.zig");
const Trigger = @import("../trigger.zig").Trigger;
const WeaponPhase = @import("../effect.zig").WeaponPhase;

pub const Side = enum {
    enemy,
    friend,
    /// A friend other than the acting Unit.
    other_friend,
};

/// What a use that names exactly one Unit may name.
pub const UnitRule = struct {
    side: Side,
    /// In 1/100 inch; null is no range.
    range: ?i32 = null,
    /// False: `Reader.targetRefusal` is not asked, because the caller asks it (or something else)
    /// itself, at a point of its own in its order of checks.
    measured: bool = true,
    line_of_sight: bool = true,
    tag: ?data.CombatTag = null,
};

/// Why `use` may not name its targets as one Unit under `rule`, or null. Everything is
/// `.target_illegal` (the shape, the side, the tag) until the range and sight, in that order.
pub fn oneUnitRefusal(reader: *const Reader, use: abilities.Use, rule: UnitRule) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .unit) return .target_illegal;
    const unit = use.targets[0].unit;
    const friendly = reader.owner(unit) == use.player;
    switch (rule.side) {
        .enemy => if (friendly) return .target_illegal,
        .friend => if (!friendly) return .target_illegal,
        .other_friend => if (!friendly or use.acting_unit == unit) return .target_illegal,
    }
    if (rule.tag) |tag| {
        if (!reader.hasTag(unit, tag)) return .target_illegal;
    }
    if (!rule.measured) return null;
    return reader.targetRefusal(use.owner, unit, rule.range, .{
        .line_of_sight = rule.line_of_sight,
    });
}

/// The Unit `use` names, after `oneUnitRefusal` accepted it.
pub fn namedUnit(use: abilities.Use) ids.UnitId {
    std.debug.assert(use.targets.len == 1);
    return use.targets[0].unit;
}

/// An ability that takes no target.
pub fn noTarget(_: *const Reader, use: abilities.Use) ?Rejection {
    return if (use.targets.len == 0) null else .target_illegal;
}

/// No target, and a weapon a grant would change: one of `wanted`, or any for null.
pub fn weaponCheck(reader: *const Reader, use: abilities.Use, wanted: ?WeaponPhase) ?Rejection {
    if (noTarget(reader, use)) |why| return why;
    const carried = reader.loadout(use.acting_unit.?);
    for (carried.slots()) |slot| {
        if (wanted == null or slot.weapon.phase == wanted.?) return null;
    }
    return .target_illegal;
}

pub fn closeCombatCheck(reader: *const Reader, use: abilities.Use) ?Rejection {
    return weaponCheck(reader, use, .combat);
}

/// One point, where a token goes.
pub fn onePoint(_: *const Reader, use: abilities.Use) ?Rejection {
    if (use.targets.len != 1 or use.targets[0] != .point) return .target_illegal;
    return null;
}

/// The acting Unit is not Engaged.
pub fn unengaged(reader: *const Reader, use: abilities.Use) ?Rejection {
    return if (reader.engaged(use.acting_unit.?)) .unit_engaged else null;
}

/// One more token may be set.
pub fn oneToken(reader: *const Reader, _: abilities.Use) ?Rejection {
    return tokens.refusal(reader.view, 1);
}

/// "Instead of performing an action" (R-101): the acting Unit has not begun its action.
pub fn beforeAction(reader: *const Reader, use: abilities.Use) ?Rejection {
    const taken = eligibility.actionTaken(reader.view, use.acting_unit.?);
    return if (taken) .not_eligible_now else null;
}

/// The Unit whose Armour Roll the Reaction is asked about (`Ability.for_unit`).
pub fn armourRollUnit(trigger: Trigger) ids.UnitId {
    return trigger.armour_roll.unit;
}

const test_radius = 63;

/// Two Marines of player 0 (ids 1 and 2, far apart), one Marine of player 1 (id 3, next to 1),
/// one Marine of player 0 not on the battlefield (id 4).
const Field = struct {
    arena: std.heap.ArenaAllocator,
    scratch: Scratch,
    units: [4]unit_file.Unit,
    models: [4][1]unit_file.Model,
    view: GameView,

    fn init(field: *Field) void {
        field.arena = .init(std.testing.allocator);
        field.scratch = .{ .arena = field.arena.allocator() };
        const spots = [4]i32{ 500, 3000, 700, 1500 };
        const owners = [4]ids.PlayerId{ 0, 0, 1, 0 };
        for (&field.units, &field.models, spots, owners, 0..) |*unit, *model, x, owner, index| {
            model[0] = .{
                .position = .{ .x = x, .y = 1000 },
                .base = .{ .circle = .{ .radius = test_radius } },
                .damage = 0,
            };
            unit.* = .{
                .id = @intCast(index + 1),
                .owner = owner,
                .profile = .marine,
                .deployed = index != 3,
                .models = &model.*,
            };
        }
        field.view = .{
            .rules_version = .current,
            .round = 1,
            .phase = .movement,
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &field.units,
            .decisions = &.{},
        };
    }

    fn deinit(field: *Field) void {
        field.arena.deinit();
    }

    fn reader(field: *Field) Reader {
        return .{ .view = &field.view, .scratch = &field.scratch };
    }
};

fn useOn(targets: []const command.Target) abilities.Use {
    return .{
        .player = 0,
        .owner = .{ .unit = 1 },
        .ability = .stimpack,
        .acting_unit = 1,
        .targets = targets,
    };
}

test "a use names exactly one Unit" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const reader = field.reader();
    const rule: UnitRule = .{ .side = .enemy, .measured = false };
    try std.testing.expectEqual(null, oneUnitRefusal(&reader, useOn(&.{.{ .unit = 3 }}), rule));
    try std.testing.expectEqual(
        Rejection.target_illegal,
        oneUnitRefusal(&reader, useOn(&.{}), rule),
    );
    try std.testing.expectEqual(
        Rejection.target_illegal,
        oneUnitRefusal(&reader, useOn(&.{ .{ .unit = 3 }, .{ .unit = 3 } }), rule),
    );
    try std.testing.expectEqual(
        Rejection.target_illegal,
        oneUnitRefusal(&reader, useOn(&.{.{ .point = .{ .x = 1, .y = 1 } }}), rule),
    );
}

test "the side is checked, and an other friend is not the acting Unit" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const reader = field.reader();
    const enemy: UnitRule = .{ .side = .enemy, .measured = false };
    const friend: UnitRule = .{ .side = .friend, .measured = false };
    const other: UnitRule = .{ .side = .other_friend, .measured = false };
    const own = useOn(&.{.{ .unit = 1 }});
    const ally = useOn(&.{.{ .unit = 2 }});
    const foe = useOn(&.{.{ .unit = 3 }});
    try std.testing.expectEqual(Rejection.target_illegal, oneUnitRefusal(&reader, own, enemy));
    try std.testing.expectEqual(null, oneUnitRefusal(&reader, foe, enemy));
    try std.testing.expectEqual(null, oneUnitRefusal(&reader, own, friend));
    try std.testing.expectEqual(Rejection.target_illegal, oneUnitRefusal(&reader, foe, friend));
    try std.testing.expectEqual(Rejection.target_illegal, oneUnitRefusal(&reader, own, other));
    try std.testing.expectEqual(null, oneUnitRefusal(&reader, ally, other));
    try std.testing.expectEqual(Rejection.target_illegal, oneUnitRefusal(&reader, foe, other));
}

test "the tag comes before the range" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const reader = field.reader();
    const ally = useOn(&.{.{ .unit = 2 }});
    // Unit 2 is a Marine 2 700 away: Biological, so only the range refuses it.
    const near: UnitRule = .{ .side = .friend, .tag = .biological, .range = 1000 };
    try std.testing.expectEqual(Rejection.target_out_of_range, oneUnitRefusal(&reader, ally, near));
    // A Marine is not Mechanical: that is refused before the range is measured.
    const wrong: UnitRule = .{ .side = .friend, .tag = .mechanical, .range = 1000 };
    try std.testing.expectEqual(Rejection.target_illegal, oneUnitRefusal(&reader, ally, wrong));
}

test "a Unit off the battlefield, then the range, then sight are refused in that order" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const reader = field.reader();
    const rule: UnitRule = .{ .side = .friend, .range = 1000 };
    const away = useOn(&.{.{ .unit = 4 }});
    try std.testing.expectEqual(Rejection.target_illegal, oneUnitRefusal(&reader, away, rule));
    const far = useOn(&.{.{ .unit = 2 }});
    try std.testing.expectEqual(Rejection.target_out_of_range, oneUnitRefusal(&reader, far, rule));
    const unmeasured: UnitRule = .{ .side = .friend, .measured = false };
    try std.testing.expectEqual(null, oneUnitRefusal(&reader, far, unmeasured));
    try std.testing.expectEqual(2, namedUnit(far));
}

test "a use without targets, engaged and token gates" {
    var field: Field = undefined;
    field.init();
    defer field.deinit();
    const reader = field.reader();
    try std.testing.expectEqual(null, noTarget(&reader, useOn(&.{})));
    try std.testing.expectEqual(
        Rejection.target_illegal,
        noTarget(&reader, useOn(&.{.{ .unit = 2 }})),
    );
    // Unit 1 stands within Engagement Range of Unit 3, an enemy.
    try std.testing.expectEqual(Rejection.unit_engaged, unengaged(&reader, useOn(&.{})));
    try std.testing.expectEqual(null, oneToken(&reader, useOn(&.{})));
    try std.testing.expectEqual(null, beforeAction(&reader, useOn(&.{})));
}
