//! Who may read or resume a game, for handlers.

const std = @import("std");
const api = @import("api");
const Store = @import("../store/Store.zig");
const games = @import("../store/games.zig");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// Any signed-in user may look a game up; `seat` says whether they play in it.
pub const info = games.info;
pub const activeGameOf = games.activeGameOf;
pub const liveTimedGamesOf = games.liveTimedGamesOf;
pub const Player = games.Player;
pub const createFromTable = games.createFromTable;
pub const createResumed = games.createResumed;
/// Open to anyone: only a finished game has an export.
pub const exportFinished = games.exportFinished;
/// For a room checking whether its game ended elsewhere. Unchecked: the room has already
/// found the user in a seat.
pub const loadForRoom = games.loadForRoom;

/// What a table that resumes a saved game is made from.
pub const Resumable = struct {
    host_side: u8,
    opponent_id: api.UserId,
    /// The host's first.
    factions: [2]api.Faction,
    settings: api.TableSettings,
};

/// Only a player of a saved game resumes it. `error.GameMissing`, `error.NotAPlayer`,
/// `error.NotSaved`, `error.ResumeGone` (its settings no longer parse, or it is a Closed Lists
/// save already resumed).
pub fn resumable(
    store: *Store,
    arena: Allocator,
    game_id: api.GameId,
    user_id: api.UserId,
) !Resumable {
    const saved = try games.info(store, arena, game_id, user_id) orelse return error.GameMissing;
    const side = saved.seat orelse return error.NotAPlayer;
    assert(side < 2);
    if (saved.status != .saved) return error.NotSaved;
    const settings = try games.resumeSettings(store, arena, game_id) orelse
        return error.ResumeGone;
    return .{
        .host_side = side,
        .opponent_id = saved.players[1 - side].user.id,
        .factions = .{ saved.players[side].faction, saved.players[1 - side].faction },
        .settings = settings,
    };
}
