//! Writes to `games` and `game_players`: the rows a table turns into, which a room loads,
//! and the finished games the dev seed makes up.

const std = @import("std");
const api = @import("api");
const engine = @import("engine");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const Allocator = std.mem.Allocator;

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
        .limits = .{ .scale = .skirmish },
        .units = &.{},
        .faction_card = null,
        .tactical_cards = &.{},
        .creep_card = null,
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
        .limits = .{ .scale = .skirmish },
        .units = &.{},
        .faction_card = null,
        .tactical_cards = &.{},
        .creep_card = null,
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
