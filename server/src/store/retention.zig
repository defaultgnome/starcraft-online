//! Replay retention: a week after a game ends its command log is deleted (ADR-0032). The game,
//! its Setup, seed, lists and score stay.

const std = @import("std");
const sqlite = @import("sqlite.zig");
const Store = @import("Store.zig");
const log = std.log.scoped(.retention);

/// How long a finished or abandoned game's replay is kept, s.
pub const replay_age_s_max = 7 * 24 * 60 * 60;

/// Marks and deletes in one transaction; returns the games newly marked. A game ends at the
/// later of `ended_at` and its last command (an abandoned game may have no `ended_at`). Games
/// resumed from one another go together, and only once every one of them is over and old: a
/// resumed game rebuilds from its parents' rows.
// ponytail: one statement over every game under the store lock; keep a list of unpurged ended
// games (partial index) if the hourly run ever shows.
pub fn purgeReplays(store: *Store, now_s: u32) sqlite.Error!u32 {
    store.lock();
    defer store.unlock();
    try store.db.begin();
    errdefer store.db.rollback();
    const purged = try markExpired(store.db, now_s);
    try store.db.exec(
        \\DELETE FROM game_commands
        \\WHERE game_id IN (SELECT id FROM games WHERE replay_purged_at IS NOT NULL)
    );
    try store.db.commit();
    if (purged > 0) log.info("deleted the replays of {d} games", .{purged});
    return purged;
}

fn markExpired(db: sqlite.Db, now_s: u32) sqlite.Error!u32 {
    const statement = try db.prepare(
        \\WITH RECURSIVE family(id, root) AS (
        \\  SELECT id, id FROM games WHERE parent_game_id IS NULL
        \\  UNION ALL
        \\  SELECT g.id, f.root FROM games g JOIN family f ON g.parent_game_id = f.id
        \\), kept(root) AS (
        \\  SELECT f.root FROM family f JOIN games g ON g.id = f.id
        \\  WHERE g.replay_purged_at IS NULL AND (g.status NOT IN ('finished', 'abandoned')
        \\    OR max(g.created_at, coalesce(g.ended_at, 0),
        \\      coalesce((SELECT max(ts) FROM game_commands c WHERE c.game_id = g.id), 0)) > ?2)
        \\)
        \\UPDATE games SET replay_purged_at = ?1
        \\WHERE replay_purged_at IS NULL
        \\  AND id IN (SELECT id FROM family WHERE root NOT IN (SELECT root FROM kept))
        \\RETURNING id
    );
    defer statement.deinit();
    try statement.bind(.{ now_s, now_s -| replay_age_s_max });
    var purged: u32 = 0;
    while (try statement.step()) purged += 1;
    return purged;
}

const test_now_s = 10 * replay_age_s_max;
/// The newest end that is purged at `test_now_s`.
const old_s = test_now_s - replay_age_s_max;

const TestGame = struct {
    id: u32,
    status: []const u8 = "finished",
    ended_at_s: ?u32 = old_s,
    parent: ?u32 = null,
    command_ts_s: u32 = 1,
};

/// A game with one command.
fn testGame(store: *Store, game: TestGame) !void {
    const statement = try store.db.prepare(
        \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked, created_at,
        \\  ended_at, parent_game_id)
        \\VALUES (?1, ?2, '{}', x'00', 'r1', 0, 0, ?3, ?4)
    );
    defer statement.deinit();
    try statement.bind(.{ game.id, game.status, game.ended_at_s, game.parent });
    _ = try statement.step();
    const command = try store.db.prepare(
        "INSERT INTO game_commands VALUES (?1, 1, NULL, ?2, '{}', '[]')",
    );
    defer command.deinit();
    try command.bind(.{ game.id, game.command_ts_s });
    _ = try command.step();
}

/// The ids that still have commands, as "1,2".
fn expectLogs(store: *Store, expected: []const u8) !void {
    const statement = try store.db.prepare(
        "SELECT group_concat(game_id) FROM (SELECT game_id FROM game_commands ORDER BY game_id)",
    );
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings(expected, try statement.columnText(arena.allocator(), 0));
}

test "a replay goes a week after the game ended, not a second sooner" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try testGame(&store, .{ .id = 1 });
    try testGame(&store, .{ .id = 2, .ended_at_s = old_s + 1 });
    try std.testing.expectEqual(1, try purgeReplays(&store, test_now_s));
    try expectLogs(&store, "2");
    // Again: nothing new. A second later the other is due.
    try std.testing.expectEqual(0, try purgeReplays(&store, test_now_s));
    try std.testing.expectEqual(1, try purgeReplays(&store, test_now_s + 1));
    try expectLogs(&store, "");
}

test "a running game keeps its log however old; an abandoned one counts from its last command" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try testGame(&store, .{ .id = 1, .status = "live", .ended_at_s = null });
    try testGame(&store, .{ .id = 2, .status = "setup", .ended_at_s = null });
    try testGame(&store, .{ .id = 3, .status = "abandoned", .ended_at_s = null });
    try testGame(&store, .{
        .id = 4,
        .status = "abandoned",
        .ended_at_s = null,
        .command_ts_s = old_s + 1,
    });
    // Ended long ago by the column, but played on since.
    try testGame(&store, .{ .id = 5, .command_ts_s = old_s + 1 });
    try std.testing.expectEqual(1, try purgeReplays(&store, test_now_s));
    try expectLogs(&store, "1,2,4,5");
}

test "resumed games keep every log until all of them are due" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    // An old parent of a live game, through a middle one.
    try testGame(&store, .{ .id = 1, .status = "abandoned" });
    try testGame(&store, .{ .id = 2, .status = "abandoned", .parent = 1 });
    try testGame(&store, .{ .id = 3, .status = "live", .ended_at_s = null, .parent = 2 });
    // An old child of a recent parent, and an old sibling of that child.
    try testGame(&store, .{ .id = 4, .ended_at_s = old_s + 1 });
    try testGame(&store, .{ .id = 5, .parent = 4 });
    try testGame(&store, .{ .id = 6, .parent = 4 });
    // All due.
    try testGame(&store, .{ .id = 7 });
    try testGame(&store, .{ .id = 8, .parent = 7 });
    try std.testing.expectEqual(2, try purgeReplays(&store, test_now_s));
    try expectLogs(&store, "1,2,3,4,5,6");
}

test "the score and the game stay" {
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    try testGame(&store, .{ .id = 1 });
    try store.db.exec(
        \\INSERT INTO users (id, username, created_at) VALUES (1, 'Mira', 0);
        \\INSERT INTO game_players VALUES (1, 0, 1, 'terran', '{"a":1}', 7, 'win')
    );
    _ = try purgeReplays(&store, test_now_s);
    const statement = try store.db.prepare(
        \\SELECT count(*) FROM games g JOIN game_players p ON p.game_id = g.id
        \\WHERE p.vp = 7 AND p.result = 'win' AND p.list_snapshot_json = '{"a":1}'
        \\  AND g.seed = x'00'
    );
    defer statement.deinit();
    try std.testing.expect(try statement.step());
    try std.testing.expectEqual(1, try statement.columnInt(u32, 0));
}
