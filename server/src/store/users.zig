//! The `users` table.

const std = @import("std");
const api = @import("api");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const sessions = @import("sessions.zig");
const Allocator = std.mem.Allocator;

pub const deleted_username = "Deleted account";

/// Bit 0 of `users.flags`: the account is a guest's. The other bits are unused.
pub const flag_guest: u32 = 1;

pub const NewUser = struct {
    username: []const u8,
    email: ?[]const u8 = null,
    password_hash: ?[]const u8 = null,
    discord_id: ?[]const u8 = null,
    guest: bool = false,
};

/// One row, in column order.
pub const UserRow = struct {
    id: api.UserId,
    username: []const u8,
    email: ?[]const u8,
    email_verified_at_s: ?u32,
    password_hash: ?[]const u8,
    discord_id: ?[]const u8,
    icon_id: u16,
    settings_json: []const u8,
    flags: u32,
    created_at_s: u32,
    last_seen_at_s: ?u32,
    deleted_at_s: ?u32,

    pub fn isGuest(row: UserRow) bool {
        return flagsMarkGuest(row.flags);
    }
};

/// For a query that reads `flags` without the rest of the row.
pub fn flagsMarkGuest(flags: u32) bool {
    return flags & flag_guest != 0;
}

const select_row =
    \\SELECT id, username, email, email_verified_at, password_hash, discord_id, icon_id,
    \\  settings_json, flags, created_at, last_seen_at, deleted_at
    \\FROM users
;

/// `error.Constraint`: the username, email or Discord id is taken.
pub fn insert(store: *Store, user: NewUser, now_s: u32) sqlite.Error!api.UserId {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\INSERT INTO users (username, email, password_hash, discord_id, created_at, flags)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6)
    );
    defer statement.deinit();
    try statement.bind(.{
        user.username,
        user.email,
        user.password_hash,
        user.discord_id,
        now_s,
        if (user.guest) flag_guest else @as(u32, 0),
    });
    // An INSERT returns no row.
    _ = try statement.step();
    return std.math.cast(api.UserId, store.db.lastInsertId()) orelse error.Corrupt;
}

/// Includes deleted accounts.
pub fn hasUsers(store: *Store) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare("SELECT 1 FROM users LIMIT 1");
    defer statement.deinit();
    return statement.step();
}

pub fn findById(store: *Store, arena: Allocator, id: api.UserId) !?UserRow {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(select_row ++ " WHERE id = ?1");
    defer statement.deinit();
    try statement.bind(.{id});
    return readRow(statement, arena);
}

/// `login` is a username or an email, in any case. Deleted accounts cannot sign in.
pub fn findByLogin(store: *Store, arena: Allocator, login: []const u8) !?UserRow {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        select_row ++ " WHERE (username = ?1 OR email = ?1) AND deleted_at IS NULL",
    );
    defer statement.deinit();
    try statement.bind(.{login});
    return readRow(statement, arena);
}

pub fn publicUser(store: *Store, arena: Allocator, id: api.UserId) !api.PublicUser {
    const row = try findById(store, arena, id) orelse return error.UserNotFound;
    const deleted = row.deleted_at_s != null;
    const guest = row.isGuest();
    return .{
        .id = row.id,
        // A guest's name was never theirs to hide: finished games keep showing it.
        .username = if (deleted and !guest) deleted_username else row.username,
        .icon_id = row.icon_id,
        .deleted = deleted,
        .guest = guest,
    };
}

/// Guests nobody is signed in as and who are not deleted yet, at most `buffer.len` of them,
/// picked at random so that ones the caller skips cannot hold back the rest.
/// A guest younger than `grace_s` may not have its session written yet, so it is left alone.
pub fn expiredGuests(
    store: *Store,
    now_s: u32,
    grace_s: u32,
    buffer: []api.UserId,
) sqlite.Error![]api.UserId {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\SELECT id FROM users
        \\WHERE flags & ?1 != 0 AND deleted_at IS NULL AND created_at <= ?2 AND NOT EXISTS
        \\  (SELECT 1 FROM sessions WHERE user_id = users.id AND expires_at > ?3)
        \\ORDER BY random() LIMIT ?4
    );
    defer statement.deinit();
    const len_max: u32 = @intCast(buffer.len);
    try statement.bind(.{ flag_guest, now_s -| grace_s, now_s, len_max });
    var len: u32 = 0;
    while (try statement.step()) : (len += 1) {
        buffer[len] = try statement.columnInt(api.UserId, 0);
    }
    return buffer[0..len];
}

/// False for a deleted account. `error.Constraint`: the username is taken.
pub fn updateProfile(
    store: *Store,
    id: api.UserId,
    username: []const u8,
    icon_id: u16,
    settings_json: []const u8,
) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\UPDATE users SET username = ?2, icon_id = ?3, settings_json = ?4
        \\WHERE id = ?1 AND deleted_at IS NULL
    );
    defer statement.deinit();
    try statement.bind(.{ id, username, icon_id, settings_json });
    // An UPDATE returns no row.
    _ = try statement.step();
    return store.db.changes() == 1;
}

/// False for a deleted account.
pub fn setPasswordHash(store: *Store, id: api.UserId, password_hash: []const u8) !bool {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        "UPDATE users SET password_hash = ?2 WHERE id = ?1 AND deleted_at IS NULL",
    );
    defer statement.deinit();
    try statement.bind(.{ id, password_hash });
    // An UPDATE returns no row.
    _ = try statement.step();
    return store.db.changes() == 1;
}

/// Replaces `old_hash` (null: no password yet). False, and nothing written, when it is no
/// longer the stored one or the account is deleted.
pub fn replacePasswordHash(
    store: *Store,
    id: api.UserId,
    old_hash: ?[]const u8,
    new_hash: []const u8,
) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    return replaceLocked(store, id, old_hash, new_hash);
}

/// `replacePasswordHash` plus signing out every session but `keep` and voiding reset links,
/// in one transaction.
pub fn changePassword(
    store: *Store,
    id: api.UserId,
    old_hash: ?[]const u8,
    new_hash: []const u8,
    keep: ?*const sessions.Hash,
) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    try store.db.begin();
    errdefer store.db.rollback();
    const replaced = try replaceLocked(store, id, old_hash, new_hash);
    if (replaced) try revokeLocked(store, id, keep);
    try store.db.commit();
    return replaced;
}

/// The emailed-link password change: `email` proved to be theirs, so it is marked verified,
/// and every session and reset link ends. The Discord link goes too (they can link again):
/// whoever made the account may not own the address, and "verified" does not rule that out,
/// since the owner can be led to click the verify link. False, and nothing written, when
/// `email` is not the account's or the account is deleted.
pub fn resetPassword(
    store: *Store,
    id: api.UserId,
    email: []const u8,
    new_hash: []const u8,
    now_s: u32,
) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    try store.db.begin();
    errdefer store.db.rollback();
    const statement = try store.db.prepare(
        \\UPDATE users SET password_hash = ?3, discord_id = NULL,
        \\  email_verified_at = coalesce(email_verified_at, ?4)
        \\WHERE id = ?1 AND email = ?2 AND deleted_at IS NULL
    );
    defer statement.deinit();
    try statement.bind(.{ id, email, new_hash, now_s });
    _ = try statement.step();
    const replaced = store.db.changes() == 1;
    if (replaced) try revokeLocked(store, id, null);
    try store.db.commit();
    return replaced;
}

/// What a password change ends.
fn revokeLocked(store: *Store, id: api.UserId, keep: ?*const sessions.Hash) sqlite.Error!void {
    const signed_out = try store.db.prepare(
        "DELETE FROM sessions WHERE user_id = ?1 AND token_hash IS NOT ?2",
    );
    defer signed_out.deinit();
    const kept: ?sqlite.Blob = if (keep) |hash| .{ .bytes = hash } else null;
    try signed_out.bind(.{ id, kept });
    _ = try signed_out.step();
    const voided = try store.db.prepare(
        "DELETE FROM email_tokens WHERE user_id = ?1 AND kind = 'reset'",
    );
    defer voided.deinit();
    try voided.bind(.{id});
    _ = try voided.step();
}

fn replaceLocked(
    store: *Store,
    id: api.UserId,
    old_hash: ?[]const u8,
    new_hash: []const u8,
) sqlite.Error!bool {
    const statement = try store.db.prepare(
        \\UPDATE users SET password_hash = ?3
        \\WHERE id = ?1 AND password_hash IS ?2 AND deleted_at IS NULL
    );
    defer statement.deinit();
    try statement.bind(.{ id, old_hash, new_hash });
    _ = try statement.step();
    return store.db.changes() == 1;
}

/// The opponent of each unfinished or saved game wins it, but not of a saved game that is ranked
/// (it ended with no result) or was resumed (it goes on as its child).
// For the games with no room loaded: `rooms/channel.concedeUser` tells the loaded ones first.
fn concedeLocked(store: *Store, id: api.UserId, now_s: u32) sqlite.Error!void {
    const unfinished =
        \\SELECT g.id FROM games g JOIN game_players p ON p.game_id = g.id
        \\WHERE p.user_id = ?1 AND g.status IN ('setup', 'live', 'saved')
        \\  AND NOT (g.status = 'saved' AND (g.ranked = 1
        \\    OR EXISTS (SELECT 1 FROM games c WHERE c.parent_game_id = g.id)))
    ;
    // A game in play-on already has its result, which stays (ADR-0013).
    const results = try store.db.prepare(
        "UPDATE game_players SET result = iif(user_id = ?1, 'loss', 'win') " ++
            "WHERE result IS NULL AND game_id IN (" ++ unfinished ++ ")",
    );
    defer results.deinit();
    try results.bind(.{id});
    _ = try results.step();
    const ends = try store.db.prepare(
        "UPDATE games SET status = 'finished', ended_at = ?2, winner_user_id = " ++
            "(SELECT user_id FROM game_players WHERE game_id = games.id AND result = 'win') " ++
            "WHERE id IN (" ++ unfinished ++ ")",
    );
    defer ends.deinit();
    try ends.bind(.{ id, now_s });
    _ = try ends.step();
}

/// Wipes the account in one transaction (ARCHITECTURE §11). The row and username stay for
/// finished games, so the name is reserved. Unfinished and saved games are conceded, except
/// saved games that are ranked or already resumed.
pub fn deleteAccount(store: *Store, id: api.UserId, now_s: u32) sqlite.Error!void {
    store.lock();
    defer store.unlock();
    try store.db.begin();
    errdefer store.db.rollback();
    try concedeLocked(store, id, now_s);
    const wipes = [_][]const u8{
        "DELETE FROM sessions WHERE user_id = ?1",
        "DELETE FROM lists WHERE user_id = ?1",
        "DELETE FROM achievements WHERE user_id = ?1",
        "DELETE FROM email_tokens WHERE user_id = ?1",
        "UPDATE chat_messages SET text = '[deleted]' WHERE user_id = ?1",
    };
    for (wipes) |sql| {
        const statement = try store.db.prepare(sql);
        defer statement.deinit();
        try statement.bind(.{id});
        _ = try statement.step();
    }
    const statement = try store.db.prepare(
        \\UPDATE users SET email = NULL, email_verified_at = NULL, password_hash = NULL,
        \\  discord_id = NULL, settings_json = '{}', icon_id = 0, deleted_at = ?2
        \\WHERE id = ?1
    );
    defer statement.deinit();
    try statement.bind(.{ id, now_s });
    _ = try statement.step();
    try store.db.commit();
}

/// Marks `email` verified. False when it is no longer the account's address.
pub fn markEmailVerified(
    store: *Store,
    id: api.UserId,
    email: []const u8,
    now_s: u32,
) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\UPDATE users SET email_verified_at = ?3
        \\WHERE id = ?1 AND email = ?2 AND deleted_at IS NULL
    );
    defer statement.deinit();
    try statement.bind(.{ id, email, now_s });
    _ = try statement.step();
    return store.db.changes() == 1;
}

/// Deleted accounts have no Discord id left, so they are never found.
pub fn findIdByDiscord(store: *Store, discord_id: []const u8) sqlite.Error!?api.UserId {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare("SELECT id FROM users WHERE discord_id = ?1");
    defer statement.deinit();
    try statement.bind(.{discord_id});
    if (!try statement.step()) return null;
    return try statement.columnInt(api.UserId, 0);
}

/// False for a deleted account. `error.Constraint`: another account has this Discord id.
pub fn linkDiscord(store: *Store, id: api.UserId, discord_id: []const u8) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        "UPDATE users SET discord_id = ?2 WHERE id = ?1 AND deleted_at IS NULL",
    );
    defer statement.deinit();
    try statement.bind(.{ id, discord_id });
    _ = try statement.step();
    return store.db.changes() == 1;
}

/// False, and still linked, without a password: Discord is then the only way in.
pub fn unlinkDiscord(store: *Store, id: api.UserId) sqlite.Error!bool {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\UPDATE users SET discord_id = NULL
        \\WHERE id = ?1 AND password_hash IS NOT NULL AND deleted_at IS NULL
    );
    defer statement.deinit();
    try statement.bind(.{id});
    _ = try statement.step();
    return store.db.changes() == 1;
}

fn readRow(statement: sqlite.Statement, arena: Allocator) !?UserRow {
    if (!try statement.step()) return null;
    return .{
        .id = try statement.columnInt(api.UserId, 0),
        .username = try statement.columnText(arena, 1),
        .email = try statement.columnOptionalText(arena, 2),
        .email_verified_at_s = try statement.columnOptionalInt(u32, 3),
        .password_hash = try statement.columnOptionalText(arena, 4),
        .discord_id = try statement.columnOptionalText(arena, 5),
        .icon_id = try statement.columnInt(u16, 6),
        .settings_json = try statement.columnText(arena, 7),
        .flags = try statement.columnInt(u32, 8),
        .created_at_s = try statement.columnInt(u32, 9),
        .last_seen_at_s = try statement.columnOptionalInt(u32, 10),
        .deleted_at_s = try statement.columnOptionalInt(u32, 11),
    };
}

test "a user is found by id, username and email, ignoring case" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira", .email = "mira@example.com" }, 5);
    const row = (try findById(&store, arena.allocator(), id)).?;
    try std.testing.expectEqualStrings("Mira", row.username);
    try std.testing.expectEqualStrings("{}", row.settings_json);
    try std.testing.expectEqual(@as(u32, 5), row.created_at_s);
    try std.testing.expectEqual(null, row.password_hash);
    for ([_][]const u8{ "mira", "MIRA@example.com" }) |login| {
        const found = (try findByLogin(&store, arena.allocator(), login)).?;
        try std.testing.expectEqual(id, found.id);
    }
    try std.testing.expectEqual(null, try findByLogin(&store, arena.allocator(), "vex"));
}

test "a taken username is Constraint" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira" }, 0);
    try std.testing.expect(id > 0);
    try std.testing.expectError(error.Constraint, insert(&store, .{ .username = "mira" }, 0));
}

test "a deleted account is anonymous and cannot sign in" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira" }, 0);
    try store.db.exec("UPDATE users SET deleted_at = 9");
    const user = try publicUser(&store, arena.allocator(), id);
    try std.testing.expect(user.deleted);
    try std.testing.expectEqualStrings("Deleted account", user.username);
    try std.testing.expectEqual(null, try findByLogin(&store, arena.allocator(), "Mira"));
}

test "deleting an account wipes its data and keeps the name reserved" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{
        .username = "Mira",
        .email = "mira@example.com",
        .password_hash = "hash",
        .discord_id = "1",
    }, 0);
    const settings = "{\"reduced_motion\":true}";
    try std.testing.expect(try updateProfile(&store, id, "Mira", 3, settings));
    try store.db.exec(
        \\INSERT INTO sessions VALUES (x'00', 1, 0, 9);
        \\INSERT INTO lists VALUES (1, 1, 'a', 'terran', 'skirmish', '{}', 0, 0);
        \\INSERT INTO achievements (user_id, achievement_id) VALUES (1, 'a');
        \\INSERT INTO email_tokens VALUES (x'00', 1, 'verify', 'mira@example.com', 9, NULL);
        \\INSERT INTO chat_messages VALUES (1, 'lobby', 1, 'hello', 0);
    );
    try deleteAccount(&store, id, 7);
    const row = (try findById(&store, arena.allocator(), id)).?;
    try std.testing.expectEqual(null, row.email);
    try std.testing.expectEqual(null, row.password_hash);
    try std.testing.expectEqual(null, row.discord_id);
    try std.testing.expectEqualStrings("{}", row.settings_json);
    try std.testing.expectEqual(@as(u16, 0), row.icon_id);
    try std.testing.expectEqual(@as(?u32, 7), row.deleted_at_s);
    const statement = try store.db.prepare(
        \\SELECT (SELECT count(*) FROM sessions) + (SELECT count(*) FROM lists)
        \\  + (SELECT count(*) FROM achievements) + (SELECT count(*) FROM email_tokens),
        \\  (SELECT text FROM chat_messages)
    );
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    try std.testing.expectEqual(@as(u32, 0), try statement.columnInt(u32, 0));
    const chat = try statement.columnText(arena.allocator(), 1);
    try std.testing.expectEqualStrings("[deleted]", chat);
    try std.testing.expectError(error.Constraint, insert(&store, .{ .username = "mira" }, 8));
}

test "deleting an account concedes its unfinished games" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira" }, 0);
    const other = try insert(&store, .{ .username = "Vex" }, 0);
    try std.testing.expectEqual([2]api.UserId{ 1, 2 }, [2]api.UserId{ id, other });
    try store.db.exec(
        \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked, created_at)
        \\VALUES (1, 'setup', '{}', x'00', 'v', 0, 0), (2, 'abandoned', '{}', x'00', 'v', 0, 0);
        \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json) VALUES
        \\  (1, 0, 1, 'terran', '{}'), (1, 1, 2, 'zerg', '{}'),
        \\  (2, 0, 1, 'terran', '{}'), (2, 1, 2, 'zerg', '{}');
    );
    try deleteAccount(&store, id, 7);
    const statement = try store.db.prepare(
        \\SELECT count(*) FROM games g
        \\JOIN game_players mine ON mine.game_id = g.id AND mine.user_id = 1
        \\JOIN game_players theirs ON theirs.game_id = g.id AND theirs.user_id = 2
        \\WHERE g.id = 1 AND g.status = 'finished' AND g.ended_at = 7 AND g.winner_user_id = 2
        \\  AND mine.result = 'loss' AND theirs.result = 'win'
        \\  AND (SELECT status FROM games WHERE id = 2) = 'abandoned'
    );
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    try std.testing.expectEqual(@as(u32, 1), try statement.columnInt(u32, 0));
}

test "a deleted account takes no writes" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira" }, 0);
    try deleteAccount(&store, id, 1);
    try std.testing.expect(!try updateProfile(&store, id, "Vex", 1, "{}"));
    try std.testing.expect(!try setPasswordHash(&store, id, "hash"));
    try std.testing.expect(!try replacePasswordHash(&store, id, null, "hash"));
    try std.testing.expect(!try changePassword(&store, id, null, "hash", null));
}

test "a password changes only from the verified one, ending other sessions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira", .password_hash = "old" }, 0);
    const kept: sessions.Hash = @splat(1);
    const other: sessions.Hash = @splat(2);
    try std.testing.expect(try sessions.create(&store, &kept, id, null, 0));
    try std.testing.expect(try sessions.create(&store, &other, id, null, 0));
    try std.testing.expect(!try changePassword(&store, id, "stale", "new", &kept));
    try std.testing.expect(try sessions.verify(&store, &other, 1) != null);
    try std.testing.expect(try changePassword(&store, id, "old", "new", &kept));
    try std.testing.expectEqual(null, try sessions.verify(&store, &other, 1));
    try std.testing.expect(try sessions.verify(&store, &kept, 1) != null);
    const row = (try findById(&store, arena.allocator(), id)).?;
    try std.testing.expectEqualStrings("new", row.password_hash.?);
}

test "Discord links one account, and unlinks only beside a password" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const mira = try insert(&store, .{ .username = "Mira", .password_hash = "hash" }, 0);
    const vex = try insert(&store, .{ .username = "Vex", .discord_id = "7" }, 0);
    try std.testing.expectError(error.Constraint, linkDiscord(&store, mira, "7"));
    try std.testing.expect(!try unlinkDiscord(&store, vex));
    try std.testing.expectEqual(vex, (try findIdByDiscord(&store, "7")).?);
    try std.testing.expect(try linkDiscord(&store, mira, "8"));
    try std.testing.expect(try unlinkDiscord(&store, mira));
    try std.testing.expectEqual(null, try findIdByDiscord(&store, "8"));
}

test "only the account's current address is marked verified" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira", .email = "a@b.co" }, 0);
    try std.testing.expect(!try markEmailVerified(&store, id, "old@b.co", 1));
    try std.testing.expect(try markEmailVerified(&store, id, "A@b.co", 1));
}

test "a reset drops the Discord link, even on a verified address" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira", .email = "a@b.co" }, 0);
    try std.testing.expect(try linkDiscord(&store, id, "7"));
    try std.testing.expect(!try resetPassword(&store, id, "other@b.co", "x", 1));
    try std.testing.expectEqual(id, (try findIdByDiscord(&store, "7")).?);
    try std.testing.expect(try resetPassword(&store, id, "a@b.co", "new", 1));
    try std.testing.expectEqual(null, try findIdByDiscord(&store, "7"));
    const row = (try findById(&store, arena.allocator(), id)).?;
    try std.testing.expectEqual(@as(?u32, 1), row.email_verified_at_s);
    try std.testing.expect(try linkDiscord(&store, id, "8"));
    try std.testing.expect(try resetPassword(&store, id, "a@b.co", "newer", 2));
    try std.testing.expectEqual(null, try findIdByDiscord(&store, "8"));
}

test "changing the password voids reset links" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira", .password_hash = "old" }, 0);
    try store.db.exec(
        \\INSERT INTO email_tokens VALUES (x'01', 1, 'reset', 'a@b.co', 9, NULL);
        \\INSERT INTO email_tokens VALUES (x'02', 1, 'verify', 'a@b.co', 9, NULL);
    );
    try std.testing.expect(try changePassword(&store, id, "old", "new", null));
    const statement = try store.db.prepare("SELECT group_concat(kind) FROM email_tokens");
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    const kinds = try statement.columnText(arena.allocator(), 0);
    try std.testing.expectEqualStrings("verify", kinds);
}

test "a game in play-on keeps its result when a player's account goes" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Mira" }, 0);
    _ = try insert(&store, .{ .username = "Vex" }, 0);
    try store.db.exec(
        \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked, created_at,
        \\  winner_user_id) VALUES (1, 'live', '{}', x'00', 'v', 0, 0, 1);
        \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json, result)
        \\VALUES (1, 0, 1, 'terran', '{}', 'win'), (1, 1, 2, 'zerg', '{}', 'loss')
    );
    try deleteAccount(&store, id, 7);
    const statement = try store.db.prepare(
        \\SELECT count(*) FROM games g JOIN game_players p ON p.game_id = g.id
        \\WHERE g.status = 'finished' AND g.winner_user_id = 1
        \\  AND p.result = iif(p.user_id = 1, 'win', 'loss')
    );
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    try std.testing.expectEqual(@as(u32, 2), try statement.columnInt(u32, 0));
}

test "a guest is flagged and keeps its name once deleted" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const id = try insert(&store, .{ .username = "Guest 482913", .guest = true }, 0);
    try std.testing.expect((try publicUser(&store, arena.allocator(), id)).guest);
    try deleteAccount(&store, id, 1);
    const gone = try publicUser(&store, arena.allocator(), id);
    try std.testing.expect(gone.deleted);
    try std.testing.expect(gone.guest);
    try std.testing.expectEqualStrings("Guest 482913", gone.username);
}

test "expired guests are old enough, signed out, not yet deleted guests" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const idle = try insert(&store, .{ .username = "Guest 100001", .guest = true }, 0);
    const live = try insert(&store, .{ .username = "Guest 100002", .guest = true }, 0);
    const young = try insert(&store, .{ .username = "Guest 100003", .guest = true }, 950);
    const gone = try insert(&store, .{ .username = "Guest 100004", .guest = true }, 0);
    const member = try insert(&store, .{ .username = "Mira" }, 0);
    try std.testing.expect(young > 0);
    try std.testing.expect(member > 0);
    const hash: sessions.Hash = @splat(1);
    try std.testing.expect(try sessions.create(&store, &hash, live, null, 900));
    try deleteAccount(&store, gone, 1);
    var buffer: [8]api.UserId = undefined;
    const found = try expiredGuests(&store, 1000, 60, &buffer);
    try std.testing.expectEqualSlices(api.UserId, &.{idle}, found);
    // The buffer bounds the batch.
    try std.testing.expectEqual(0, (try expiredGuests(&store, 1000, 60, buffer[0..0])).len);
}
