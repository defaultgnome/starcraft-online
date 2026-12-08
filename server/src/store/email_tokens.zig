//! The `email_tokens` table: single-use links. It knows only the sha256 of a token.

const std = @import("std");
const api = @import("api");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const users = @import("users.zig");
const Allocator = std.mem.Allocator;

pub const Hash = [32]u8;
pub const Kind = enum { verify, reset };
pub const NewToken = struct { user_id: api.UserId, kind: Kind, email: []const u8 };
pub const Used = struct { user_id: api.UserId, email: []const u8 };

/// How long a link works. A reset link grants the account, so it lives shorter.
pub const verify_lifetime_s: u32 = 24 * 60 * 60;
pub const reset_lifetime_s: u32 = 60 * 60;

pub fn lifetimeSeconds(kind: Kind) u32 {
    return switch (kind) {
        .verify => verify_lifetime_s,
        .reset => reset_lifetime_s,
    };
}

/// Replaces the user's earlier token of this kind and drops expired ones. A deleted account
/// gets none.
pub fn create(store: *Store, hash: *const Hash, new: NewToken, now_s: u32) sqlite.Error!void {
    store.lock();
    defer store.unlock();
    try store.db.begin();
    errdefer store.db.rollback();
    {
        const statement = try store.db.prepare(
            "DELETE FROM email_tokens WHERE expires_at <= ?1 OR (user_id = ?2 AND kind = ?3)",
        );
        defer statement.deinit();
        try statement.bind(.{ now_s, new.user_id, new.kind });
        _ = try statement.step();
    }
    const statement = try store.db.prepare(
        \\INSERT INTO email_tokens (token_hash, user_id, kind, email, expires_at)
        \\SELECT ?1, id, ?3, ?4, ?5 FROM users WHERE id = ?2 AND deleted_at IS NULL
    );
    defer statement.deinit();
    const blob: sqlite.Blob = .{ .bytes = hash };
    const expires_s = now_s + lifetimeSeconds(new.kind);
    try statement.bind(.{ blob, new.user_id, new.kind, new.email, expires_s });
    _ = try statement.step();
    try store.db.commit();
}

/// Spends the token: one statement, so two requests cannot both use it.
pub fn consume(
    store: *Store,
    arena: Allocator,
    hash: *const Hash,
    kind: Kind,
    now_s: u32,
) !?Used {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\UPDATE email_tokens SET used_at = ?3
        \\WHERE token_hash = ?1 AND kind = ?2 AND used_at IS NULL AND expires_at > ?3
        \\RETURNING user_id, email
    );
    defer statement.deinit();
    const blob: sqlite.Blob = .{ .bytes = hash };
    try statement.bind(.{ blob, kind, now_s });
    if (!try statement.step()) return null;
    const used: Used = .{
        .user_id = try statement.columnInt(api.UserId, 0),
        .email = try statement.columnText(arena, 1),
    };
    // Run to the end, so a failed commit is reported here.
    _ = try statement.step();
    return used;
}

test "a token works once, for its kind, until it expires" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try users.insert(&store, .{ .username = "Mira" }, 0);
    const first: Hash = @splat(1);
    try create(&store, &first, .{ .user_id = id, .kind = .reset, .email = "a@b.co" }, 0);
    try std.testing.expectEqual(null, try consume(&store, a, &first, .verify, 1));
    const expiry_s = lifetimeSeconds(.reset);
    try std.testing.expectEqual(null, try consume(&store, a, &first, .reset, expiry_s));
    const used = (try consume(&store, a, &first, .reset, 1)).?;
    try std.testing.expectEqual(id, used.user_id);
    try std.testing.expectEqualStrings("a@b.co", used.email);
    try std.testing.expectEqual(null, try consume(&store, a, &first, .reset, 2));
}

test "a newer token replaces the older one; a deleted account gets none" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try users.insert(&store, .{ .username = "Mira" }, 0);
    const first: Hash = @splat(1);
    const second: Hash = @splat(2);
    const new: NewToken = .{ .user_id = id, .kind = .verify, .email = "a@b.co" };
    try create(&store, &first, new, 0);
    try create(&store, &second, new, 0);
    try std.testing.expectEqual(null, try consume(&store, a, &first, .verify, 1));
    try users.deleteAccount(&store, id, 1);
    try create(&store, &first, new, 2);
    try std.testing.expectEqual(null, try consume(&store, a, &first, .verify, 3));
}
