//! The room against an in-memory store, with the time given. The first test is the replay check
//! CI runs: a stored game goes through the room, and the room rebuilt from its log agrees.

const std = @import("std");
const api = @import("api");
const engine = @import("engine");
const Store = @import("../store/Store.zig");
const games = @import("../store/games.zig");
const game_log = @import("../store/game_log.zig");
const Room = @import("Room.zig");
const replayOf = @import("../games/replay.zig").replayOf;
const Allocator = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const expectError = std.testing.expectError;

const stored_game = @embedFile("replay_seed_41");

const Replay = struct {
    setup: engine.Setup,
    seed: u64,
    rules_version: engine.RulesVersion,
    commands: []const struct { player: engine.PlayerId, command: engine.Command },
    events: []const []const engine.Event,
};

/// Users 1 and 2 at game 1, whose Setup is the stored game's.
pub const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    store: Store,
    replay: Replay,

    pub fn init(fixture: *Fixture, clock_minutes: ?u32) !void {
        fixture.arena = .init(std.testing.allocator);
        errdefer fixture.arena.deinit();
        const arena = fixture.arena.allocator();
        fixture.replay = try std.json.parseFromSliceLeaky(Replay, arena, stored_game, .{});
        fixture.store = try Store.open(std.testing.io, ":memory:");
        errdefer fixture.store.close();
        try fixture.store.db.exec(
            \\INSERT INTO users (id, username, created_at)
            \\VALUES (1, 'Mira', 0), (2, 'Vex', 0), (3, 'Ari', 0)
        );
        try fixture.insertGame(clock_minutes);
    }

    fn insertGame(fixture: *Fixture, clock_minutes: ?u32) !void {
        const arena = fixture.arena.allocator();
        const settings: api.TableSettings = .{
            .limits = .{ .scale = .standard },
            .clock_minutes = clock_minutes,
            .ranked = false,
            .map = .hollowmere_divide,
            .private = false,
        };
        var seed: [32]u8 = @splat(0);
        std.mem.writeInt(u64, seed[0..8], fixture.replay.seed, .little);
        const statement = try fixture.store.db.prepare(
            \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked,
            \\  created_at, setup_json) VALUES (1, 'live', ?1, ?2, ?3, 0, 100, ?4)
        );
        defer statement.deinit();
        try statement.bind(.{
            try std.json.Stringify.valueAlloc(arena, settings, .{}),
            @import("../store/sqlite.zig").Blob{ .bytes = &seed },
            fixture.replay.rules_version.label(),
            try std.json.Stringify.valueAlloc(arena, fixture.replay.setup, .{}),
        });
        _ = try statement.step();
        try fixture.store.db.exec(
            \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json)
            \\VALUES (1, 0, 1, 'terran', '{}'), (1, 1, 2, 'zerg', '{}')
        );
    }

    /// Another game like game 1.
    pub fn copyGame(fixture: *Fixture, game_id: api.GameId) !void {
        const copies = [_][]const u8{
            \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked,
            \\  created_at, setup_json) SELECT ?1, status, settings_json, seed, rules_version,
            \\  ranked, created_at, setup_json FROM games WHERE id = 1
            ,
            \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json)
            \\SELECT ?1, seat, user_id, faction, list_snapshot_json FROM game_players
            \\WHERE game_id = 1
        };
        for (copies) |sql| {
            const statement = try fixture.store.db.prepare(sql);
            defer statement.deinit();
            try statement.bind(.{game_id});
            _ = try statement.step();
        }
    }

    pub fn deinit(fixture: *Fixture) void {
        fixture.store.close();
        fixture.arena.deinit();
    }

    fn load(fixture: *Fixture, now_s: u32) !*Room {
        return Room.load(std.testing.allocator, &fixture.store, 1, now_s);
    }

    fn send(
        fixture: *Fixture,
        room: *Room,
        now_s: u32,
        user_id: api.UserId,
        asked: engine.Command,
    ) !Room.Outcome {
        return room.command(fixture.arena.allocator(), now_s, user_id, asked);
    }

    /// The stored game's command at `index`, sent by its seat's user.
    fn play(fixture: *Fixture, room: *Room, now_s: u32, index: usize) !Room.Outcome {
        const sent = fixture.replay.commands[index];
        return fixture.send(room, now_s, @as(api.UserId, sent.player) + 1, sent.command);
    }

    fn status(fixture: *Fixture) !api.GameStatus {
        const found = try games.loadForRoom(&fixture.store, fixture.arena.allocator(), 1);
        return found.?.status;
    }

    fn exported(fixture: *Fixture) !api.GameExport {
        return (try games.exportFinished(&fixture.store, fixture.arena.allocator(), 1)).?;
    }

    fn rows(fixture: *Fixture) !usize {
        return (try game_log.load(&fixture.store, fixture.arena.allocator(), 1)).len;
    }
};

test "a stored game goes through a room, and its rebuild agrees" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    const room = try fixture.load(100);
    defer room.destroy();
    for (fixture.replay.events, 0..) |events, index| {
        const outcome = try fixture.play(room, 101 + @as(u32, @intCast(index)), index);
        try endReview(room, 101 + @as(u32, @intCast(index)));
        try std.testing.expectEqualStrings(
            try std.json.Stringify.valueAlloc(arena, events, .{}),
            try std.json.Stringify.valueAlloc(arena, outcome.accepted, .{}),
        );
    }
    const rebuilt = try fixture.load(5000);
    defer rebuilt.destroy();
    for ([_]?engine.PlayerId{ 0, 1, null }) |seat| {
        try std.testing.expectEqualStrings(
            try room.hashFor(arena, seat),
            try rebuilt.hashFor(arena, seat),
        );
    }
    try expectEqual(.ended, rebuilt.state.public.stage);
    try expectEqual(.final_score, rebuilt.status(0).result.?.reason);
    try expectEqual(api.GameStatus.finished, try fixture.status());
    const statement = try fixture.store.db.prepare(
        \\SELECT count(*) FROM games g JOIN game_players p ON p.game_id = g.id
        \\WHERE p.vp = ?1 AND p.seat = 0 AND p.result IS NOT NULL AND g.ended_at IS NOT NULL
    );
    defer statement.deinit();
    try statement.bind(.{room.state.public.players[0].victory_points});
    try expect(try statement.step());
    try expectEqual(@as(u32, 1), try statement.columnInt(u32, 0));
    const players = room.state.public.players;
    const winner = room.status(0).result.?.winner;
    const stored = try games.loadForRoom(&fixture.store, arena, 1);
    try expectEqual(winner, stored.?.winner);
    const second = try fixture.store.db.prepare(
        "SELECT vp FROM game_players WHERE game_id = 1 AND seat = 1",
    );
    defer second.deinit();
    try expect(try second.step());
    try expectEqual(players[1].victory_points, try second.columnInt(u32, 0));
}

test "a log whose command is refused does not rebuild" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    try expect(try fixture.play(room, 101, 0) == .accepted);
    try fixture.store.db.exec(
        \\UPDATE game_commands SET command_json = '{"hold":{"unit":1}}'
    );
    try std.testing.expectError(error.RebuildMismatch, fixture.load(102));
}

test "the room refuses strangers and timeout; a rules refusal writes no row" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    const stranger = try fixture.send(room, 101, 3, .concede);
    try expectEqual(.not_seated, stranger.rejected.room);
    const timed_out = try fixture.send(room, 101, 1, .timeout);
    try expectEqual(.not_allowed, timed_out.rejected.room);
    const illegal = try fixture.send(room, 101, 1, .{ .hold = .{ .unit = 1 } });
    try expect(illegal.rejected == .engine);
    try expectEqual(@as(usize, 0), try fixture.rows());
}

test "a concede ends the game with its result" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    try expect(try fixture.send(room, 101, 1, .concede) == .accepted);
    const result = room.status(0).result.?;
    try expectEqual(@as(?engine.PlayerId, 1), result.winner);
    try expectEqual(.concede, result.reason);
    try expectEqual(api.GameStatus.finished, try fixture.status());
    const after = try fixture.send(room, 102, 2, .concede);
    try expectEqual(.result_recorded, after.rejected.room);
}

test "a finished game replays from its first Decision to its final view" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    const room = try fixture.load(100);
    defer room.destroy();
    for (0..5) |index| try expect(try fixture.play(room, 101, index) == .accepted);
    // Still live.
    try expectEqual(null, try replayOf(&fixture.store, arena, 1));
    try expect(try fixture.send(room, 102, 1, .concede) == .accepted);
    // What an older log stored as events is never read.
    try fixture.store.db.exec("UPDATE game_commands SET events_json = 'x'");
    const rebuilt = try fixture.load(103);
    defer rebuilt.destroy();
    try expectEqualStrings(
        try room.hashFor(arena, null),
        try rebuilt.hashFor(arena, null),
    );

    const found = (try replayOf(&fixture.store, arena, 1)).?;
    try expectEqual(try fixture.rows(), found.steps.len);
    try expectEqual(.draft, found.start.stage);
    var view = found.start;
    for (found.steps) |events| {
        for (events) |event| try engine.apply(arena, &view, event);
    }
    try expectEqualStrings(
        try engine.query.hashView(arena, &room.state.public),
        try engine.query.hashView(arena, &view),
    );
}

test "a replay of a log that no longer parses is corrupt" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    try expect(try fixture.send(room, 101, 1, .concede) == .accepted);
    try fixture.store.db.exec(
        "UPDATE game_commands SET command_json = 'x' WHERE user_id IS NOT NULL",
    );
    const arena = fixture.arena.allocator();
    try expectError(error.Corrupt, replayOf(&fixture.store, arena, 1));
}

test "a replay of a log with a refused command is corrupt" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    try expect(try fixture.play(room, 101, 0) == .accepted);
    try expect(try fixture.send(room, 102, 1, .concede) == .accepted);
    try fixture.store.db.exec(
        \\UPDATE game_commands SET command_json = '{"hold":{"unit":1}}' WHERE seq = 1
    );
    const arena = fixture.arena.allocator();
    try expectError(error.Corrupt, replayOf(&fixture.store, arena, 1));
}

test "a Closed Lists replay starts with every Unit shown" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    try fixture.store.db.exec(
        "UPDATE games SET setup_json = json_set(setup_json, '$.roster', 'closed')",
    );
    const room = try fixture.load(100);
    defer room.destroy();
    try expect(try fixture.play(room, 101, 0) == .accepted);
    try expect(try fixture.send(room, 102, 1, .concede) == .accepted);

    const found = (try replayOf(&fixture.store, arena, 1)).?;
    try expectEqual(fixture.replay.setup.units.len, found.start.units.len);
    for (found.start.players) |player| try expectEqual(null, player.reserves_hidden);
}

test "a clock at zero is a loss, and the game is over for good" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    const loser = room.status(100_000).clock.?.running.?;
    try expect(!try room.tick(159_999, 159));
    try expectEqual(.result_recorded, (try fixture.play(room, 160, 0)).rejected.room);
    try expect(try room.tick(160_000, 160));
    try expect(!try room.tick(9_000_000, 9000));
    try expectEqual(api.GameStatus.finished, try fixture.status());
    try expectEqual(.time, room.status(0).result.?.reason);
    try expectEqual(@as(?engine.PlayerId, 1 - loser), room.status(0).result.?.winner);
    try expectEqual(.result_recorded, (try fixture.play(room, 200, 0)).rejected.room);
    try expectEqual(.result_recorded, (try fixture.send(room, 201, 1, .concede)).rejected.room);
    try expectEqual(@as(usize, 1), try fixture.rows());
    try expect((try fixture.exported()).seed != null);
}

test "an abandoned save from before #86 loads closed, and its clock never flags" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    try fixture.store.db.exec(
        \\INSERT INTO game_commands VALUES (1, 1, NULL, 110, '{"save":{"player":0}}', '[]')
    );
    try fixture.store.db.exec("UPDATE games SET status = 'abandoned'");
    const room = try fixture.load(9000);
    defer room.destroy();
    try expect(room.status(9_000_000).closed);
    try expectEqual(null, room.status(9_000_000).result);
    try expectEqual(null, room.status(9_000_000).clock.?.running);
    try expectEqual(.result_recorded, (try fixture.play(room, 9001, 0)).rejected.room);
    try expect(!try room.tick(90_000_000, 90_000));
    try expectEqual(api.GameStatus.abandoned, try fixture.status());
    try expectEqual(@as(usize, 1), try fixture.rows());
}

test "a log that played on after a loss on time still rebuilds, over with that result" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    const sent = fixture.replay.commands[0];
    const first = try fixture.load(100);
    defer first.destroy();
    try expect(try fixture.play(first, 101, 0) == .accepted);
    try fixture.store.db.exec(
        \\INSERT INTO game_commands VALUES
        \\  (1, 2, NULL, 160, '{"flag":{"player":0}}', '[]'),
        \\  (1, 3, NULL, 161, '{"play_on":{"player":0}}', '[]'),
        \\  (1, 4, NULL, 161, '{"play_on":{"player":1}}', '[]'),
        \\  (1, 5, NULL, 162, '{"save_withdraw":{"player":0}}', '[]')
    );
    // A command played on: the other seat concedes long after the clock ran out.
    const conceder: api.UserId = 2 - @as(api.UserId, sent.player);
    const events = try std.json.Stringify.valueAlloc(
        fixture.arena.allocator(),
        (try concedeEvents(&fixture, conceder)),
        .{},
    );
    const insert = try fixture.store.db.prepare(
        "INSERT INTO game_commands VALUES (1, 6, ?1, 500, ?2, ?3)",
    );
    defer insert.deinit();
    try insert.bind(.{ conceder, @as([]const u8, "{\"concede\":{}}"), events });
    _ = try insert.step();
    try fixture.store.db.exec("UPDATE games SET status = 'finished', winner_user_id = 2");

    const room = try fixture.load(1000);
    defer room.destroy();
    try expect(room.isOver());
    try expectEqual(.time, room.status(0).result.?.reason);
    try expectEqual(@as(?engine.PlayerId, 1), room.status(0).result.?.winner);
}

/// What `user_id` conceding after the first command brings, from a game like game 1.
fn concedeEvents(fixture: *Fixture, user_id: api.UserId) ![]const engine.Event {
    try fixture.copyGame(2);
    const other = try Room.load(std.testing.allocator, &fixture.store, 2, 100);
    defer other.destroy();
    try expect(try fixture.play(other, 101, 0) == .accepted);
    const outcome = try fixture.send(other, 102, user_id, .concede);
    const arena = fixture.arena.allocator();
    const json = try std.json.Stringify.valueAlloc(arena, outcome.accepted, .{});
    return std.json.parseFromSliceLeaky([]const engine.Event, arena, json, .{});
}

test "the time a server was stopped is nobody's" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    const player = room.status(0).clock.?.running.?;
    try room.pause(110);
    const rebuilt = try fixture.load(5000);
    defer rebuilt.destroy();
    try expectEqual(@as(usize, 2), try fixture.rows());
    const clock = rebuilt.status(5_000_000).clock.?;
    try expectEqual(@as(u32, 50_000), clock.remaining_ms[player]);
}

test "a clock that ran out while the room was unloaded flags when it loads" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    const first = try fixture.load(100);
    const player = first.status(0).clock.?.running.?;
    first.destroy();
    const early = try fixture.load(130);
    defer early.destroy();
    try expectEqual(null, early.status(130_000).result);
    try expectEqual(@as(u32, 30_000), early.status(130_000).clock.?.remaining_ms[player]);
    try expectEqual(@as(usize, 0), try fixture.rows());
    const late = try fixture.load(200);
    defer late.destroy();
    const result = late.status(200_000).result.?;
    try expectEqual(.time, result.reason);
    try expectEqual(1 - player, result.winner.?);
    try expectEqual(.finished, try fixture.status());
    try expectEqual(@as(usize, 1), try fixture.rows());
    // Dated when the clock hit zero (100 + 60), not when the room loaded.
    const log = try game_log.load(&fixture.store, fixture.arena.allocator(), 1);
    try expectEqual(@as(u32, 160), log[0].ts_s);
    const ended = try fixture.store.db.prepare("SELECT ended_at FROM games WHERE id = 1");
    defer ended.deinit();
    try expect(try ended.step());
    try expectEqual(@as(u32, 160), try ended.columnInt(u32, 0));
    const again = try fixture.load(300);
    defer again.destroy();
    try expectEqual(.time, again.status(300_000).result.?.reason);
    try expectEqual(@as(usize, 1), try fixture.rows());
}

test "a game the database ended takes no more commands" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    try fixture.store.db.exec("UPDATE games SET status = 'finished', winner_user_id = 2");
    const room = try fixture.load(100);
    defer room.destroy();
    try expectEqual(@as(?engine.PlayerId, 1), room.status(0).result.?.winner);
    try expectEqual(.result_recorded, (try fixture.play(room, 101, 0)).rejected.room);
}

test "a full log takes no more commands" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    room.next_seq = games.export_commands_max + 1;
    const outcome = try fixture.send(room, 101, 1, .concede);
    try expectEqual(.game_too_long, outcome.rejected.room);
}

test "a game grown past its memory limit is compacted and goes on" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    const garbage = try room.game_arena.allocator().alloc(u8, 9 * 1024 * 1024);
    @memset(garbage, 0);
    try expect(try fixture.play(room, 101, 0) == .accepted);
    try expect(room.game_arena.queryCapacity() < garbage.len);
    try expect(try fixture.play(room, 102, 1) == .accepted);
}

test "a room whose append failed takes nothing more" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    // The room's next `seq` is taken, so its append fails.
    try fixture.store.db.exec(
        \\INSERT INTO game_commands (game_id, seq, user_id, ts, command_json, events_json)
        \\VALUES (1, 1, NULL, 100, '"clock_pause"', '[]')
    );
    try std.testing.expectError(error.Constraint, fixture.play(room, 101, 0));
    try fixture.store.db.exec("DELETE FROM game_commands");
    try expectEqual(.unavailable, (try fixture.play(room, 102, 0)).rejected.room);
    try expectEqual(.unavailable, (try room.reviewOk(102, 1)).?.room);
    try expect(!try room.tick(900_000, 900));
    try room.pause(103);
    try expectEqual(@as(usize, 0), try fixture.rows());
}

test "a stored room entry for a seat that does not exist is corrupt" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    try fixture.store.db.exec(
        \\INSERT INTO game_commands (game_id, seq, user_id, ts, command_json, events_json)
        \\VALUES (1, 1, NULL, 100, '{"flag":{"player":2}}', '[]')
    );
    try std.testing.expectError(error.Corrupt, fixture.load(101));
}

test "the end of a log is kept for the flag" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    room.next_seq = games.export_commands_max - 1;
    try room.pause(101);
    try expectEqual(@as(usize, 0), try fixture.rows());
    room.next_seq = games.export_commands_max;
    try expectEqual(.game_too_long, (try fixture.play(room, 101, 0)).rejected.room);
    try expect(try room.tick(160_000, 160));
    try expectEqual(games.export_commands_max + 1, room.next_seq);
}

/// Both players press OK, if the score review is open.
fn endReview(room: *Room, now_s: u32) !void {
    if (room.status(0).review == null) return;
    try expectEqual(null, try room.reviewOk(now_s, 1));
    try expectEqual(null, try room.reviewOk(now_s, 2));
}

/// The stored game up to the command that ends Round 1: when it was sent, and the next one's
/// index.
fn playToReview(fixture: *Fixture, room: *Room) !struct { at_s: u32, next: usize } {
    for (0..fixture.replay.commands.len) |index| {
        const at_s = 101 + @as(u32, @intCast(index));
        try expect(try fixture.play(room, at_s, index) == .accepted);
        if (room.status(0).review != null) return .{ .at_s = at_s, .next = index + 1 };
    }
    return error.NoRoundEnded;
}

test "the score review waits for both OKs and charges no clock" {
    var fixture: Fixture = undefined;
    try fixture.init(10);
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    const room = try fixture.load(100);
    defer room.destroy();
    const reached = try playToReview(&fixture, room);
    const at_s = reached.at_s;
    const before = room.status(seconds(at_s)).clock.?;
    try expectEqual(null, before.running);
    const early = try fixture.play(room, at_s + 5, reached.next);
    try expectEqual(.score_review, early.rejected.room);
    try expectEqual(.not_seated, (try room.reviewOk(at_s + 6, 3)).?.room);
    try expectEqual(null, try room.reviewOk(at_s + 6, 1));
    const rows = room.next_seq;
    try expectEqual(null, try room.reviewOk(at_s + 7, 1));
    try expectEqual(rows, room.next_seq);
    try expectEqual([2]bool{ true, false }, room.status(seconds(at_s + 7)).review.?.ok);

    const half = try fixture.load(at_s + 7);
    defer half.destroy();
    try expectEqual(room.status(seconds(at_s + 7)).review, half.status(seconds(at_s + 7)).review);

    try expectEqual(null, try room.reviewOk(at_s + 20, 2));
    const after = room.status(seconds(at_s + 20));
    try expectEqual(null, after.review);
    try expect(after.clock.?.running != null);
    try expectEqual(before.remaining_ms, after.clock.?.remaining_ms);
    const rebuilt = try fixture.load(at_s + 20);
    defer rebuilt.destroy();
    try expectEqual(null, rebuilt.status(0).review);
    try expectEqualStrings(try room.hashFor(arena, 0), try rebuilt.hashFor(arena, 0));
}

test "the score review ends by itself after 30 s" {
    var fixture: Fixture = undefined;
    try fixture.init(10);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    const reached = try playToReview(&fixture, room);
    const at_s = reached.at_s;
    try expectEqual(29_000, room.status(seconds(at_s + 1)).review.?.remaining_ms);
    try expect(!try room.tick(seconds(at_s + 29), at_s + 29));
    try expect(try room.tick(seconds(at_s + 31), at_s + 31));
    try expectEqual(null, room.status(seconds(at_s + 31)).review);
    const log = try game_log.load(&fixture.store, fixture.arena.allocator(), 1);
    try expectEqualStrings("{\"review_end\":{}}", log[log.len - 1].command_json);
    try expectEqual(at_s + 30, log[log.len - 1].ts_s);
    try expect(try fixture.play(room, at_s + 31, reached.next) == .accepted);
}

test "a server stopped during the score review charges no one" {
    var fixture: Fixture = undefined;
    try fixture.init(10);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    const at_s = (try playToReview(&fixture, room)).at_s;
    const before = room.status(seconds(at_s)).clock.?.remaining_ms;
    try room.pause(at_s + 5);
    const rebuilt = try fixture.load(at_s + 500);
    defer rebuilt.destroy();
    const after = rebuilt.status(seconds(at_s + 500));
    try expectEqual(null, after.review);
    try expectEqual(before, after.clock.?.remaining_ms);
}

test "a concede during the score review closes it" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    const at_s = (try playToReview(&fixture, room)).at_s;
    try expect(try fixture.send(room, at_s + 1, 1, .concede) == .accepted);
    try expectEqual(null, room.status(0).review);
    const rows = room.next_seq;
    try expectEqual(null, try room.reviewOk(at_s + 2, 2));
    try expectEqual(rows, room.next_seq);
}

fn seconds(at_s: u32) i64 {
    return @as(i64, at_s) * std.time.ms_per_s;
}

/// A child of game 1 as resumed before #86: same seed and Setup, its log continuing.
fn resumedChild(fixture: *Fixture, players: [2]api.UserId) !api.GameId {
    try fixture.store.db.exec(
        \\INSERT INTO games (id, status, settings_json, seed, rules_version, ranked,
        \\  created_at, setup_json, parent_game_id, parent_seq)
        \\SELECT 2, 'live', settings_json, seed, rules_version, 0, 5000, setup_json, id,
        \\  (SELECT max(seq) FROM game_commands WHERE game_id = 1) FROM games WHERE id = 1
    );
    const statement = try fixture.store.db.prepare(
        \\INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json)
        \\SELECT 2, seat, iif(seat = 0, ?1, ?2), faction, list_snapshot_json
        \\FROM game_players WHERE game_id = 1
    );
    defer statement.deinit();
    try statement.bind(.{ players[0], players[1] });
    _ = try statement.step();
    return 2;
}

/// The stored game's command at `index`, sent by whoever holds its seat in `room`.
fn playSeat(fixture: *Fixture, room: *Room, now_s: u32, index: usize) !Room.Outcome {
    const sent = fixture.replay.commands[index];
    return fixture.send(room, now_s, room.players[sent.player], sent.command);
}

test "a game resumed before #86 rebuilds from its lineage and goes on" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    const parent = try fixture.load(100);
    defer parent.destroy();
    for (0..5) |index| try expect(try fixture.play(parent, 101, index) == .accepted);
    try fixture.store.db.exec("UPDATE games SET status = 'abandoned'");
    const child_id = try resumedChild(&fixture, .{ 3, 2 });

    const child = try Room.load(std.testing.allocator, &fixture.store, child_id, 5001);
    defer child.destroy();
    try expectEqualStrings(try parent.hashFor(arena, 0), try child.hashFor(arena, 0));
    try expect(!child.isOver());
    try expectEqual(@as(?engine.PlayerId, null), child.seatOf(1));
    try expect(try playSeat(&fixture, child, 5002, 5) == .accepted);
}

test "a resumed game exports every row of its lineage, and no seed" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    const parent = try fixture.load(100);
    defer parent.destroy();
    try expect(try fixture.play(parent, 101, 0) == .accepted);
    const child_id = try resumedChild(&fixture, .{ 3, 2 });
    const child = try Room.load(std.testing.allocator, &fixture.store, child_id, 5001);
    defer child.destroy();
    try expect(try fixture.send(child, 5002, 3, .concede) == .accepted);

    const exported = (try games.exportFinished(&fixture.store, arena, child_id)).?;
    try expectEqual(null, exported.seed);
    try expectEqual(@as(usize, 2), exported.commands.len);
    // Rows of the game resumed from name who holds that seat now.
    const first: api.UserId = if (fixture.replay.commands[0].player == 0) 3 else 2;
    try expectEqual(@as(?api.UserId, first), exported.commands[0].user_id);
    for (exported.commands, 1..) |row, seq| try expectEqual(@as(u32, @intCast(seq)), row.seq);
}

test "a resumed game replays its lineage, each seat by its new holder" {
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    const parent = try fixture.load(100);
    defer parent.destroy();
    for (0..5) |index| try expect(try fixture.play(parent, 101, index) == .accepted);
    try fixture.store.db.exec("UPDATE games SET status = 'abandoned'");
    // User 3 takes the seat user 1 held.
    const child_id = try resumedChild(&fixture, .{ 3, 2 });
    const child = try Room.load(std.testing.allocator, &fixture.store, child_id, 5001);
    defer child.destroy();
    try expect(try playSeat(&fixture, child, 5002, 5) == .accepted);
    try expect(try fixture.send(child, 5003, 3, .concede) == .accepted);

    const found = (try replayOf(&fixture.store, arena, child_id)).?;
    try expectEqual(@as(usize, 7), found.steps.len);
    var view = found.start;
    for (found.steps) |events| {
        for (events) |event| try engine.apply(arena, &view, event);
    }
    try expectEqualStrings(
        try engine.query.hashView(arena, &child.state.public),
        try engine.query.hashView(arena, &view),
    );
}
