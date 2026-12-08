//! What a Unit's Activation waits for, and the only code that finds or edits one. The Unit Turn
//! machine in `activation.zig` reads and writes these through here.

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const ids = @import("../ids.zig");
const stack = @import("../decision_stack.zig");
const actions = @import("../action.zig");
const ActivationCommand = @import("activation_command.zig").ActivationCommand;
const Decision = @import("../decision.zig").Decision;
const Exec = @import("../exec.zig").Exec;
const State = @import("../state.zig").State;
const Stage = Decision.UnitTurn.Stage;

/// Waits for what an Action or ability asks, then moves the Unit Turn on.
pub const ActivationResolution = struct {
    unit: ids.UnitId,
    waiting: Waiting,

    pub const Waiting = union(enum) {
        /// Moves the Unit Turn on, reports the Action, or ends the Activation.
        turn: Turn,
        /// The Unit Turn is not open yet: the command is still revealing a hidden Unit.
        revealing: Turn,
        /// The command waits for what a Trigger of its start asked; it runs on resuming.
        deferred: Deferred,
        /// It waits beneath a Borrowed Action's Unit Turn, for what follows it (R-116).
        after_borrowed: Borrowed,
    };
};

pub const Turn = struct {
    /// The stage the Unit Turn reaches; it never goes back.
    stage: Stage = .after_action,
    /// The Action under way, whose `action_resolved` fires once it is over.
    action: ?actions.ActionKind = null,
    /// The Activation ends when this resumes, once its Action is reported resolved.
    ends: bool = false,
};

pub const Deferred = struct {
    turn: Turn,
    command: ActivationCommand,
};

/// What follows a Borrowed Action (R-116), and whose ability gave it.
pub const Borrowed = struct {
    player: ids.PlayerId,
    ability: data.AbilityId,
    non_lethal: u16 = 0,
    /// The Unit's fired weapons before it: those it fires in the Borrowed Action are forgotten.
    fired_before: u8 = 0,
};

/// The topmost Resolution of the Unit's Activation. One beneath a Borrowed Action's Unit Turn is
/// not the Activation's.
pub fn indexOf(state: *const State, unit: ids.UnitId) ?usize {
    var index = state.resolving.len;
    while (index > 0) {
        index -= 1;
        const resolution = state.resolving[index];
        if (resolution.kind != .activation) continue;
        const found = resolution.kind.activation;
        if (found.unit == unit and found.waiting != .after_borrowed) return index;
    }
    return null;
}

/// The Resolution whose command is still revealing a hidden Unit.
pub fn revealingIndex(state: *const State) ?usize {
    for (state.resolving, 0..) |resolution, index| {
        if (resolution.kind != .activation) continue;
        if (resolution.kind.activation.waiting == .revealing) return index;
    }
    return null;
}

/// The Unit taking a Borrowed Action: what follows it waits until its Unit Turn is gone.
pub fn borrowing(state: *const State) ?ids.UnitId {
    for (state.resolving) |resolution| {
        if (resolution.kind != .activation) continue;
        const found = resolution.kind.activation;
        if (found.waiting == .after_borrowed) return found.unit;
    }
    return null;
}

/// The Resolution at `index`, to write. The Resolutions are copied first: a snapshot of the
/// State (`deferCommand`, `performDeferred`) keeps the slice it holds.
pub fn edit(exec: *Exec, index: usize) Exec.Error!*ActivationResolution {
    const resolving = try stack.writable(exec);
    assert(resolving[index].kind == .activation);
    return &resolving[index].kind.activation;
}

/// The Unit Turn's part of a Resolution that is not waiting beneath a Borrowed Action.
pub fn turnOf(resolution: *ActivationResolution) *Turn {
    return switch (resolution.waiting) {
        .turn, .revealing => |*turn| turn,
        .deferred => |*deferred| &deferred.turn,
        // `indexOf` skips it.
        .after_borrowed => unreachable,
    };
}

const Resolution = @import("../resolution.zig").Resolution;

fn resolutionOf(unit: ids.UnitId, waiting: ActivationResolution.Waiting) Resolution {
    const activation: ActivationResolution = .{ .unit = unit, .waiting = waiting };
    return .{ .waits_on_depth = 1, .kind = .{ .activation = activation } };
}

const borrowed_test: Borrowed = .{ .player = 0, .ability = .stimpack };

test "indexOf finds the topmost Resolution of the Unit, skipping a Borrowed Action's" {
    const held = [_]Resolution{
        resolutionOf(1, .{ .turn = .{} }),
        resolutionOf(2, .{ .turn = .{} }),
        resolutionOf(1, .{ .revealing = .{} }),
        resolutionOf(1, .{ .after_borrowed = borrowed_test }),
    };
    var state: State = undefined;
    state.resolving = &held;
    try std.testing.expectEqual(2, indexOf(&state, 1).?);
    try std.testing.expectEqual(1, indexOf(&state, 2).?);
    try std.testing.expectEqual(null, indexOf(&state, 3));
    try std.testing.expectEqual(1, borrowing(&state).?);
    try std.testing.expectEqual(2, revealingIndex(&state).?);
}

test "edit changes a copy: the slice a snapshot holds stays as it was" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    }, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    try stack.wait(&exec, .{ .activation = .{ .unit = 1, .waiting = .{ .turn = .{} } } });
    const before = state.resolving;
    const edited = try edit(&exec, 0);
    turnOf(edited).ends = true;
    try std.testing.expect(!before[0].kind.activation.waiting.turn.ends);
    try std.testing.expect(state.resolving[0].kind.activation.waiting.turn.ends);
}

test "turnOf reaches the Turn of every state but a Borrowed Action's" {
    var turning: ActivationResolution = .{ .unit = 1, .waiting = .{ .turn = .{} } };
    var revealing: ActivationResolution = .{ .unit = 1, .waiting = .{ .revealing = .{} } };
    var deferred: ActivationResolution = .{ .unit = 1, .waiting = .{ .deferred = .{
        .turn = .{ .action = .move },
        .command = .{ .hold = .{ .unit = 1 } },
    } } };
    turnOf(&turning).stage = .in_action;
    turnOf(&revealing).ends = true;
    try std.testing.expectEqual(.move, turnOf(&deferred).action.?);
    try std.testing.expectEqual(.in_action, turning.waiting.turn.stage);
    try std.testing.expect(revealing.waiting.revealing.ends);
}
