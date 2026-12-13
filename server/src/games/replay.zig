//! A finished game, to watch again: the view it began with and each command's events.

const std = @import("std");
const api = @import("api");
const engine = @import("engine");
const envelope = @import("envelope");
const Store = @import("../store/Store.zig");
const games = @import("../store/games.zig");
const game_setup = @import("../rooms/setup.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.replay);

/// Null unless `export.json` would answer: finished, and not withheld (ADR-0029, ADR-0012).
/// `error.ExportTooLarge`, or `error.Corrupt` when the stored game no longer loads.
pub fn replayOf(store: *Store, arena: Allocator, game_id: api.GameId) !?envelope.Replay {
    const exported = try games.exportFinished(store, arena, game_id) orelse return null;
    // This game's own Setup and seed, as `Room.load` uses; the seed stays here.
    const stored = try games.loadForRoom(store, arena, game_id) orelse return null;
    const state = try game_setup.open(arena, arena, game_id, stored);
    var steps: std.ArrayList([]const engine.Event) = .empty;
    for (exported.commands) |row| {
        // A room entry (flag, play-on, save, clock) changes no view.
        if (row.user_id == null) continue;
        const events = std.json.parseFromSliceLeaky(
            []const engine.Event,
            arena,
            row.events_json,
            .{},
        ) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            const what = "game {d}: row {d} of its log does not parse: {t}";
            log.warn(what, .{ game_id, row.seq, err });
            return error.Corrupt;
        };
        try steps.append(arena, events);
    }
    // Not redacted: a finished game hides nothing (ADR-0012).
    return .{ .start = state.public, .steps = steps.items };
}
