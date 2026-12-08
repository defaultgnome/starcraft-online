//! A stored game and the two checks of it: running its commands again gives its events, and
//! applying its events to the opening view gives the view the server held.

const std = @import("std");
const engine = @import("engine");
const Allocator = std.mem.Allocator;

pub const Sent = struct { player: engine.PlayerId, command: engine.Command };

/// What a replay file holds.
pub const Replay = struct {
    setup: engine.Setup,
    seed: u64,
    rules_version: engine.RulesVersion,
    /// Accepted commands only.
    commands: []const Sent,
    /// What each command gave, in the same order.
    events: []const []const engine.Event,
};

pub fn write(replay: Replay, writer: *std.Io.Writer) !void {
    try std.json.Stringify.value(replay, .{}, writer);
}

pub fn parse(arena: Allocator, json: []const u8) !Replay {
    return std.json.parseFromSliceLeaky(Replay, arena, json, .{});
}

/// Both checks, giving the view the game ends with. `failed_at` ends as the index of the command
/// that failed one. Memory grows in `arena`.
pub fn verify(arena: Allocator, replay: Replay, failed_at: *usize) !engine.GameView {
    failed_at.* = 0;
    if (replay.commands.len != replay.events.len) return error.ReplayMalformed;
    const opening = try engine.newGame(arena, replay.setup, replay.rules_version, replay.seed);
    var state = opening.state;
    var applied = try copyOf(arena, state.public);
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    for (replay.commands, replay.events, 0..) |sent, stored, index| {
        failed_at.* = index;
        const result = try engine.step(arena, &scratch, &state, sent.player, sent.command);
        if (result == .rejected) return error.ReplayRefused;
        try expectSameJson(arena, stored, result.accepted);
        try expectRebuilt(arena, &applied, stored, state.public);
    }
    return state.public;
}

/// The hash of a view as sixteen hex digits, in a buffer on the stack: nothing is left behind.
pub fn hashOf(seen: *const engine.GameView) [16]u8 {
    var buffer: [1024]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&buffer);
    const digits = engine.query.hashView(fixed.allocator(), seen) catch unreachable;
    return digits[0..16].*;
}

/// Applying `events` to `applied` must give the view the server holds.
pub fn expectRebuilt(
    arena: Allocator,
    applied: *engine.GameView,
    events: []const engine.Event,
    held: engine.GameView,
) !void {
    for (events) |event| try engine.apply(arena, applied, event);
    if (!std.mem.eql(u8, &hashOf(applied), &hashOf(&held))) {
        return error.ReplayDesync;
    }
}

/// A view that shares no memory with `view`, as a browser that parsed it would hold.
pub fn copyOf(arena: Allocator, view: engine.GameView) !engine.GameView {
    const json = try std.json.Stringify.valueAlloc(arena, view, .{});
    return std.json.parseFromSliceLeaky(engine.GameView, arena, json, .{
        .allocate = .alloc_always,
    });
}

fn expectSameJson(
    arena: Allocator,
    stored: []const engine.Event,
    given: []const engine.Event,
) !void {
    const expected = try std.json.Stringify.valueAlloc(arena, stored, .{});
    const actual = try std.json.Stringify.valueAlloc(arena, given, .{});
    if (!std.mem.eql(u8, expected, actual)) return error.ReplayDiffers;
}
