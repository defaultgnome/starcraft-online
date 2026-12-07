//! A thin wrapper over the SQLite C API. Only `store/` imports it.

const std = @import("std");
const c = @import("sqlite_c");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.sqlite);

/// `Constraint` covers UNIQUE, CHECK and foreign keys; `Corrupt` is a stored value that does
/// not fit its Zig type.
pub const Error = error{ Constraint, Busy, Sqlite, Corrupt };

/// Wraps bytes that bind as a BLOB; a plain `[]const u8` binds as TEXT.
pub const Blob = struct { bytes: []const u8 };

pub const Db = struct {
    handle: *c.sqlite3,

    pub fn open(path: [:0]const u8) Error!Db {
        var handle: ?*c.sqlite3 = null;
        const code = c.sqlite3_open(path.ptr, &handle);
        if (code != c.SQLITE_OK) {
            log.warn("cannot open {s}: {s}", .{ path, c.sqlite3_errstr(code) });
            // Closing a handle that failed to open cannot fail.
            _ = c.sqlite3_close(handle);
            return error.Sqlite;
        }
        return .{ .handle = handle.? };
    }

    pub fn close(db: Db) void {
        const code = c.sqlite3_close(db.handle);
        // Busy here means a Statement was never deinit'ed.
        std.debug.assert(code == c.SQLITE_OK);
    }

    /// Runs one or more statements that return nothing we read.
    pub fn exec(db: Db, sql: [:0]const u8) Error!void {
        const code = c.sqlite3_exec(db.handle, sql.ptr, null, null, null);
        if (code != c.SQLITE_OK) return db.failure(code);
    }

    pub fn prepare(db: Db, sql: []const u8) Error!Statement {
        var handle: ?*c.sqlite3_stmt = null;
        const len: c_int = @intCast(sql.len);
        const code = c.sqlite3_prepare_v2(db.handle, sql.ptr, len, &handle, null);
        if (code != c.SQLITE_OK) return db.failure(code);
        return .{ .db = db, .handle = handle.? };
    }

    pub fn begin(db: Db) Error!void {
        try db.exec("BEGIN IMMEDIATE");
    }

    pub fn commit(db: Db) Error!void {
        try db.exec("COMMIT");
    }

    /// For `errdefer`: the original error is the one to report, so this one is only logged.
    pub fn rollback(db: Db) void {
        db.exec("ROLLBACK") catch |err| log.warn("rollback failed: {t}", .{err});
    }

    pub fn lastInsertId(db: Db) i64 {
        return c.sqlite3_last_insert_rowid(db.handle);
    }

    /// Rows written by the last INSERT, UPDATE or DELETE.
    pub fn changes(db: Db) u32 {
        return @intCast(c.sqlite3_changes(db.handle));
    }

    fn failure(db: Db, code: c_int) Error {
        // The low byte is the primary result code.
        switch (code & 0xff) {
            c.SQLITE_CONSTRAINT => return error.Constraint,
            c.SQLITE_BUSY, c.SQLITE_LOCKED => return error.Busy,
            else => {
                log.warn("{s}", .{c.sqlite3_errmsg(db.handle)});
                return error.Sqlite;
            },
        }
    }
};

pub const Statement = struct {
    db: Db,
    handle: *c.sqlite3_stmt,

    pub fn deinit(statement: Statement) void {
        // finalize repeats the error `step` already returned.
        _ = c.sqlite3_finalize(statement.handle);
    }

    /// Binds a tuple to `?1`, `?2`, ... Slices are not copied: they must outlive the last
    /// `step`.
    pub fn bind(statement: Statement, values: anytype) Error!void {
        inline for (values, 1..) |value, index| try statement.bindOne(index, value);
    }

    /// True while there is a row to read.
    pub fn step(statement: Statement) Error!bool {
        return switch (c.sqlite3_step(statement.handle)) {
            c.SQLITE_ROW => true,
            c.SQLITE_DONE => false,
            else => |code| statement.db.failure(code),
        };
    }

    /// Columns are numbered from 0.
    pub fn columnInt(statement: Statement, comptime T: type, column: u31) Error!T {
        const value = c.sqlite3_column_int64(statement.handle, column);
        return std.math.cast(T, value) orelse error.Corrupt;
    }

    pub fn columnOptionalInt(statement: Statement, comptime T: type, column: u31) Error!?T {
        if (statement.isNull(column)) return null;
        return try statement.columnInt(T, column);
    }

    pub fn columnText(
        statement: Statement,
        arena: Allocator,
        column: u31,
    ) Allocator.Error![]const u8 {
        const text = c.sqlite3_column_text(statement.handle, column);
        return statement.copy(arena, text, column);
    }

    pub fn columnOptionalText(
        statement: Statement,
        arena: Allocator,
        column: u31,
    ) Allocator.Error!?[]const u8 {
        if (statement.isNull(column)) return null;
        return try statement.columnText(arena, column);
    }

    pub fn columnBlob(
        statement: Statement,
        arena: Allocator,
        column: u31,
    ) Allocator.Error![]const u8 {
        const blob: ?[*]const u8 = @ptrCast(c.sqlite3_column_blob(statement.handle, column));
        return statement.copy(arena, blob, column);
    }

    fn isNull(statement: Statement, column: u31) bool {
        return c.sqlite3_column_type(statement.handle, column) == c.SQLITE_NULL;
    }

    /// SQLite hands out a null pointer for an empty value.
    fn copy(
        statement: Statement,
        arena: Allocator,
        bytes: ?[*]const u8,
        column: u31,
    ) Allocator.Error![]const u8 {
        const pointer = bytes orelse return "";
        const len: usize = @intCast(c.sqlite3_column_bytes(statement.handle, column));
        return arena.dupe(u8, pointer[0..len]);
    }

    fn bindOne(statement: Statement, index: c_int, value: anytype) Error!void {
        const T = @TypeOf(value);
        const handle = statement.handle;
        const code = switch (@typeInfo(T)) {
            .null => c.sqlite3_bind_null(handle, index),
            .optional => {
                if (value) |present| return statement.bindOne(index, present);
                return statement.bindOne(index, null);
            },
            .int, .comptime_int => c.sqlite3_bind_int64(handle, index, value),
            .bool => c.sqlite3_bind_int64(handle, index, @intFromBool(value)),
            .@"enum" => return statement.bindOne(index, @as([]const u8, @tagName(value))),
            // The null destructor is SQLITE_STATIC.
            else => if (T == Blob) c.sqlite3_bind_blob(
                handle,
                index,
                value.bytes.ptr,
                @intCast(value.bytes.len),
                null,
            ) else text: {
                const text: []const u8 = value;
                break :text c.sqlite3_bind_text(handle, index, text.ptr, @intCast(text.len), null);
            },
        };
        if (code != c.SQLITE_OK) return statement.db.failure(code);
    }
};

test "bound values read back" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const db = try Db.open(":memory:");
    defer db.close();
    const statement = try db.prepare("SELECT ?1, ?2, ?3, ?4, ?5");
    defer statement.deinit();
    const missing: ?u32 = null;
    try statement.bind(.{ @as(u32, 7), "", missing, Blob{ .bytes = "\x00\x01" }, "name" });
    try std.testing.expect(try statement.step());
    try std.testing.expectEqual(@as(u32, 7), try statement.columnInt(u32, 0));
    try std.testing.expectEqualStrings("", try statement.columnText(arena.allocator(), 1));
    try std.testing.expectEqual(null, try statement.columnOptionalInt(u32, 2));
    const blob = try statement.columnBlob(arena.allocator(), 3);
    try std.testing.expectEqualSlices(u8, "\x00\x01", blob);
    try std.testing.expectEqualStrings("name", try statement.columnText(arena.allocator(), 4));
    try std.testing.expect(!try statement.step());
}

test "a UNIQUE violation is Constraint" {
    const db = try Db.open(":memory:");
    defer db.close();
    try db.exec("CREATE TABLE t (x TEXT UNIQUE); INSERT INTO t VALUES ('a')");
    try std.testing.expectError(error.Constraint, db.exec("INSERT INTO t VALUES ('a')"));
}
