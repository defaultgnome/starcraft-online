//! Writes to `games` and `game_players`: the rows a table turns into, which a room loads,
//! and the finished games the dev seed makes up.

const std = @import("std");
const api = @import("api");
const engine = @import("engine");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const users = @import("users.zig");
const Allocator = std.mem.Allocator;
const assert = std.debug.assert;
const log = std.log.scoped(.games);

/// 1 for a Closed Lists game (the engine's Setup decides), else 0: `IS` keeps a missing or
/// malformed Setup from turning into NULL.
const closed_sql =
    "(CASE WHEN json_valid(setup_json) THEN json_extract(setup_json, '$.roster') END IS 'closed')";

/// A Closed Lists saved game is resumed once: a finished child's export would show both rosters
/// to a second one (ADR-0012).
const spent_sql = "(" ++ closed_sql ++
    " AND EXISTS (SELECT 1 FROM games c WHERE c.parent_game_id = games.id))";

pub const Player = struct { user_id: api.UserId, list: api.ArmyList };

pub const NewGame = struct {
    settings: api.TableSettings,
    /// In seat order.
    players: [2]Player,
    seed: [32]u8,
    /// The engine Setup `engine.newGame` accepted.
    setup_json: []const u8,
};

/// A saved game going on as a new one.
pub const ResumedGame = struct {
    parent_id: api.GameId,
    /// Unranked.
    settings: api.TableSettings,
    /// Who takes each of the saved game's seats.
    players: [2]api.UserId,
};

/// Soft limit: the games one resumed game is rebuilt from, itself included.
pub const lineage_len_max = 32;

/// One game of a lineage: its own log rows continue those of the one before.
pub const Generation = struct {
    game_id: api.GameId,
    /// Indexed by seat.
    players: [2]api.UserId,
};

/// How a game ended, to record.
pub const Outcome = struct {
    /// The winning seat; null is a draw.
    winner: ?engine.PlayerId,
    /// Indexed by seat.
    vp: [2]u32,
    now_s: u32,
};

/// What a room is built from.
pub const StoredGame = struct {
    status: api.GameStatus,
    settings_json: []const u8,
    /// Null for a game stored before rooms.
    setup_json: ?[]const u8,
    seed: []const u8,
    rules_version: []const u8,
    created_at_s: u32,
    /// Indexed by seat.
    players: [2]api.UserId,
    /// The seat the database names as winner.
    winner: ?engine.PlayerId,
};

pub const FinishedPlayer = struct {
    user_id: api.UserId,
    faction: api.Faction,
    vp: u32,
    result: api.GameResult,
    list_snapshot_json: []const u8 = "{}",
};

pub const FinishedGame = struct {
    settings_json: []const u8,
    rules_version: []const u8,
    seed: [32]u8,
    ranked: bool,
    created_at_s: u32,
    ended_at_s: u32,
    /// Indexed by seat.
    players: [2]FinishedPlayer,
};

/// A `live` game, with both players and their lists as they are now.
/// `error.PlayerDeleted`: an account went while the table was starting.
pub fn createFromTable(store: *Store, arena: Allocator, game: NewGame, now_s: u32) !api.GameId {
    const settings_json = try std.json.Stringify.valueAlloc(arena, game.settings, .{});
    var snapshots: [2][]const u8 = undefined;
    for (&snapshots, game.players) |*snapshot, player| {
        snapshot.* = try std.json.Stringify.valueAlloc(arena, player.list, .{});
    }
    store.lock();
    defer store.unlock();
    try store.db.begin();
    errdefer store.db.rollback();
    // Inside the transaction: a later deletion finds the game and concedes it.
    for (game.players) |player| {
        if (!try accountLive(store.db, player.user_id)) return error.PlayerDeleted;
    }
    const game_id = try insertGame(store.db, game, settings_json, now_s);
    for (game.players, snapshots, 0..) |player, snapshot, seat| {
        const statement = try store.db.prepare(
            \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json)
            \\VALUES (?1, ?2, ?3, ?4, ?5)
        );
        defer statement.deinit();
        const number: u32 = @intCast(seat);
        try statement.bind(.{ game_id, number, player.user_id, player.list.faction, snapshot });
        // An INSERT returns no row.
        _ = try statement.step();
    }
    try store.db.commit();
    return game_id;
}

/// A `live` unranked child of a `saved` game: its seed, Setup, rules version and locked lists,
/// from its last log row on. `error.NotSaved` (also a Closed Lists save already resumed),
/// `error.PlayerDeleted`, `error.LineageTooLong`.
pub fn createResumed(
    store: *Store,
    arena: Allocator,
    game: ResumedGame,
    now_s: u32,
) !api.GameId {
    assert(!game.settings.ranked);
    const settings_json = try std.json.Stringify.valueAlloc(arena, game.settings, .{});
    const parents = try lineage(store, arena, game.parent_id);
    if (parents.len >= lineage_len_max) return error.LineageTooLong;
    store.lock();
    defer store.unlock();
    try store.db.begin();
    errdefer store.db.rollback();
    // Inside the transaction: a deletion may have conceded the saved game since it was chosen.
    for (game.players) |user_id| {
        if (!try accountLive(store.db, user_id)) return error.PlayerDeleted;
    }
    const insert = try store.db.prepare(
        \\INSERT INTO games (status, settings_json, map_id, seed, rules_version, ranked,
        \\  created_at, setup_json, parent_game_id, parent_seq)
        \\SELECT 'live', ?2, map_id, seed, rules_version, 0, ?3, setup_json, id,
        \\  (SELECT max(seq) FROM game_commands WHERE game_id = ?1)
        \\FROM games WHERE id = ?1 AND status = 'saved' AND NOT
    ++ " " ++ spent_sql ++ " RETURNING id");
    defer insert.deinit();
    try insert.bind(.{ game.parent_id, settings_json, now_s });
    if (!try insert.step()) return error.NotSaved;
    const game_id = try insert.columnInt(api.GameId, 0);
    // The INSERT is complete once it has no more rows.
    _ = try insert.step();
    for (game.players, 0..) |user_id, seat| {
        try copySeat(store.db, game.parent_id, game_id, @intCast(seat), user_id);
    }
    try store.db.commit();
    return game_id;
}

fn copySeat(
    db: sqlite.Db,
    parent_id: api.GameId,
    game_id: api.GameId,
    seat: u32,
    user_id: api.UserId,
) sqlite.Error!void {
    const statement = try db.prepare(
        \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json)
        \\SELECT ?2, seat, ?4, faction, list_snapshot_json FROM game_players
        \\WHERE game_id = ?1 AND seat = ?3
    );
    defer statement.deinit();
    try statement.bind(.{ parent_id, game_id, seat, user_id });
    // An INSERT returns no row.
    _ = try statement.step();
}

/// The games `game_id` is rebuilt from, the first one played first and itself last.
pub fn lineage(store: *Store, arena: Allocator, game_id: api.GameId) ![]const Generation {
    store.lock();
    defer store.unlock();
    return lineageLocked(store.db, arena, game_id);
}

fn lineageLocked(db: sqlite.Db, arena: Allocator, game_id: api.GameId) ![]const Generation {
    var found: std.ArrayList(Generation) = .empty;
    var next: ?api.GameId = game_id;
    while (next) |id| {
        if (found.items.len == lineage_len_max) return error.Corrupt;
        try found.append(arena, .{ .game_id = id, .players = try seatedUsers(db, id) });
        const statement = try db.prepare("SELECT parent_game_id FROM games WHERE id = ?1");
        defer statement.deinit();
        try statement.bind(.{id});
        if (!try statement.step()) return error.Corrupt;
        next = try statement.columnOptionalInt(api.GameId, 0);
    }
    std.mem.reverse(Generation, found.items);
    return found.items;
}

/// Null when there is no such game. A game without its two players is `error.Corrupt`.
pub fn loadForRoom(store: *Store, arena: Allocator, game_id: api.GameId) !?StoredGame {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\SELECT status, settings_json, setup_json, seed, rules_version, created_at,
        \\  (SELECT seat FROM game_players p
        \\  WHERE p.game_id = games.id AND p.user_id = games.winner_user_id)
        \\FROM games WHERE id = ?1
    );
    defer statement.deinit();
    try statement.bind(.{game_id});
    if (!try statement.step()) return null;
    const status_text = try statement.columnText(arena, 0);
    return .{
        .status = std.meta.stringToEnum(api.GameStatus, status_text) orelse return error.Corrupt,
        .settings_json = try statement.columnText(arena, 1),
        .setup_json = try statement.columnOptionalText(arena, 2),
        .seed = try statement.columnBlob(arena, 3),
        .rules_version = try statement.columnText(arena, 4),
        .created_at_s = try statement.columnInt(u32, 5),
        .players = try seatedUsers(store.db, game_id),
        .winner = try statement.columnOptionalInt(engine.PlayerId, 6),
    };
}

/// For a caller that holds the lock and a transaction (`game_log.appendEnding`).
pub fn writeResult(db: sqlite.Db, game_id: api.GameId, outcome: Outcome) sqlite.Error!void {
    const players = try db.prepare(
        \\UPDATE game_players SET vp = iif(seat = 0, ?2, ?3),
        \\  result = iif(?4 IS NULL, 'draw', iif(seat = ?4, 'win', 'loss'))
        \\WHERE game_id = ?1
    );
    defer players.deinit();
    try players.bind(.{ game_id, outcome.vp[0], outcome.vp[1], outcome.winner });
    // An UPDATE returns no row.
    _ = try players.step();
    const game = try db.prepare(
        \\UPDATE games SET status = 'finished', ended_at = ?2, winner_user_id =
        \\  (SELECT user_id FROM game_players WHERE game_id = ?1 AND seat = ?3)
        \\WHERE id = ?1
    );
    defer game.deinit();
    try game.bind(.{ game_id, outcome.now_s, outcome.winner });
    _ = try game.step();
}

/// For a caller that holds the lock.
pub fn writeStatus(db: sqlite.Db, game_id: api.GameId, status: api.GameStatus) sqlite.Error!void {
    const statement = try db.prepare("UPDATE games SET status = ?2 WHERE id = ?1");
    defer statement.deinit();
    try statement.bind(.{ game_id, status });
    // An UPDATE returns no row.
    _ = try statement.step();
}

fn seatedUsers(db: sqlite.Db, game_id: api.GameId) sqlite.Error![2]api.UserId {
    const statement = try db.prepare(
        "SELECT seat, user_id FROM game_players WHERE game_id = ?1 ORDER BY seat",
    );
    defer statement.deinit();
    try statement.bind(.{game_id});
    var seated: [2]api.UserId = undefined;
    for (&seated, 0..) |*user, seat| {
        if (!try statement.step()) return error.Corrupt;
        if (try statement.columnInt(u32, 0) != seat) return error.Corrupt;
        user.* = try statement.columnInt(api.UserId, 1);
    }
    return seated;
}

/// What is read back from `games.settings_json`. Not all of `api.TableSettings`: a stored game
/// may name a map id that no longer ships, and its Setup already holds the Battlefield.
pub const StoredSettings = struct { ranked: bool, clock_minutes: ?u32 };

/// The game as `user_id` may look it up; null when there is none.
pub fn info(
    store: *Store,
    arena: Allocator,
    game_id: api.GameId,
    user_id: api.UserId,
) !?api.GameInfo {
    const stored = try loadForRoom(store, arena, game_id) orelse return null;
    const settings = std.json.parseFromSliceLeaky(
        StoredSettings,
        arena,
        stored.settings_json,
        .{ .ignore_unknown_fields = true },
    ) catch return error.Corrupt;
    const factions = try seatedFactions(store, arena, game_id);
    var result: api.GameInfo = .{
        .game_id = game_id,
        .status = stored.status,
        .rules_version = stored.rules_version,
        .ranked = settings.ranked,
        .channel = try std.fmt.allocPrint(arena, "game:{d}", .{game_id}),
        .ws = "/ws",
        .players = undefined,
        .seat = null,
        .clock_minutes = settings.clock_minutes,
    };
    for (&result.players, stored.players, factions, 0..) |*player, id, faction, seat| {
        player.* = .{ .user = try users.publicUser(store, arena, id), .faction = faction };
        if (id == user_id) result.seat = @intCast(seat);
    }
    return result;
}

/// The settings of a table that resumes this game: as they were, but unranked.
/// Null when they no longer parse (a map that stopped shipping), or a Closed Lists game has
/// been resumed already.
pub fn resumeSettings(store: *Store, arena: Allocator, game_id: api.GameId) !?api.TableSettings {
    if (try spent(store, game_id)) return null;
    const stored = try loadForRoom(store, arena, game_id) orelse return null;
    var settings = std.json.parseFromSliceLeaky(
        api.TableSettings,
        arena,
        stored.settings_json,
        .{ .ignore_unknown_fields = true },
    ) catch return null;
    settings.ranked = false;
    return settings;
}

fn spent(store: *Store, game_id: api.GameId) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        "SELECT 1 FROM games WHERE id = ?1 AND " ++ spent_sql,
    );
    defer statement.deinit();
    try statement.bind(.{game_id});
    return statement.step();
}

/// The user's newest game to go back to: `live` (one in play-on is `live`), or lost on time with
/// play-on still open, as `Room.playOn` judges it: a flag, fewer than two play-ons (which also
/// leaves out a closed room and an untimed game), an opponent not deleted, a log not too long.
pub fn activeGameOf(store: *Store, user_id: api.UserId) sqlite.Error!?api.GameId {
    return activeGameWithin(store, user_id, export_commands_max);
}

fn activeGameWithin(
    store: *Store,
    user_id: api.UserId,
    commands_max: u32,
) sqlite.Error!?api.GameId {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\SELECT g.id FROM games g JOIN game_players p ON p.game_id = g.id
        \\WHERE p.user_id = ?1 AND (g.status = 'live' OR (g.status = 'finished'
        \\  AND EXISTS (SELECT 1 FROM game_commands c WHERE c.game_id = g.id
        \\    AND c.user_id IS NULL AND c.command_json LIKE '{"flag":%')
        \\  AND (SELECT count(*) FROM game_commands c WHERE c.game_id = g.id
        \\    AND c.user_id IS NULL AND c.command_json LIKE '{"play_on":%') < 2
        \\  AND (SELECT count(*) FROM game_commands c WHERE c.game_id = g.id) < ?2
        \\  AND EXISTS (SELECT 1 FROM game_players o JOIN users u ON u.id = o.user_id
        \\    WHERE o.game_id = g.id AND o.user_id != ?1 AND u.deleted_at IS NULL)))
        \\ORDER BY g.id DESC LIMIT 1
    );
    defer statement.deinit();
    try statement.bind(.{ user_id, commands_max });
    if (!try statement.step()) return null;
    return try statement.columnInt(api.GameId, 0);
}

/// The user's `live` games with a clock. One may have run out unnoticed while unloaded.
pub fn liveTimedGamesOf(
    store: *Store,
    arena: Allocator,
    user_id: api.UserId,
) ![]const api.GameId {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\SELECT g.id FROM games g JOIN game_players p ON p.game_id = g.id
        \\WHERE p.user_id = ?1 AND g.status = 'live'
        \\  AND json_extract(g.settings_json, '$.clock_minutes') IS NOT NULL
    );
    defer statement.deinit();
    try statement.bind(.{user_id});
    var ids: std.ArrayList(api.GameId) = .empty;
    while (try statement.step()) try ids.append(arena, try statement.columnInt(api.GameId, 0));
    return ids.items;
}

fn seatedFactions(store: *Store, arena: Allocator, game_id: api.GameId) ![2]api.Faction {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        "SELECT faction FROM game_players WHERE game_id = ?1 ORDER BY seat",
    );
    defer statement.deinit();
    try statement.bind(.{game_id});
    var factions: [2]api.Faction = undefined;
    for (&factions) |*faction| {
        if (!try statement.step()) return error.Corrupt;
        const text = try statement.columnText(arena, 0);
        faction.* = std.meta.stringToEnum(api.Faction, text) orelse return error.Corrupt;
    }
    return factions;
}

pub fn insertFinished(store: *Store, game: FinishedGame) sqlite.Error!void {
    store.lock();
    defer store.unlock();
    try store.db.begin();
    errdefer store.db.rollback();
    const winner: ?api.UserId = for (game.players) |player| {
        if (player.result == .win) break player.user_id;
    } else null;
    const statement = try store.db.prepare(
        \\INSERT INTO games (status, settings_json, seed, rules_version, ranked, created_at,
        \\  ended_at, winner_user_id)
        \\VALUES ('finished', ?1, ?2, ?3, ?4, ?5, ?6, ?7)
    );
    defer statement.deinit();
    try statement.bind(.{
        game.settings_json,
        sqlite.Blob{ .bytes = &game.seed },
        game.rules_version,
        game.ranked,
        game.created_at_s,
        game.ended_at_s,
        winner,
    });
    // An INSERT returns no row.
    _ = try statement.step();
    const game_id = store.db.lastInsertId();
    for (game.players, 0..) |player, seat| try insertPlayer(store.db, game_id, seat, player);
    try store.db.commit();
}

/// Soft limit, commands per export: a full game is a few thousand commands, so this is far
/// beyond one. A longer log is refused (`error.ExportTooLarge`), never cut short: half a replay
/// would pass for a whole one.
pub const export_commands_max = 100_000;

/// The export of a finished game, or null when there is no such game or it is not finished: a
/// running game's lists and events still hide what Closed Lists hide (ARCHITECTURE.md 6.8), and
/// its seed must not leave the server (6.5). Only a finished game's seed is exported (ADR-0029).
/// A Closed Lists game lost on time is not exported at all while play-on may follow (ADR-0012).
/// Stored text that no longer parses is passed on as text, so this never fails on old content.
pub fn exportFinished(store: *Store, arena: Allocator, game_id: api.GameId) !?api.GameExport {
    return exportFinishedWithin(store, arena, game_id, export_commands_max);
}

fn exportFinishedWithin(
    store: *Store,
    arena: Allocator,
    game_id: api.GameId,
    commands_max: u32,
) !?api.GameExport {
    store.lock();
    defer store.unlock();
    var result = try exportHeader(store, arena, game_id) orelse return null;
    result.players = try exportPlayers(store, arena, game_id);
    result.commands = try exportLineage(store, arena, game_id, commands_max);
    return result;
}

/// The rows of every game this one was resumed from, then its own. An earlier game's commands
/// are given to whoever holds that seat in this one, so the export replays on its own.
fn exportLineage(
    store: *Store,
    arena: Allocator,
    game_id: api.GameId,
    commands_max: u32,
) ![]const api.GameExportCommand {
    const generations = try lineageLocked(store.db, arena, game_id);
    const holders = generations[generations.len - 1].players;
    var all: std.ArrayList(api.GameExportCommand) = .empty;
    for (generations) |generation| {
        const left: u32 = commands_max - @as(u32, @intCast(all.items.len));
        try checkCommandCount(store, generation.game_id, left);
        for (try exportCommands(store, arena, generation.game_id)) |row| {
            var copy = row;
            for (generation.players, holders) |then, now| {
                if (row.user_id == then) {
                    copy.user_id = now;
                    break;
                }
            }
            try all.append(arena, copy);
        }
    }
    return all.items;
}

/// Counted before any row is copied, so a huge log costs nothing.
fn checkCommandCount(store: *Store, game_id: api.GameId, commands_max: u32) !void {
    const statement = try store.db.prepare(
        "SELECT COUNT(*) FROM game_commands WHERE game_id = ?1",
    );
    defer statement.deinit();
    try statement.bind(.{game_id});
    // COUNT always returns one row.
    _ = try statement.step();
    if (try statement.columnInt(u64, 0) > commands_max) {
        log.warn("game {d}: more than {d} commands, not exported", .{ game_id, commands_max });
        return error.ExportTooLarge;
    }
}

/// Null unless the game exists, is finished and may be shown.
fn exportHeader(store: *Store, arena: Allocator, game_id: api.GameId) !?api.GameExport {
    const statement = try store.db.prepare(
        \\SELECT status, rules_version, ranked, created_at, ended_at, settings_json, seed,
        \\  setup_json,
        \\  NOT EXISTS (SELECT 1 FROM game_commands c WHERE c.game_id = games.id
        \\    AND c.user_id IS NULL AND c.command_json LIKE '{"flag":%')
        \\  OR (SELECT count(*) FROM game_commands c WHERE c.game_id = games.id
        \\    AND c.user_id IS NULL AND c.command_json LIKE '{"play_on":%') >= 2,
        \\  parent_game_id IS NOT NULL
        \\  OR EXISTS (SELECT 1 FROM games c WHERE c.parent_game_id = games.id),
        \\
    ++ closed_sql ++ " FROM games WHERE id = ?1");
    defer statement.deinit();
    try statement.bind(.{game_id});
    if (!try statement.step()) return null;
    const status_text = try statement.columnText(arena, 0);
    const status = std.meta.stringToEnum(api.GameStatus, status_text) orelse {
        log.warn("game {d}: an unknown status is not exported", .{game_id});
        return null;
    };
    if (status != .finished) return null;
    // False after a loss on time that may still be played on.
    const over = try statement.columnInt(u8, 8) == 1;
    if (!over and try statement.columnInt(u8, 10) == 1) return null;
    return .{
        .game_id = game_id,
        .status = status,
        .rules_version = try statement.columnText(arena, 1),
        .ranked = try statement.columnInt(u1, 2) == 1,
        .created_at_s = try statement.columnInt(u32, 3),
        .ended_at_s = try statement.columnOptionalInt(u32, 4),
        .settings_json = try statement.columnText(arena, 5),
        // Play-on after a loss on time, and a resumed game, roll more dice from this seed.
        .seed = if (!over or try statement.columnInt(u8, 9) == 1)
            null
        else
            try std.fmt.allocPrint(arena, "{x}", .{try statement.columnBlob(arena, 6)}),
        .setup_json = try statement.columnOptionalText(arena, 7),
        .players = &.{},
        .commands = &.{},
    };
}

fn exportPlayers(
    store: *Store,
    arena: Allocator,
    game_id: api.GameId,
) ![]const api.GameExportPlayer {
    const statement = try store.db.prepare(
        \\SELECT user_id, faction, list_snapshot_json, vp, result FROM game_players
        \\WHERE game_id = ?1 ORDER BY seat
    );
    defer statement.deinit();
    try statement.bind(.{game_id});
    var players: std.ArrayList(api.GameExportPlayer) = .empty;
    while (try statement.step()) {
        const result_text = try statement.columnOptionalText(arena, 4);
        const result = if (result_text) |text|
            std.meta.stringToEnum(api.GameResult, text)
        else
            null;
        if (result_text != null and result == null) {
            log.warn("game {d}: an unknown result is exported as none", .{game_id});
        }
        try players.append(arena, .{
            .user_id = try statement.columnInt(api.UserId, 0),
            .faction = try statement.columnText(arena, 1),
            .list_json = try statement.columnText(arena, 2),
            .vp = try statement.columnInt(u32, 3),
            .result = result,
        });
    }
    return players.items;
}

fn exportCommands(
    store: *Store,
    arena: Allocator,
    game_id: api.GameId,
) ![]const api.GameExportCommand {
    const statement = try store.db.prepare(
        \\SELECT seq, user_id, ts, command_json, events_json FROM game_commands
        \\WHERE game_id = ?1 ORDER BY seq
    );
    defer statement.deinit();
    try statement.bind(.{game_id});
    var commands: std.ArrayList(api.GameExportCommand) = .empty;
    while (try statement.step()) {
        try commands.append(arena, .{
            .seq = try statement.columnInt(u32, 0),
            .user_id = try statement.columnOptionalInt(api.UserId, 1),
            .ts_s = try statement.columnInt(u32, 2),
            .command_json = try statement.columnText(arena, 3),
            .events_json = try statement.columnText(arena, 4),
        });
    }
    return commands.items;
}

fn insertPlayer(db: sqlite.Db, game_id: i64, seat: usize, player: FinishedPlayer) !void {
    const statement = try db.prepare(
        \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json, vp,
        \\  result)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
    );
    defer statement.deinit();
    try statement.bind(.{
        game_id,
        @as(u32, @intCast(seat)),
        player.user_id,
        player.faction,
        player.list_snapshot_json,
        player.vp,
        player.result,
    });
    // An INSERT returns no row.
    _ = try statement.step();
}

fn accountLive(db: sqlite.Db, user_id: api.UserId) !bool {
    const statement = try db.prepare("SELECT 1 FROM users WHERE id = ?1 AND deleted_at IS NULL");
    defer statement.deinit();
    try statement.bind(.{user_id});
    return statement.step();
}

fn insertGame(db: sqlite.Db, game: NewGame, settings_json: []const u8, now_s: u32) !api.GameId {
    const statement = try db.prepare(
        \\INSERT INTO games (status, settings_json, map_id, seed, rules_version, ranked, created_at,
        \\  setup_json)
        \\VALUES ('live', ?1, ?2, ?3, ?4, ?5, ?6, ?7)
    );
    defer statement.deinit();
    try statement.bind(.{
        settings_json,
        game.settings.map,
        sqlite.Blob{ .bytes = &game.seed },
        engine.RulesVersion.current.label(),
        game.settings.ranked,
        now_s,
        game.setup_json,
    });
    // An INSERT returns no row.
    _ = try statement.step();
    return std.math.cast(api.GameId, db.lastInsertId()) orelse error.Corrupt;
}

test "a table becomes a live game with both players and its Setup" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try store.db.exec(
        \\INSERT INTO users (id, username, created_at) VALUES (1, 'Mira', 0), (2, 'Vex', 0)
    );
    const list: api.ArmyList = .{
        .id = 1,
        .name = "Rush",
        .faction = .terran,
        .limits = .{ .scale = .skirmish },
        .units = &.{},
        .faction_card = null,
        .tactical_cards = &.{},
        .creep_card = null,
        .virus_card = null,
        .mission_cards = &.{},
        .deployment_cards = &.{},
        .minerals = 0,
        .playable = true,
        .updated_at_s = 0,
    };
    const game_id = try createFromTable(&store, arena.allocator(), .{
        .settings = .{
            .limits = .{ .scale = .skirmish },
            .clock_minutes = 60,
            .ranked = true,
            .map = .hollowmere_divide,
            .private = false,
        },
        .players = .{ .{ .user_id = 1, .list = list }, .{ .user_id = 2, .list = list } },
        .seed = @splat(7),
        .setup_json = "{}",
    }, 42);
    const statement = try store.db.prepare(
        \\SELECT count(*) FROM games g JOIN game_players p ON p.game_id = g.id
        \\WHERE g.id = ?1 AND g.status = 'live' AND g.setup_json = '{}' AND g.ranked = 1
        \\  AND length(g.seed) = 32
        \\  AND p.faction = 'terran'
    );
    defer statement.deinit();
    try statement.bind(.{game_id});
    try std.testing.expect(try statement.step());
    try std.testing.expectEqual(@as(u32, 2), try statement.columnInt(u32, 0));
}

test "no game for a player whose account is gone" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try store.db.exec(
        \\INSERT INTO users (id, username, created_at, deleted_at)
        \\VALUES (1, 'Mira', 0, NULL), (2, 'Vex', 0, 5)
    );
    const list: api.ArmyList = .{
        .id = 1,
        .name = "Rush",
        .faction = .terran,
        .limits = .{ .scale = .skirmish },
        .units = &.{},
        .faction_card = null,
        .tactical_cards = &.{},
        .creep_card = null,
        .virus_card = null,
        .mission_cards = &.{},
        .deployment_cards = &.{},
        .minerals = 0,
        .playable = true,
        .updated_at_s = 0,
    };
    const refused = createFromTable(&store, arena.allocator(), .{
        .settings = .{
            .limits = .{ .scale = .skirmish },
            .clock_minutes = null,
            .ranked = false,
            .map = .hollowmere_divide,
            .private = false,
        },
        .players = .{ .{ .user_id = 1, .list = list }, .{ .user_id = 2, .list = list } },
        .seed = @splat(7),
        .setup_json = "{}",
    }, 42);
    try std.testing.expectError(error.PlayerDeleted, refused);
    const statement = try store.db.prepare("SELECT count(*) FROM games");
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    try std.testing.expectEqual(@as(u32, 0), try statement.columnInt(u32, 0));
}

fn exportFixture(store: *Store, comptime status: []const u8) !void {
    try store.db.exec(
        \\INSERT INTO users (id, username, created_at) VALUES (1, 'Mira', 0), (2, 'Vex', 0),
        \\  (3, 'Sam', 0)
    );
    try store.db.exec(
        "INSERT INTO games (id, status, settings_json, seed, rules_version, ranked, created_at) " ++
            "VALUES (7, '" ++ status ++ "', '{\"scale\":\"gone\"}', x'0102ff', 'r1', 1, 5)",
    );
    try store.db.exec(
        \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json)
        \\VALUES (7, 1, 2, 'zerg', '{"old":true}'), (7, 0, 1, 'terran', '{}')
    );
}

test "only a finished game exports, to anyone, with its seed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "finished");
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 2, NULL, 9, '{"b":1}', '[]'),
        \\  (7, 1, 1, 8, '{"a":1}', '[1]')
    );
    try store.db.exec(
        \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked, created_at)
        \\VALUES (8, 'live', '{}', x'00', 'r1', 1, 5)
    );
    try std.testing.expectEqual(null, try exportFinished(&store, arena.allocator(), 8));
    try std.testing.expectEqual(null, try exportFinished(&store, arena.allocator(), 10));
    const found = (try exportFinished(&store, arena.allocator(), 7)).?;
    try std.testing.expectEqual(api.GameStatus.finished, found.status);
    try std.testing.expectEqualStrings("r1", found.rules_version);
    try std.testing.expectEqualStrings("0102ff", found.seed.?);
    try std.testing.expectEqualStrings("{\"scale\":\"gone\"}", found.settings_json);
    try std.testing.expectEqual(@as(usize, 2), found.players.len);
    try std.testing.expectEqualStrings("terran", found.players[0].faction);
    try std.testing.expectEqualStrings("{\"old\":true}", found.players[1].list_json);
    try std.testing.expectEqual(@as(usize, 2), found.commands.len);
    try std.testing.expectEqual(@as(u32, 1), found.commands[0].seq);
    try std.testing.expectEqual(@as(?api.UserId, null), found.commands[1].user_id);
}

test "a game lost on time is active until both play on" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "finished");
    try std.testing.expectEqual(@as(?api.GameId, null), try activeGameOf(&store, 1));
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 1, NULL, 0, '{"flag":{"player":0}}', '[]')
    );
    try std.testing.expectEqual(@as(?api.GameId, 7), try activeGameOf(&store, 1));
    try std.testing.expectEqual(@as(?api.GameId, 7), try activeGameOf(&store, 2));
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 2, NULL, 0, '{"play_on":{"player":0}}', '[]')
    );
    try std.testing.expectEqual(@as(?api.GameId, 7), try activeGameOf(&store, 1));
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 3, NULL, 0, '{"play_on":{"player":1}}', '[]')
    );
    try std.testing.expectEqual(@as(?api.GameId, null), try activeGameOf(&store, 1));
}

test "a game lost on time is not active against a deleted opponent" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "finished");
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 1, NULL, 0, '{"flag":{"player":0}}', '[]')
    );
    try store.db.exec("UPDATE users SET deleted_at = 9 WHERE id = 2");
    try std.testing.expectEqual(@as(?api.GameId, null), try activeGameOf(&store, 1));
    try std.testing.expectEqual(@as(?api.GameId, 7), try activeGameOf(&store, 2));
}

test "a game lost on time with too long a log is not active" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "finished");
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 1, NULL, 0, '{"flag":{"player":0}}', '[]'),
        \\  (7, 2, 1, 0, '{}', '[]')
    );
    try std.testing.expectEqual(@as(?api.GameId, 7), try activeGameWithin(&store, 1, 3));
    try std.testing.expectEqual(@as(?api.GameId, null), try activeGameWithin(&store, 1, 2));
}

test "a finished game may have no commands" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "finished");
    const found = (try exportFinished(&store, arena.allocator(), 7)).?;
    try std.testing.expectEqual(@as(usize, 0), found.commands.len);
}

test "a log beyond the bound is refused, not cut short" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "finished");
    // With a limit of 3, three rows pass; a fourth is refused.
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 1, NULL, 0, '{}', '[]'),
        \\  (7, 2, NULL, 0, '{}', '[]'), (7, 3, NULL, 0, '{}', '[]')
    );
    const full = (try exportFinishedWithin(&store, arena.allocator(), 7, 3)).?;
    try std.testing.expectEqual(@as(usize, 3), full.commands.len);
    try store.db.exec("INSERT INTO game_commands VALUES (7, 4, NULL, 0, '{}', '[]')");
    try std.testing.expectError(
        error.ExportTooLarge,
        exportFinishedWithin(&store, arena.allocator(), 7, 3),
    );
}

test "a Closed Lists game lost on time is not exported until both played on" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "finished");
    try store.db.exec("UPDATE games SET setup_json = '{\"roster\":\"closed\"}'");
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 1, NULL, 0, '{"flag":{"player":0}}', '[]')
    );
    try std.testing.expectEqual(null, try exportFinished(&store, arena.allocator(), 7));
    try store.db.exec("UPDATE games SET setup_json = '{\"roster\":\"open\"}'");
    const open = (try exportFinished(&store, arena.allocator(), 7)).?;
    try std.testing.expectEqual(null, open.seed);
    try store.db.exec("UPDATE games SET setup_json = '{\"roster\":\"closed\"}'");
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 2, NULL, 0, '{"play_on":{"player":0}}', '[]'),
        \\  (7, 3, NULL, 0, '{"play_on":{"player":1}}', '[]')
    );
    try std.testing.expect(try exportFinished(&store, arena.allocator(), 7) != null);
}

test "a Closed Lists saved game is resumed once, an Open Lists one twice" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "saved");
    const settings: api.TableSettings = .{
        .limits = .{ .scale = .skirmish },
        .clock_minutes = null,
        .ranked = false,
        .map = .hollowmere_divide,
        .private = false,
    };
    const settings_json = try std.json.Stringify.valueAlloc(arena.allocator(), settings, .{});
    const update = try store.db.prepare("UPDATE games SET settings_json = ?1, setup_json = ?2");
    defer update.deinit();
    try update.bind(.{ settings_json, @as([]const u8, "{\"roster\":\"closed\"}") });
    _ = try update.step();
    const again: ResumedGame = .{ .parent_id = 7, .settings = settings, .players = .{ 1, 2 } };
    try std.testing.expect(try resumeSettings(&store, arena.allocator(), 7) != null);
    _ = try createResumed(&store, arena.allocator(), again, 9);
    try std.testing.expectError(
        error.NotSaved,
        createResumed(&store, arena.allocator(), again, 9),
    );
    try std.testing.expectEqual(null, try resumeSettings(&store, arena.allocator(), 7));
    try store.db.exec("UPDATE games SET setup_json = '{\"roster\":\"open\"}' WHERE id = 7");
    _ = try createResumed(&store, arena.allocator(), again, 9);
}
