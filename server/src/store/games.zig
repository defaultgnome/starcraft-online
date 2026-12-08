//! Writes to `games` and `game_players`: the rows a table turns into, which a room loads,
//! and the finished games the dev seed makes up.

const std = @import("std");
const api = @import("api");
const engine = @import("engine");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.games);

pub const Player = struct { user_id: api.UserId, list: api.ArmyList };

pub const NewGame = struct {
    settings: api.TableSettings,
    /// In seat order.
    players: [2]Player,
    seed: [32]u8,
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

/// A game in `setup`, with both players and their lists as they are now.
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

/// The export of a game, or null when there is no such game or `viewer` may not see it. Players
/// see their own game at any time, anyone sees a finished one; the seed is given out only once
/// it is finished (ARCHITECTURE.md 6.8). Stored text that no longer parses is passed on as
/// text, so this never fails on old content.
pub fn exportFor(
    store: *Store,
    arena: Allocator,
    game_id: api.GameId,
    viewer: ?api.UserId,
) !?api.GameExport {
    store.lock();
    defer store.unlock();
    const header = try store.db.prepare(
        \\SELECT status, rules_version, ranked, created_at, ended_at, settings_json, seed
        \\FROM games WHERE id = ?1
    );
    defer header.deinit();
    try header.bind(.{game_id});
    if (!try header.step()) return null;
    const status_text = try header.columnText(arena, 0);
    const status = std.meta.stringToEnum(api.GameStatus, status_text) orelse .abandoned;
    const finished = status == .finished;
    var result: api.GameExport = .{
        .game_id = game_id,
        .status = status,
        .rules_version = try header.columnText(arena, 1),
        .ranked = try header.columnInt(u1, 2) == 1,
        .created_at_s = try header.columnInt(u32, 3),
        .ended_at_s = try header.columnOptionalInt(u32, 4),
        .settings_json = try header.columnText(arena, 5),
        .seed_hex = null,
        .players = &.{},
        .commands = &.{},
    };
    if (finished) {
        const seed = try header.columnBlob(arena, 6);
        const hex = try arena.alloc(u8, seed.len * 2);
        _ = std.fmt.bufPrint(hex, "{x}", .{seed}) catch unreachable;
        result.seed_hex = hex;
    }
    result.players = try exportPlayers(store, arena, game_id);
    if (!finished) {
        const user = viewer orelse return null;
        for (result.players) |player| {
            if (player.user_id == user) break;
        } else return null;
    }
    result.commands = try exportCommands(store, arena, game_id);
    return result;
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
        \\INSERT INTO games (status, settings_json, map_id, seed, rules_version, ranked, created_at)
        \\VALUES ('setup', ?1, ?2, ?3, ?4, ?5, ?6)
    );
    defer statement.deinit();
    try statement.bind(.{
        settings_json,
        game.settings.map,
        sqlite.Blob{ .bytes = &game.seed },
        engine.RulesVersion.current.label(),
        game.settings.ranked,
        now_s,
    });
    // An INSERT returns no row.
    _ = try statement.step();
    return std.math.cast(api.GameId, db.lastInsertId()) orelse error.Corrupt;
}

test "a table becomes a game in setup with both players" {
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
        .scale = .skirmish,
        .units = &.{},
        .faction_card = null,
        .tactical_cards = &.{},
        .creep_card = null,
        .minerals = 0,
        .playable = true,
        .updated_at_s = 0,
    };
    const game_id = try createFromTable(&store, arena.allocator(), .{
        .settings = .{
            .scale = .skirmish,
            .minerals_limit = 1000,
            .clock_minutes = 60,
            .ranked = true,
            .map = .ashfall_ruins,
            .private = false,
        },
        .players = .{ .{ .user_id = 1, .list = list }, .{ .user_id = 2, .list = list } },
        .seed = @splat(7),
    }, 42);
    const statement = try store.db.prepare(
        \\SELECT count(*) FROM games g JOIN game_players p ON p.game_id = g.id
        \\WHERE g.id = ?1 AND g.status = 'setup' AND g.ranked = 1 AND length(g.seed) = 32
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
        .scale = .skirmish,
        .units = &.{},
        .faction_card = null,
        .tactical_cards = &.{},
        .creep_card = null,
        .minerals = 0,
        .playable = true,
        .updated_at_s = 0,
    };
    const refused = createFromTable(&store, arena.allocator(), .{
        .settings = .{
            .scale = .skirmish,
            .minerals_limit = 1000,
            .clock_minutes = null,
            .ranked = false,
            .map = .ashfall_ruins,
            .private = false,
        },
        .players = .{ .{ .user_id = 1, .list = list }, .{ .user_id = 2, .list = list } },
        .seed = @splat(7),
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

test "an unfinished game exports to its players only, without the seed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "live");
    try store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 2, NULL, 9, '{"b":1}', '[]'),
        \\  (7, 1, 1, 8, '{"a":1}', '[1]')
    );
    try std.testing.expectEqual(null, try exportFor(&store, arena.allocator(), 7, null));
    try std.testing.expectEqual(null, try exportFor(&store, arena.allocator(), 7, 3));
    try std.testing.expectEqual(null, try exportFor(&store, arena.allocator(), 8, 1));
    const found = (try exportFor(&store, arena.allocator(), 7, 2)).?;
    try std.testing.expectEqual(api.GameStatus.live, found.status);
    try std.testing.expectEqual(null, found.seed_hex);
    try std.testing.expectEqualStrings("r1", found.rules_version);
    try std.testing.expectEqualStrings("{\"scale\":\"gone\"}", found.settings_json);
    try std.testing.expectEqual(@as(usize, 2), found.players.len);
    try std.testing.expectEqualStrings("terran", found.players[0].faction);
    try std.testing.expectEqualStrings("{\"old\":true}", found.players[1].list_json);
    try std.testing.expectEqual(@as(usize, 2), found.commands.len);
    try std.testing.expectEqual(@as(u32, 1), found.commands[0].seq);
    try std.testing.expectEqual(@as(?api.UserId, null), found.commands[1].user_id);
}

test "a finished game exports to anyone with its seed, and may have no commands" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try exportFixture(&store, "finished");
    const found = (try exportFor(&store, arena.allocator(), 7, null)).?;
    try std.testing.expectEqualStrings("0102ff", found.seed_hex.?);
    try std.testing.expectEqual(@as(usize, 0), found.commands.len);
    try std.testing.expect(try exportFor(&store, arena.allocator(), 7, 3) != null);
}
