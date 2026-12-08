//! A game's command log, `game_commands`: what a room appends before it tells anyone, and
//! rebuilds itself from.

const std = @import("std");
const api = @import("api");
const games = @import("games.zig");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const Allocator = std.mem.Allocator;

pub const Row = struct {
    /// Counts up from 1 within a game.
    seq: u32,
    /// Null for the room's own entries.
    user_id: ?api.UserId,
    ts_s: u32,
    command_json: []const u8,
    events_json: []const u8,
};

/// What a row does to the game besides being logged.
pub const Ending = union(enum) {
    /// The game's one result: it is `finished`.
    result: games.Outcome,
    status: api.GameStatus,
};

pub fn append(store: *Store, game_id: api.GameId, row: Row) sqlite.Error!void {
    store.lock();
    defer store.unlock();
    try insert(store.db, game_id, row);
}

/// `append` and `ending` in one transaction, so neither is stored without the other.
pub fn appendEnding(
    store: *Store,
    game_id: api.GameId,
    row: Row,
    ending: Ending,
) sqlite.Error!void {
    store.lock();
    defer store.unlock();
    try store.db.begin();
    errdefer store.db.rollback();
    try insert(store.db, game_id, row);
    switch (ending) {
        .result => |outcome| try games.writeResult(store.db, game_id, outcome),
        .status => |status| try games.writeStatus(store.db, game_id, status),
    }
    try store.db.commit();
}

/// The whole log in `seq` order. A log over `games.export_commands_max` rows is
/// `error.LogTooLong`: half a log would rebuild another game.
pub fn load(store: *Store, arena: Allocator, game_id: api.GameId) ![]const Row {
    return loadWithin(store, arena, game_id, games.export_commands_max);
}

fn loadWithin(
    store: *Store,
    arena: Allocator,
    game_id: api.GameId,
    rows_max: u32,
) ![]const Row {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\SELECT seq, user_id, ts, command_json, events_json FROM game_commands
        \\WHERE game_id = ?1 ORDER BY seq LIMIT ?2
    );
    defer statement.deinit();
    // One more than allowed, to see that there is more.
    try statement.bind(.{ game_id, rows_max + 1 });
    var rows: std.ArrayList(Row) = .empty;
    while (try statement.step()) {
        if (rows.items.len == rows_max) return error.LogTooLong;
        try rows.append(arena, .{
            .seq = try statement.columnInt(u32, 0),
            .user_id = try statement.columnOptionalInt(api.UserId, 1),
            .ts_s = try statement.columnInt(u32, 2),
            .command_json = try statement.columnText(arena, 3),
            .events_json = try statement.columnText(arena, 4),
        });
    }
    return rows.items;
}

fn insert(db: sqlite.Db, game_id: api.GameId, row: Row) sqlite.Error!void {
    const statement = try db.prepare(
        \\INSERT INTO game_commands (game_id, seq, user_id, ts, command_json, events_json)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6)
    );
    defer statement.deinit();
    try statement.bind(.{
        game_id,
        row.seq,
        row.user_id,
        row.ts_s,
        row.command_json,
        row.events_json,
    });
    // An INSERT returns no row.
    _ = try statement.step();
}

fn fixture(store: *Store) !void {
    try store.db.exec(
        \\INSERT INTO users (id, username, created_at) VALUES (1, 'Mira', 0), (2, 'Vex', 0);
        \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked, created_at)
        \\VALUES (7, 'live', '{}', x'00', 'r1', 1, 5);
        \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json)
        \\VALUES (7, 0, 1, 'terran', '{}'), (7, 1, 2, 'zerg', '{}')
    );
}

fn testRow(seq: u32, user_id: ?api.UserId) Row {
    return .{
        .seq = seq,
        .user_id = user_id,
        .ts_s = 9,
        .command_json = "{}",
        .events_json = "[]",
    };
}

test "rows load in seq order, up to the bound" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try fixture(&store);
    try append(&store, 7, testRow(2, null));
    try append(&store, 7, testRow(1, 1));
    const rows = try loadWithin(&store, arena.allocator(), 7, 2);
    try std.testing.expectEqual(@as(usize, 2), rows.len);
    try std.testing.expectEqual(@as(?api.UserId, 1), rows[0].user_id);
    try std.testing.expectEqual(@as(?api.UserId, null), rows[1].user_id);
    try append(&store, 7, testRow(3, 2));
    const refused = loadWithin(&store, arena.allocator(), 7, 2);
    try std.testing.expectError(error.LogTooLong, refused);
}

test "an ending is stored with its row, or neither is" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try fixture(&store);
    const ending: Ending = .{ .result = .{ .winner = 1, .vp = .{ 3, 8 }, .now_s = 40 } };
    try appendEnding(&store, 7, testRow(1, 1), ending);
    var stored = (try games.loadForRoom(&store, arena.allocator(), 7)).?;
    try std.testing.expectEqual(api.GameStatus.finished, stored.status);
    // The same seq again fails, and so does the status it came with.
    const again = appendEnding(&store, 7, testRow(1, 1), .{ .status = .live });
    try std.testing.expectError(error.Constraint, again);
    stored = (try games.loadForRoom(&store, arena.allocator(), 7)).?;
    try std.testing.expectEqual(api.GameStatus.finished, stored.status);
    const statement = try store.db.prepare(
        \\SELECT count(*) FROM games g JOIN game_players p ON p.game_id = g.id
        \\WHERE g.id = 7 AND g.winner_user_id = 2 AND g.ended_at = 40
        \\  AND ((p.seat = 0 AND p.result = 'loss' AND p.vp = 3)
        \\  OR (p.seat = 1 AND p.result = 'win' AND p.vp = 8))
    );
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    try std.testing.expectEqual(@as(u32, 2), try statement.columnInt(u32, 0));
}
