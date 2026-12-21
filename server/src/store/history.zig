//! Profile, history and leaderboard reads.

const std = @import("std");
const api = @import("api");
const users = @import("users.zig");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const games = @import("games.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.history);

/// Soft limit, per profile: only the newest games are counted.
const games_counted_max = 10_000;
/// Soft limit.
const leaderboard_entries_max = 50;
/// Soft limit, entries.
pub const page_len_max = 50;

const faction_count = @typeInfo(api.Faction).@"enum".field_names.len;

/// Null when there is no such user, or a guest. A deleted account keeps its record.
pub fn profile(store: *Store, arena: Allocator, user_id: api.UserId) !?api.Profile {
    const row = try users.findById(store, arena, user_id) orelse return null;
    if (row.isGuest()) return null;
    const user = try users.publicUser(store, arena, user_id);
    const tally = try tallyGames(store, user_id);
    var by_faction: std.ArrayList(api.FactionRecord) = .empty;
    for (tally.by_faction, 0..) |record, index| {
        if (record.games == 0) continue;
        const faction: api.Faction = @fromBackingInt(@intCast(index));
        try by_faction.append(arena, .{ .faction = faction, .record = record });
    }
    return .{
        .user = user,
        .joined_at_s = row.created_at_s,
        .last_seen_at_s = if (user.deleted) null else row.last_seen_at_s,
        .record = tally.record,
        .by_faction = by_faction.items,
        .win_streak = tally.streak,
        .win_streak_best = tally.streak_best,
    };
}

/// Games of any status with an id below `before`, newest first. `limit` is 1..`page_len_max`.
pub fn page(
    store: *Store,
    arena: Allocator,
    user_id: api.UserId,
    before: ?api.GameId,
    limit: u32,
) !api.HistoryPage {
    std.debug.assert(limit >= 1);
    std.debug.assert(limit <= page_len_max);
    const rows = try pageRows(store, arena, user_id, before, limit);
    const shown = rows[0..@min(rows.len, limit)];
    // Names are read after the query: `publicUser` takes the lock itself.
    const me = if (shown.len > 0) try users.publicUser(store, arena, user_id) else undefined;
    const entries = try arena.alloc(api.HistoryEntry, shown.len);
    for (entries, shown) |*entry, row| {
        entry.* = row.entry;
        entry.me.user = me;
        entry.opponent.user = try users.publicUser(store, arena, row.opponent_id);
    }
    const more = rows.len > limit;
    return .{
        .entries = entries,
        .next_before = if (more) entries[entries.len - 1].game_id else null,
    };
}

/// The most wins over finished games; ties go to fewer losses, then the lower id.
pub fn leaderboard(store: *Store, arena: Allocator) ![]const api.LeaderboardEntry {
    var ids: [leaderboard_entries_max]api.UserId = undefined;
    var records: [leaderboard_entries_max]api.Record = undefined;
    const len = try leaderboardRows(store, &ids, &records);
    const entries = try arena.alloc(api.LeaderboardEntry, len);
    for (entries, ids[0..len], records[0..len], 1..) |*entry, id, record, rank| {
        entry.* = .{
            .rank = @intCast(rank),
            .user = try users.publicUser(store, arena, id),
            .record = record,
        };
    }
    return entries;
}

const Tally = struct {
    record: api.Record = empty_record,
    by_faction: [faction_count]api.Record = @splat(empty_record),
    streak: u32 = 0,
    streak_best: u32 = 0,
};

const empty_record: api.Record = .{ .games = 0, .wins = 0, .losses = 0 };

/// One scan, newest first: the current streak is the run of wins before anything else.
fn tallyGames(store: *Store, user_id: api.UserId) !Tally {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\SELECT p.faction, p.result FROM game_players p JOIN games g ON g.id = p.game_id
        \\WHERE p.user_id = ?1 AND g.status = 'finished'
        \\ORDER BY g.ended_at DESC, g.id DESC LIMIT ?2
    );
    defer statement.deinit();
    try statement.bind(.{ user_id, games_counted_max });
    var tally: Tally = .{};
    var run: u32 = 0;
    var current = true;
    while (try statement.step()) {
        const result = columnEnum(api.GameResult, statement, 1) catch |err| {
            if (err != error.Corrupt) return err;
            log.warn("user {d}: a game with an unknown result is not counted", .{user_id});
            continue;
        };
        count(&tally.record, result);
        if (columnEnum(api.Faction, statement, 0)) |faction| {
            count(&tally.by_faction[@backingInt(faction)], result);
        } else |err| {
            if (err != error.Corrupt) return err;
            log.warn("user {d}: a game with an unknown faction counts for none", .{user_id});
        }
        run = if (result == .win) run + 1 else 0;
        if (result != .win) current = false;
        if (current) tally.streak = run;
        tally.streak_best = @max(tally.streak_best, run);
    }
    if (tally.record.games == games_counted_max) {
        log.warn("user {d}: only the newest {d} games count", .{ user_id, games_counted_max });
    }
    return tally;
}

fn count(record: *api.Record, result: api.GameResult) void {
    record.games += 1;
    if (result == .win) record.wins += 1;
    if (result == .loss) record.losses += 1;
}

/// An entry still missing both users.
const PageRow = struct { entry: api.HistoryEntry, opponent_id: api.UserId };

/// One row more than `limit`, so the caller knows whether an older page exists.
fn pageRows(
    store: *Store,
    arena: Allocator,
    user_id: api.UserId,
    before: ?api.GameId,
    limit: u32,
) ![]const PageRow {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\SELECT g.id, g.status, g.ranked, g.settings_json, g.created_at, g.ended_at,
        \\  me.faction, me.vp, me.result, other.user_id, other.faction, other.vp, other.result,
        \\  g.replay_purged_at IS NOT NULL
        \\FROM game_players me
        \\JOIN games g ON g.id = me.game_id
        \\JOIN game_players other ON other.game_id = me.game_id AND other.seat <> me.seat
        \\WHERE me.user_id = ?1 AND (?2 IS NULL OR me.game_id < ?2)
        \\ORDER BY me.game_id DESC LIMIT ?3
    );
    defer statement.deinit();
    try statement.bind(.{ user_id, before, limit + 1 });
    var rows: std.ArrayList(PageRow) = .empty;
    while (try statement.step()) {
        // A game written under older content may not parse now: it is flagged, not a 500.
        const row = readPageRow(statement, arena) catch |err| blk: {
            if (!isStoredDataError(err)) return err;
            log.warn("user {d}: unreadable game ({t}) shown as a placeholder", .{ user_id, err });
            break :blk try placeholderRow(statement);
        };
        try rows.append(arena, row);
    }
    return rows.items;
}

/// Errors of stored text that no longer matches the types; anything else is a real failure.
fn isStoredDataError(err: anyerror) bool {
    return switch (err) {
        error.Corrupt,
        error.SyntaxError,
        error.UnexpectedEndOfInput,
        error.UnexpectedToken,
        error.InvalidEnumTag,
        error.UnknownField,
        error.MissingField,
        error.DuplicateField,
        error.InvalidCharacter,
        error.InvalidNumber,
        error.Overflow,
        error.LengthMismatch,
        => true,
        else => false,
    };
}

/// The game with what its plain columns give; everything content-typed is neutral.
fn placeholderRow(statement: sqlite.Statement) !PageRow {
    const side: api.HistorySide = .{
        .user = undefined,
        .faction = @fromBackingInt(0),
        .vp = 0,
        .result = null,
    };
    return .{
        .opponent_id = try statement.columnInt(api.UserId, 9),
        .entry = .{
            .game_id = try statement.columnInt(api.GameId, 0),
            .status = columnEnum(api.GameStatus, statement, 1) catch .abandoned,
            .ranked = try statement.columnInt(u1, 2) == 1,
            .readable = false,
            .replay_purged = try statement.columnInt(u1, 13) == 1,
            .scale = null,
            .created_at_s = try statement.columnInt(u32, 4),
            .ended_at_s = try statement.columnOptionalInt(u32, 5),
            .me = side,
            .opponent = side,
        },
    };
}

fn readPageRow(statement: sqlite.Statement, arena: Allocator) !PageRow {
    // Games stored before Custom hold `scale` and no `limits`.
    const Stored = struct { scale: ?api.EngagementScale = null, limits: ?api.Limits = null };
    const settings_json = try statement.columnText(arena, 3);
    const settings = try std.json.parseFromSliceLeaky(Stored, arena, settings_json, .{
        .ignore_unknown_fields = true,
    });
    // Neither: nothing says what the game was played at.
    if (settings.limits == null and settings.scale == null) return placeholderRow(statement);
    // Null: a Custom game.
    const scale: ?api.EngagementScale = if (settings.limits) |limits| switch (limits) {
        .scale => |scale| scale,
        .custom => null,
    } else settings.scale;
    return .{
        .opponent_id = try statement.columnInt(api.UserId, 9),
        .entry = .{
            .game_id = try statement.columnInt(api.GameId, 0),
            .status = try columnEnum(api.GameStatus, statement, 1),
            .ranked = try statement.columnInt(u1, 2) == 1,
            .readable = true,
            .replay_purged = try statement.columnInt(u1, 13) == 1,
            .scale = scale,
            .created_at_s = try statement.columnInt(u32, 4),
            .ended_at_s = try statement.columnOptionalInt(u32, 5),
            .me = try readSide(statement, arena, 6),
            .opponent = try readSide(statement, arena, 10),
        },
    };
}

/// `user` is filled in by `page`.
fn readSide(
    statement: sqlite.Statement,
    arena: Allocator,
    faction_column: u31,
) !api.HistorySide {
    // The columns are faction, vp, result.
    const result = try statement.columnOptionalText(arena, faction_column + 2);
    return .{
        .user = undefined,
        .faction = try columnEnum(api.Faction, statement, faction_column),
        .vp = try statement.columnInt(u32, faction_column + 1),
        // NULL until the game is finished.
        .result = if (result) |text|
            std.meta.stringToEnum(api.GameResult, text) orelse return error.Corrupt
        else
            null,
    };
}

fn leaderboardRows(
    store: *Store,
    ids: *[leaderboard_entries_max]api.UserId,
    records: *[leaderboard_entries_max]api.Record,
) sqlite.Error!u32 {
    store.lock();
    defer store.unlock();
    const statement = try store.db.prepare(
        \\SELECT u.id, count(*), sum(p.result = 'win') AS wins, sum(p.result = 'loss') AS losses
        \\FROM game_players p
        \\JOIN games g ON g.id = p.game_id
        \\JOIN users u ON u.id = p.user_id
        \\WHERE g.status = 'finished' AND u.deleted_at IS NULL AND u.flags & ?2 = 0
        \\GROUP BY u.id ORDER BY wins DESC, losses, u.id LIMIT ?1
    );
    defer statement.deinit();
    try statement.bind(.{ leaderboard_entries_max, users.flag_guest });
    var len: u32 = 0;
    while (try statement.step()) : (len += 1) {
        ids[len] = try statement.columnInt(api.UserId, 0);
        records[len] = .{
            .games = try statement.columnInt(u32, 1),
            .wins = try statement.columnInt(u32, 2),
            .losses = try statement.columnInt(u32, 3),
        };
    }
    return len;
}

/// For columns that store an enum's tag name.
fn columnEnum(comptime T: type, statement: sqlite.Statement, column: u31) sqlite.Error!T {
    // Longer than every tag name; a longer value is not one of them.
    var buffer: [16]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&buffer);
    const text = statement.columnText(fixed.allocator(), column) catch return error.Corrupt;
    return std.meta.stringToEnum(T, text) orelse error.Corrupt;
}

fn testGame(winner: ?api.UserId, a: api.UserId, b: api.UserId, ended_at_s: u32) games.FinishedGame {
    const results: [2]api.GameResult = if (winner == null)
        .{ .draw, .draw }
    else if (winner == a) .{ .win, .loss } else .{ .loss, .win };
    return .{
        .settings_json = "{\"limits\":{\"scale\":\"standard\"}}",
        .rules_version = "test",
        .seed = @splat(0),
        .ranked = true,
        .created_at_s = ended_at_s,
        .ended_at_s = ended_at_s,
        .players = .{
            .{ .user_id = a, .faction = .terran, .vp = 5, .result = results[0] },
            .{ .user_id = b, .faction = .zerg, .vp = 3, .result = results[1] },
        },
    };
}

test "a profile counts the record, factions and streaks" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try std.testing.expect(!try users.hasUsers(&store));
    const a = try users.insert(&store, .{ .username = "A" }, 7);
    const b = try users.insert(&store, .{ .username = "B" }, 7);
    try std.testing.expect(try users.hasUsers(&store));
    // Oldest first, for A: W W W L D W W.
    const winners = [_]?api.UserId{ a, a, a, b, null, a, a };
    for (winners, 1..) |winner, at| {
        try games.insertFinished(&store, testGame(winner, a, b, @intCast(at)));
    }

    const found = (try profile(&store, arena, a)).?;
    try std.testing.expectEqual(api.Record{ .games = 7, .wins = 5, .losses = 1 }, found.record);
    try std.testing.expectEqual(@as(u32, 2), found.win_streak);
    try std.testing.expectEqual(@as(u32, 3), found.win_streak_best);
    try std.testing.expectEqual(@as(u32, 7), found.joined_at_s);
    try std.testing.expectEqual(@as(usize, 1), found.by_faction.len);
    try std.testing.expectEqual(api.Faction.terran, found.by_faction[0].faction);
    try std.testing.expectEqual(found.record, found.by_faction[0].record);
    try std.testing.expectEqual(null, try profile(&store, arena, 99));
}

test "history pages back by game id" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const a = try users.insert(&store, .{ .username = "A" }, 0);
    const b = try users.insert(&store, .{ .username = "B" }, 0);
    for (1..4) |at| try games.insertFinished(&store, testGame(a, a, b, @intCast(at)));

    const first = try page(&store, arena, b, null, 2);
    try std.testing.expectEqual(@as(usize, 2), first.entries.len);
    try std.testing.expectEqual(@as(?api.GameId, 2), first.next_before);
    const entry = first.entries[0];
    try std.testing.expectEqual(@as(api.GameId, 3), entry.game_id);
    try std.testing.expectEqual(@as(?api.EngagementScale, .standard), entry.scale);
    try std.testing.expectEqualStrings("B", entry.me.user.username);
    try std.testing.expectEqualStrings("A", entry.opponent.user.username);
    try std.testing.expectEqual(@as(?api.GameResult, .loss), entry.me.result);
    try std.testing.expectEqual(@as(u32, 5), entry.opponent.vp);

    const rest = try page(&store, arena, b, first.next_before, 2);
    try std.testing.expectEqual(@as(usize, 1), rest.entries.len);
    try std.testing.expectEqual(null, rest.next_before);
}

test "a game stored before Custom reads its scale; a Custom game has none" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const a = try users.insert(&store, .{ .username = "A" }, 0);
    const b = try users.insert(&store, .{ .username = "B" }, 0);
    var old = testGame(a, a, b, 1);
    old.settings_json = "{\"scale\":\"standard\",\"minerals_limit\":1500,\"ranked\":true}";
    try games.insertFinished(&store, old);
    var custom = testGame(a, a, b, 2);
    custom.settings_json =
        \\{"limits":{"custom":{"minerals_max":1500,"gas_max":7}},"ranked":true}
    ;
    try games.insertFinished(&store, custom);

    const shown = try page(&store, arena, a, null, 10);
    try std.testing.expectEqual(@as(usize, 2), shown.entries.len);
    try std.testing.expect(shown.entries[0].readable);
    try std.testing.expectEqual(@as(?api.EngagementScale, null), shown.entries[0].scale);
    try std.testing.expect(shown.entries[1].readable);
    try std.testing.expectEqual(@as(?api.EngagementScale, .standard), shown.entries[1].scale);
}

test "a game stored with neither scale nor limits is a placeholder" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const a = try users.insert(&store, .{ .username = "A" }, 0);
    const b = try users.insert(&store, .{ .username = "B" }, 0);
    var bare = testGame(a, a, b, 1);
    bare.settings_json = "{\"ranked\":true}";
    try games.insertFinished(&store, bare);
    const shown = try page(&store, arena, a, null, 10);
    try std.testing.expectEqual(@as(usize, 1), shown.entries.len);
    try std.testing.expect(!shown.entries[0].readable);
    try std.testing.expectEqual(@as(?api.EngagementScale, null), shown.entries[0].scale);
}

test "a game whose stored settings no longer parse is shown as a placeholder" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const a = try users.insert(&store, .{ .username = "A" }, 0);
    const b = try users.insert(&store, .{ .username = "B" }, 0);
    try games.insertFinished(&store, testGame(a, a, b, 1));
    var old = testGame(a, a, b, 2);
    old.settings_json = "{\"scale\":\"removed_scale\"}";
    try games.insertFinished(&store, old);

    const shown = try page(&store, arena, a, null, 10);
    try std.testing.expectEqual(@as(usize, 2), shown.entries.len);
    try std.testing.expectEqual(@as(api.GameId, 2), shown.entries[0].game_id);
    try std.testing.expect(!shown.entries[0].readable);
    try std.testing.expectEqualStrings("B", shown.entries[0].opponent.user.username);
    try std.testing.expect(shown.entries[1].readable);
    const paged = try page(&store, arena, a, null, 1);
    try std.testing.expectEqual(@as(?api.GameId, 2), paged.next_before);
}

test "a game with an unknown faction still counts in the record" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = try users.insert(&store, .{ .username = "A" }, 0);
    const b = try users.insert(&store, .{ .username = "B" }, 0);
    try games.insertFinished(&store, testGame(a, a, b, 1));
    try store.db.exec("UPDATE game_players SET faction = 'removed' WHERE user_id = 1");
    const found = (try profile(&store, arena_state.allocator(), a)).?;
    try std.testing.expectEqual(@as(u32, 1), found.record.games);
    try std.testing.expectEqual(@as(usize, 0), found.by_faction.len);
}

test "the leaderboard ranks by wins, then losses, then id, without deleted users" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const a = try users.insert(&store, .{ .username = "A" }, 0);
    const b = try users.insert(&store, .{ .username = "B" }, 0);
    const c = try users.insert(&store, .{ .username = "C" }, 0);
    const gone = try users.insert(&store, .{ .username = "Gone" }, 0);
    // A, B and C win once; A never loses, B and C lose once each.
    try games.insertFinished(&store, testGame(c, c, gone, 1));
    try games.insertFinished(&store, testGame(b, b, c, 2));
    try games.insertFinished(&store, testGame(a, a, b, 3));
    try games.insertFinished(&store, testGame(gone, gone, c, 4));
    try store.db.exec("UPDATE users SET deleted_at = 9 WHERE username = 'Gone'");

    const board = try leaderboard(&store, arena);
    try std.testing.expectEqual(@as(usize, 3), board.len);
    for (board, [_]api.UserId{ a, b, c }, 1..) |row, id, rank| {
        try std.testing.expectEqual(id, row.user.id);
        try std.testing.expectEqual(@as(u32, @intCast(rank)), row.rank);
    }
}

test "a profile counts at most the newest games_counted_max games" {
    // The warning is expected.
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    const a = try users.insert(&store, .{ .username = "A" }, 0);
    try store.db.exec(std.fmt.comptimePrint(
        \\WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i <= {d})
        \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked,
        \\  created_at, ended_at)
        \\SELECT i, 'finished', '{{}}', x'00', 'test', 0, i, i FROM n;
        \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json, result)
        \\SELECT id, 0, 1, 'terran', '{{}}', 'win' FROM games;
    , .{games_counted_max}));
    const found = (try profile(&store, arena_state.allocator(), a)).?;
    try std.testing.expectEqual(@as(u32, games_counted_max), found.record.games);
}
