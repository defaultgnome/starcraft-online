//! The working copy one `step` changes. Every change to the view is an event, applied with the
//! same `apply` the browser runs, so both see the same game.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const ids = @import("ids.zig");
const dice = @import("dice.zig");
const applying = @import("apply.zig");
const redaction = @import("view_redaction.zig");
const Decision = @import("decision.zig").Decision;
const Event = @import("event.zig").Event;
const DicePurpose = @import("event.zig").DicePurpose;
const GameView = @import("game_view.zig").GameView;
const Reader = @import("abilities/reader.zig").Reader;
const Scratch = @import("query/Scratch.zig");
const Resolution = @import("resolution.zig").Resolution;
const State = @import("state.zig").State;

/// Hard limit: no command resolves into this many events.
const events_per_command_max = 4096;

pub const Exec = struct {
    /// Outlives the State: what a command adds to the State is allocated here.
    arena: Allocator,
    state: *State,
    events: std.ArrayList(Event) = .empty,
    /// The Boards of the views read while the command runs.
    scratch: Scratch,

    pub const Error = Allocator.Error;

    /// The Scratch shares `arena` here; `step` gives it memory of its own, reset per command.
    pub fn init(arena: Allocator, state: *State) Exec {
        return .{ .arena = arena, .state = state, .scratch = .{ .arena = arena } };
    }

    /// Where the command stood: what `rollBack` returns to.
    pub const Mark = struct { state: State, events: usize };

    /// `step` already relies on this: a State copied by value is a snapshot, as what a command
    /// adds to it is newly allocated (copy-on-write), never changed in place.
    pub fn mark(exec: *const Exec) Mark {
        return .{ .state = exec.state.*, .events = exec.events.items.len };
    }

    /// Undoes everything since `taken`: the State, the events, and (the dice being in the State)
    /// the Rolls they used.
    pub fn rollBack(exec: *Exec, taken: Mark) void {
        assert(exec.events.items.len >= taken.events);
        exec.state.* = taken.state;
        exec.events.shrinkRetainingCapacity(taken.events);
        // The Boards cached were read from views that are gone.
        exec.scratch.forget();
    }

    pub fn view(exec: *const Exec) *const GameView {
        return &exec.state.public;
    }

    /// A Reader of the view as it is now. Keep `exec` where it is while the Reader is in use.
    pub fn reader(exec: *Exec) Reader {
        return exec.readerOf(exec.view());
    }

    /// A Reader of another view, such as one with a part of the State undone.
    pub fn readerOf(exec: *Exec, view_read: *const GameView) Reader {
        return .{ .view = view_read, .arena = exec.arena, .scratch = &exec.scratch };
    }

    /// The server's own events always apply. However a game ends, the hidden Units are
    /// revealed first, so a redacted view that applies the events ends up seeing them too.
    pub fn emit(exec: *Exec, event: Event) Error!void {
        if (event == .game_ended) try exec.revealHidden();
        try exec.record(event);
    }

    fn revealHidden(exec: *Exec) Error!void {
        if (exec.view().roster != .closed) return;
        for (exec.view().units) |unit| {
            if (redaction.isHidden(&unit)) try exec.record(.{ .unit_revealed = unit });
        }
    }

    fn record(exec: *Exec, event: Event) Error!void {
        assert(exec.events.items.len < events_per_command_max);
        // Events are sent as they are, so none may leak a Closed Lists Unit (ADR-0012).
        assert(!redaction.namesHidden(exec.view(), event));
        applying.apply(exec.arena, &exec.state.public, event) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };
        exec.scratch.forget();
        try exec.events.append(exec.arena, event);
    }

    /// The returned faces live in `arena`.
    pub fn rollD6(
        exec: *Exec,
        count: u8,
        player: ?ids.PlayerId,
        purpose: DicePurpose,
        target_number: ?u4,
    ) Error![]const Event.DieFace {
        const faces = try exec.arena.alloc(Event.DieFace, count);
        for (faces) |*face| face.* = exec.nextFace();
        try exec.emit(.{ .dice_rolled = .{
            .results = faces,
            .player = player,
            .purpose = purpose,
            .target_number = target_number,
        } });
        return faces;
    }

    pub fn pushDecision(exec: *Exec, decision: Decision) Error!void {
        try exec.emit(.{ .decision_pushed = decision });
    }

    pub fn popDecision(exec: *Exec) Error!void {
        try exec.emit(.decision_resolved);
    }

    /// Push a Resolution before the Decision it waits for. It resumes once no Decision is left
    /// above the stack as it is now: at once if none was pushed.
    pub fn pushResolution(exec: *Exec, kind: Resolution.Kind) Error!void {
        const held = exec.state.resolving;
        assert(held.len < applying.decision_stack_depth_max);
        const resolving = try exec.arena.alloc(Resolution, held.len + 1);
        @memcpy(resolving[0..held.len], held);
        resolving[held.len] = .{
            .waits_on_depth = @intCast(exec.view().decisions.len + 1),
            .kind = kind,
        };
        exec.state.resolving = resolving;
    }

    pub fn popResolution(exec: *Exec) Resolution {
        const held = exec.state.resolving;
        assert(held.len > 0);
        exec.state.resolving = held[0 .. held.len - 1];
        return held[held.len - 1];
    }

    fn nextFace(exec: *Exec) Event.DieFace {
        const forced = exec.state.forced_dice;
        if (forced.len == 0) return dice.rollD6(exec.state.prng.random());
        assert(forced[0] >= 1);
        assert(forced[0] <= 6);
        exec.state.forced_dice = forced[1..];
        return forced[0];
    }
};
