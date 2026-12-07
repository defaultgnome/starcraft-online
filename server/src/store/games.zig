//! The `games` and `game_players` rows a table turns into. A room loads a game from them.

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
        .minerals = 0,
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
        .minerals = 0,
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
