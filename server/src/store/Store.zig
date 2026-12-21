//! The database: one SQLite connection and its lock. Every function in `store/` takes the lock,
//! runs its statements and copies results into the caller's arena. Only `store/` contains SQL.

const std = @import("std");
const migrations = @import("migrations");
const sqlite = @import("sqlite.zig");

const Store = @This();
const log = std.log.scoped(.store);

// Gap: one SQLite connection behind one lock; there is no read pool.
db: sqlite.Db,
mutex: std.Io.Mutex = .init,
io: std.Io,

/// Opens or creates the database and brings its schema up to date.
pub fn open(io: std.Io, path: [:0]const u8) !Store {
    const db = try sqlite.Db.open(path);
    errdefer db.close();
    try db.exec(
        \\PRAGMA journal_mode = WAL;
        \\PRAGMA busy_timeout = 5000;
        \\PRAGMA foreign_keys = ON;
    );
    try migrate(db);
    return .{ .db = db, .io = io };
}

pub fn close(store: *Store) void {
    store.db.close();
}

pub fn lock(store: *Store) void {
    store.mutex.lockUncancelable(store.io);
}

pub fn unlock(store: *Store) void {
    store.mutex.unlock(store.io);
}

/// `PRAGMA user_version` counts the migrations applied.
fn migrate(db: sqlite.Db) !void {
    const version = try schemaVersion(db);
    if (version > migrations.all.len) {
        log.warn("database is at version {d}, this server knows {d}", .{
            version,
            migrations.all.len,
        });
        return error.DatabaseTooNew;
    }
    for (migrations.all[version..], version + 1..) |sql, next| {
        try db.begin();
        errdefer db.rollback();
        try db.exec(sql);
        var buffer: [48]u8 = undefined;
        // PRAGMA takes no bound parameters.
        const pragma = try std.fmt.bufPrintSentinel(
            &buffer,
            "PRAGMA user_version = {d}",
            .{next},
            0,
        );
        try db.exec(pragma);
        try db.commit();
    }
}

fn schemaVersion(db: sqlite.Db) !u32 {
    const statement = try db.prepare("PRAGMA user_version");
    defer statement.deinit();
    if (!try statement.step()) return error.Sqlite;
    return statement.columnInt(u32, 0);
}

test "a fresh database migrates to the latest version" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try std.testing.expectEqual(@as(u32, migrations.all.len), try schemaVersion(store.db));
}

test "migrating again is a no-op" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try migrate(store.db);
    try std.testing.expectEqual(@as(u32, migrations.all.len), try schemaVersion(store.db));
}

test "saved games are abandoned and played-on games finished (migration 0003)" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try store.db.exec(
        \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked, created_at)
        \\VALUES (1, 'saved', '{}', x'00', 'r1', 0, 0), (2, 'live', '{}', x'00', 'r1', 0, 0),
        \\  (3, 'live', '{}', x'00', 'r1', 0, 0);
        \\INSERT INTO game_commands VALUES (2, 1, NULL, 0, '{"play_on":{"player":0}}', '[]'),
        \\  (2, 2, NULL, 0, '{"play_on":{"player":1}}', '[]')
    );
    // The updates are idempotent.
    try store.db.exec(migrations.all[2]);
    const statement = try store.db.prepare(
        "SELECT group_concat(status, ',') FROM (SELECT status FROM games ORDER BY id)",
    );
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const statuses = try statement.columnText(arena.allocator(), 0);
    try std.testing.expectEqualStrings("abandoned,finished,live", statuses);
}

test "stored effects are dropped, the orders kept (migration 0005)" {
    var store = try open(std.testing.io, ":memory:");
    defer store.close();
    try store.db.exec(
        \\INSERT INTO users (id, username, created_at) VALUES (1, 'Mira', 0);
        \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked, created_at)
        \\VALUES (7, 'live', '{}', x'00', 'r1', 1, 5);
        \\INSERT INTO game_commands (game_id, seq, user_id, ts, command_json, events_json)
        \\VALUES (7, 1, 1, 9, '"concede"', '[{"x":1}]'), (7, 2, NULL, 9, '"clock_pause"', '[]')
    );
    try store.db.exec(migrations.all[4]);
    const statement = try store.db.prepare(
        \\SELECT count(*) FROM game_commands
        \\WHERE events_json = '[]' AND command_json IN ('"concede"', '"clock_pause"')
    );
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    try std.testing.expectEqual(@as(u32, 2), try statement.columnInt(u32, 0));
}

test "a newer database is refused" {
    // The warning is expected.
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try store.db.exec("PRAGMA user_version = 99");
    try std.testing.expectError(error.DatabaseTooNew, migrate(store.db));
}
