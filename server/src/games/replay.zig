//! A finished game, to watch again: the view it began with and each command's events, re-run
//! from its commands and seed.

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
    // Opened twice: `step` changes its State in place, and the start must not change with it.
    const start = try game_setup.open(arena, arena, game_id, stored);
    var state = try game_setup.open(arena, arena, game_id, stored);
    var scratch: std.heap.ArenaAllocator = .init(arena);
    var steps: std.ArrayList([]const engine.Event) = .empty;
    // ponytail: the State's garbage stays in the request arena; compact like
    // `Room.compactWhenLarge` if long replays get heavy.
    for (exported.commands) |row| {
        // A room entry (flag, play-on, save, clock) changes no view.
        const user_id = row.user_id orelse continue;
        const seat = std.mem.findScalar(api.UserId, &stored.players, user_id) orelse
            return error.Corrupt;
        const asked = std.json.parseFromSliceLeaky(
            engine.Command,
            arena,
            row.command_json,
            .{},
        ) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            const what = "game {d}: row {d} of its log does not parse: {t}";
            log.warn(what, .{ game_id, row.seq, err });
            return error.Corrupt;
        };
        const stepped = try engine.step(arena, &scratch, &state, @intCast(seat), asked);
        switch (stepped) {
            .accepted => |events| try steps.append(arena, events),
            .rejected => {
                log.warn("game {d}: row {d} of its log no longer replays", .{ game_id, row.seq });
                return error.Corrupt;
            },
        }
    }
    // Not redacted: a finished game hides nothing (ADR-0012).
    return .{ .start = start.public, .steps = steps.items };
}
