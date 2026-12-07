//! The database: one SQLite connection and its lock. Every function in `store/` takes the lock,
//! runs its statements and copies results into the caller's arena. Only `store/` contains SQL.

const std = @import("std");
const migrations = @import("migrations");
const sqlite = @import("sqlite.zig");

const Store = @This();
const log = std.log.scoped(.store);

// ponytail: one SQLite connection behind one lock; a read pool if contention is measured.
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

test "a newer database is refused" {
    // The warning is expected.
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try store.db.exec("PRAGMA user_version = 99");
    try std.testing.expectError(error.DatabaseTooNew, migrate(store.db));
}
