//! The `sessions` table. It knows only the sha256 of a token, never the token.

const std = @import("std");
const api = @import("api");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const users = @import("users.zig");

pub const lifetime_s = 30 * day_s;
const day_s = 24 * 60 * 60;

pub const Hash = [32]u8;

pub const Verified = struct {
    user_id: api.UserId,
    /// Expiry moved: the browser's cookie must be sent again.
    slid: bool,
};

/// False, and no session, for a deleted account, or when `password_hash` is given and is no
/// longer the stored one. Also drops every expired session.
pub fn create(
    store: *Store,
    hash: *const Hash,
    user_id: api.UserId,
    password_hash: ?[]const u8,
    now_s: u32,
) !bool {
    store.lock();
    defer store.unlock();
    try run(store, "DELETE FROM sessions WHERE expires_at <= ?1", .{now_s});
    try run(store,
        \\INSERT INTO sessions (token_hash, user_id, created_at, expires_at)
        \\SELECT ?1, id, ?3, ?4 FROM users
        \\WHERE id = ?2 AND deleted_at IS NULL AND (?5 IS NULL OR password_hash = ?5)
    , .{ blob(hash), user_id, now_s, now_s + lifetime_s, password_hash });
    return store.db.changes() == 1;
}

/// The session's user. Expiry slides, and `users.last_seen_at` moves, at most once a day.
pub fn verify(store: *Store, hash: *const Hash, now_s: u32) !?Verified {
    store.lock();
    defer store.unlock();
    const found = try find(store, hash) orelse return null;
    if (found.expires_at_s <= now_s) {
        try run(store, "DELETE FROM sessions WHERE token_hash = ?1", .{blob(hash)});
        return null;
    }
    const slid = found.expires_at_s < now_s + lifetime_s - day_s;
    if (slid) {
        try run(store, "UPDATE sessions SET expires_at = ?2 WHERE token_hash = ?1", .{
            blob(hash),
            now_s + lifetime_s,
        });
    }
    try run(store,
        \\UPDATE users SET last_seen_at = ?2
        \\WHERE id = ?1 AND (last_seen_at IS NULL OR last_seen_at <= ?3)
    , .{ found.user_id, now_s, now_s -| day_s });
    return .{ .user_id = found.user_id, .slid = slid };
}

pub fn delete(store: *Store, hash: *const Hash) !void {
    store.lock();
    defer store.unlock();
    try run(store, "DELETE FROM sessions WHERE token_hash = ?1", .{blob(hash)});
}

/// Whether the user is still signed in anywhere.
pub fn anyLive(store: *Store, user_id: api.UserId, now_s: u32) !bool {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        "SELECT 1 FROM sessions WHERE user_id = ?1 AND expires_at > ?2 LIMIT 1",
    );
    defer statement.deinit();
    try statement.bind(.{ user_id, now_s });
    return statement.step();
}

/// Signs the user out everywhere but `keep`; null keeps none.
pub fn deleteOthers(store: *Store, user_id: api.UserId, keep: ?*const Hash) !void {
    store.lock();
    defer store.unlock();
    const kept: ?sqlite.Blob = if (keep) |hash| blob(hash) else null;
    try run(store, "DELETE FROM sessions WHERE user_id = ?1 AND token_hash IS NOT ?2", .{
        user_id,
        kept,
    });
}

const Session = struct { user_id: api.UserId, expires_at_s: u32 };

fn find(store: *Store, hash: *const Hash) !?Session {
    const statement = try store.db.prepare(
        "SELECT user_id, expires_at FROM sessions WHERE token_hash = ?1",
    );
    defer statement.deinit();
    try statement.bind(.{blob(hash)});
    if (!try statement.step()) return null;
    return .{
        .user_id = try statement.columnInt(api.UserId, 0),
        .expires_at_s = try statement.columnInt(u32, 1),
    };
}

fn run(store: *Store, sql: []const u8, values: anytype) !void {
    const statement = try store.db.prepare(sql);
    defer statement.deinit();
    try statement.bind(values);
    // A write returns no row.
    _ = try statement.step();
}

fn blob(hash: *const Hash) sqlite.Blob {
    return .{ .bytes = hash };
}

const first: Hash = @splat(1);
const second: Hash = @splat(2);

test "a session lasts 30 days and slides when used" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try users.insert(&store, .{ .username = "Mira" }, 0);
    try std.testing.expect(try create(&store, &first, id, null, 0));
    try std.testing.expectEqual(id, (try verify(&store, &first, 10)).?.user_id);
    // Under a day old: not extended.
    try std.testing.expect(!(try verify(&store, &first, day_s)).?.slid);
    try std.testing.expectEqual(lifetime_s, (try find(&store, &first)).?.expires_at_s);
    try std.testing.expect((try verify(&store, &first, 2 * day_s)).?.slid);
    try std.testing.expectEqual(2 * day_s + lifetime_s, (try find(&store, &first)).?.expires_at_s);
    const user = (try users.findById(&store, arena.allocator(), id)).?;
    try std.testing.expectEqual(@as(?u32, 2 * day_s), user.last_seen_at_s);
    // Expired: refused and removed.
    try std.testing.expectEqual(null, try verify(&store, &first, 2 * day_s + lifetime_s));
    try std.testing.expectEqual(null, try find(&store, &first));
}

test "sessions are deleted one by one or all but one" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try users.insert(&store, .{ .username = "Mira" }, 0);
    try std.testing.expect(try create(&store, &first, id, null, 0));
    try std.testing.expect(try create(&store, &second, id, null, 0));
    try deleteOthers(&store, id, &second);
    try std.testing.expectEqual(null, try verify(&store, &first, 1));
    try std.testing.expectEqual(id, (try verify(&store, &second, 1)).?.user_id);
    try delete(&store, &second);
    try std.testing.expectEqual(null, try verify(&store, &second, 1));
    try std.testing.expect(try create(&store, &first, id, null, 0));
    try deleteOthers(&store, id, null);
    try std.testing.expectEqual(null, try verify(&store, &first, 1));
}

test "no session for a deleted account or a replaced password" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try users.insert(&store, .{ .username = "Mira", .password_hash = "new" }, 0);
    try std.testing.expect(!try create(&store, &first, id, "old", 0));
    try std.testing.expect(try create(&store, &first, id, "new", 0));
    try users.deleteAccount(&store, id, 1);
    try std.testing.expect(!try create(&store, &second, id, null, 2));
    try std.testing.expectEqual(null, try verify(&store, &second, 2));
}
