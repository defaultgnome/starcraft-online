//! What a Unit may do now in the order of Activations: read-only questions about a view.

const std = @import("std");
const assert = std.debug.assert;
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const morph = @import("../abilities/morph.zig");
const summon = @import("../abilities/summon.zig");
const supply = @import("../rules/supply.zig");
const scene = @import("scene.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("../abilities/reader.zig").Reader;
const Scratch = @import("Scratch.zig");
const Unit = @import("../unit.zig").Unit;

/// Whether `unit` may be Activated now. The view must load as a board.
pub fn unitMayActivate(view: *const GameView, unit: ids.UnitId) bool {
    if (forcedNext(view)) |forced| return forced == unit;
    if (waitsForParent(view, unit)) return false;
    return mayActivateNow(view, unit);
}

/// The Unit that must be Activated next (R-114, R-115), while it still may be.
pub fn forcedNext(view: *const GameView) ?ids.UnitId {
    const next = view.next_activation orelse return null;
    return if (mayActivateNow(view, next)) next else null;
}

/// The player's eligible Unit with the lowest id: `units` ascend by id.
pub fn eligibleUnit(view: *const GameView, player: ids.PlayerId) ?ids.UnitId {
    for (view.units) |unit| {
        if (unit.owner == player and unitMayActivate(view, unit.id)) return unit.id;
    }
    return null;
}

/// R-116: whether `unit` may take a Borrowed Action now: another Unit's Unit Turn is open, none
/// borrowed already, and the Unit has an action of the Phase to take.
pub fn canBorrow(view: *const GameView, unit: ids.UnitId) bool {
    var active: ?ids.UnitId = null;
    for (view.decisions) |decision| {
        if (decision != .unit_turn) continue;
        // A second Unit's Unit Turn is a Borrowed Action under way.
        if (active != null and active.? != decision.unit_turn.unit) return false;
        active = decision.unit_turn.unit;
    }
    return canBorrowFrom(view, active orelse return false, unit);
}

/// `canBorrow` with `active` the Unit being Activated: at the `activation` Decision, a use for
/// the Unit about to activate opens its Unit Turn before it borrows (`handleActivationCommand`).
pub fn canBorrowFrom(view: *const GameView, active: ids.UnitId, unit: ids.UnitId) bool {
    if (active == unit) return false;
    const found = view.findUnit(unit) orelse return false;
    if (!found.onBattlefield()) return false;
    return switch (view.phase) {
        .movement, .assault => true,
        .combat => engaged(view, unit),
        .scoring => false,
    };
}

/// Whether the Unit's Activation is past the start of its Action.
pub fn actionTaken(view: *const GameView, unit: ids.UnitId) bool {
    var index = view.decisions.len;
    while (index > 0) {
        index -= 1;
        switch (view.decisions[index]) {
            .unit_turn => |turn| if (turn.unit == unit) return turn.stage != .before_action,
            else => {},
        }
    }
    return false;
}

/// Whether `unit` may be Activated now, were nothing forced to come first.
pub fn mayActivateNow(view: *const GameView, unit: ids.UnitId) bool {
    const found = view.findUnit(unit) orelse return false;
    if (found.destroyed or view.players[found.owner].passed) return false;
    if (found.activated_in == view.phase or morph.barred(found)) return false;
    return switch (view.phase) {
        .movement => found.deployed or affordable(view, found),
        .assault => found.onBattlefield(),
        .combat => found.onBattlefield() and engaged(view, unit),
        .scoring => false,
    };
}

/// R-114: a Summoned Unit activates only right after its parent, while that is on the
/// battlefield.
fn waitsForParent(view: *const GameView, unit: ids.UnitId) bool {
    const parent = summon.parentOf(view.findUnit(unit) orelse return false) orelse return false;
    const found = view.findUnit(parent) orelse return false;
    return found.onBattlefield();
}

/// 8.3.2: a Unit in Reserves can only be fielded within the Available Supply.
fn affordable(view: *const GameView, unit: *const Unit) bool {
    // Supply is read from the cards alone; nothing is allocated.
    const reader: Reader = .{ .view = view };
    const available = supply.availableSupply(&reader, unit.owner) orelse return true;
    return supply.poolSupply(&reader, unit.id) <= available;
}

/// `unitMayActivate` has no allocator to take: the Board is built on the stack.
fn engaged(view: *const GameView, unit: ids.UnitId) bool {
    var buffer: [scene.board_bytes_max]u8 align(@alignOf(geometry.Body)) = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    var scratch: Scratch = .{ .arena = fixed.allocator() };
    const reader: Reader = .{ .view = view, .scratch = &scratch };
    const found = reader.engaged(unit);
    // The buffer holds the fullest Board that loads.
    assert(scratch.failure == null);
    return found;
}

const Decision = @import("../decision.zig").Decision;

fn onField(id: ids.UnitId, owner: ids.PlayerId) Unit {
    return .{
        .id = id,
        .owner = owner,
        .profile = .marine,
        .deployed = true,
        .models = &.{.{
            .position = .{ .x = 500, .y = 500 },
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        }},
    };
}

fn assaultView(roster: []const Unit, decisions: []const Decision) GameView {
    return .{
        .rules_version = .current,
        .round = 1,
        .phase = .assault,
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = roster,
        .decisions = decisions,
    };
}

test "the Unit forced to come next bars every other Unit" {
    const roster = [_]Unit{ onField(1, 0), onField(2, 0) };
    var view = assaultView(&roster, &.{});
    try std.testing.expect(unitMayActivate(&view, 1));
    try std.testing.expectEqual(1, eligibleUnit(&view, 0).?);
    view.next_activation = 2;
    try std.testing.expectEqual(2, forcedNext(&view).?);
    try std.testing.expect(!unitMayActivate(&view, 1));
    try std.testing.expect(unitMayActivate(&view, 2));
    try std.testing.expectEqual(2, eligibleUnit(&view, 0).?);
}

test "a Summoned Unit waits for its parent while that is on the battlefield" {
    var roster = [_]Unit{ onField(1, 0), onField(2, 0) };
    roster[1].summoned_by = 1;
    const view = assaultView(&roster, &.{});
    try std.testing.expect(mayActivateNow(&view, 2));
    try std.testing.expect(!unitMayActivate(&view, 2));
    roster[0].destroyed = true;
    try std.testing.expect(unitMayActivate(&view, 2));
}

test "the Action is taken from the Unit Turn's stage on" {
    const roster = [_]Unit{onField(1, 0)};
    var turn = [_]Decision{.{ .unit_turn = .{ .player = 0, .unit = 1, .stage = .before_action } }};
    const view = assaultView(&roster, &turn);
    try std.testing.expect(!actionTaken(&view, 1));
    try std.testing.expect(!actionTaken(&view, 2));
    turn[0].unit_turn.stage = .in_action;
    try std.testing.expect(actionTaken(&view, 1));
    turn[0].unit_turn.stage = .after_action;
    try std.testing.expect(actionTaken(&view, 1));
}
