//! The `sessions` table. It knows only the sha256 of a token, never the token.

const std = @import("std");
const api = @import("api");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const users = @import("users.zig");

pub const lifetime_s: u32 = 30 * day_s;
/// A guest's session is short: its account is deleted once it ends.
pub const guest_lifetime_s: u32 = day_s;
const day_s = 24 * hour_s;
const hour_s = 60 * 60;

pub const Hash = [32]u8;

pub const Verified = struct {
    user_id: api.UserId,
    /// Expiry moved: the browser's cookie must be sent again.
    slid: bool,
    guest: bool,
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
        \\SELECT ?1, id, ?3, ?3 + iif(flags & ?5, ?6, ?7) FROM users
        \\WHERE id = ?2 AND deleted_at IS NULL AND (?4 IS NULL OR password_hash = ?4)
    , .{
        blob(hash),
        user_id,
        now_s,
        password_hash,
        users.flag_guest,
        guest_lifetime_s,
        lifetime_s,
    });
    return store.db.changes() == 1;
}

/// The session's user. Expiry slides at most once a day (a guest's: once an hour), and
/// `users.last_seen_at` moves at most once a day.
pub fn verify(store: *Store, hash: *const Hash, now_s: u32) !?Verified {
    store.lock();
    defer store.unlock();
    const found = try find(store, hash) orelse return null;
    if (found.expires_at_s <= now_s) {
        try run(store, "DELETE FROM sessions WHERE token_hash = ?1", .{blob(hash)});
        return null;
    }
    const session_lifetime_s = if (found.guest) guest_lifetime_s else lifetime_s;
    const step_s: u32 = if (found.guest) hour_s else day_s;
    const slid = found.expires_at_s < now_s + session_lifetime_s - step_s;
    if (slid) {
        try run(store, "UPDATE sessions SET expires_at = ?2 WHERE token_hash = ?1", .{
            blob(hash),
            now_s + session_lifetime_s,
        });
    }
    try run(store,
        \\UPDATE users SET last_seen_at = ?2
        \\WHERE id = ?1 AND (last_seen_at IS NULL OR last_seen_at <= ?3)
    , .{ found.user_id, now_s, now_s -| day_s });
    return .{ .user_id = found.user_id, .slid = slid, .guest = found.guest };
}

/// Slides a live guest session used over `/ws`, which sends no cookie back. An account's is left
/// alone: sliding it here would keep `verify` from renewing its cookie.
pub fn touchGuest(store: *Store, hash: *const Hash, now_s: u32) !void {
    store.lock();
    defer store.unlock();
    try run(store,
        \\UPDATE sessions SET expires_at = ?3
        \\WHERE token_hash = ?1 AND expires_at > ?2 AND expires_at < ?4
        \\  AND user_id IN (SELECT id FROM users WHERE flags & ?5 != 0)
    , .{
        blob(hash),
        now_s,
        now_s + guest_lifetime_s,
        now_s + guest_lifetime_s - hour_s,
        users.flag_guest,
    });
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

const Session = struct { user_id: api.UserId, expires_at_s: u32, guest: bool };

fn find(store: *Store, hash: *const Hash) !?Session {
    const statement = try store.db.prepare(
        "SELECT s.user_id, s.expires_at, u.flags FROM sessions s " ++
            "JOIN users u ON u.id = s.user_id WHERE s.token_hash = ?1",
    );
    defer statement.deinit();
    try statement.bind(.{blob(hash)});
    if (!try statement.step()) return null;
    return .{
        .user_id = try statement.columnInt(api.UserId, 0),
        .expires_at_s = try statement.columnInt(u32, 1),
        .guest = users.flagsMarkGuest(try statement.columnInt(u32, 2)),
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

test "a guest session lasts 24 hours and slides after an hour of use" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try users.insert(&store, .{ .username = "Guest 100001", .guest = true }, 0);
    try std.testing.expect(try create(&store, &first, id, null, 0));
    try std.testing.expectEqual(guest_lifetime_s, (try find(&store, &first)).?.expires_at_s);
    const early = (try verify(&store, &first, hour_s)).?;
    try std.testing.expect(early.guest);
    try std.testing.expect(!early.slid);
    try std.testing.expect((try verify(&store, &first, 2 * hour_s)).?.slid);
    const expiry = 2 * hour_s + guest_lifetime_s;
    try std.testing.expectEqual(expiry, (try find(&store, &first)).?.expires_at_s);
    try std.testing.expectEqual(null, try verify(&store, &first, expiry));
}

test "socket use keeps a guest's session alive, and no one else's" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const guest = try users.insert(&store, .{ .username = "Guest 1", .guest = true }, 0);
    const member = try users.insert(&store, .{ .username = "Mira" }, 0);
    try std.testing.expect(try create(&store, &first, guest, null, 0));
    try std.testing.expect(try create(&store, &second, member, null, 0));

    try touchGuest(&store, &first, day_s - 1);
    try touchGuest(&store, &second, day_s - 1);
    try std.testing.expect(try anyLive(&store, guest, 2 * day_s - 2));
    try std.testing.expect(!try anyLive(&store, member, lifetime_s));

    // An expired session is not brought back.
    try touchGuest(&store, &first, 3 * day_s);
    try std.testing.expect(!try anyLive(&store, guest, 3 * day_s));
}
