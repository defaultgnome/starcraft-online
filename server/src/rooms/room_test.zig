//! The room against an in-memory store, with the time given. The first test is the replay check
//! CI runs: a stored game goes through the room, and the room rebuilt from its log agrees.

const std = @import("std");
const api = @import("api");
const engine = @import("engine");
const Store = @import("../store/Store.zig");
const games = @import("../store/games.zig");
const game_log = @import("../store/game_log.zig");
const Room = @import("Room.zig");
const Allocator = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const stored_game = @embedFile("replay_seed_14");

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

test "a log whose events are not what its commands give does not rebuild" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var fixture: Fixture = undefined;
    try fixture.init(null);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    try expect(try fixture.play(room, 101, 0) == .accepted);
    try fixture.store.db.exec("UPDATE game_commands SET events_json = '[]'");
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

test "a clock at zero is a loss; both may play on untimed and the result stays" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    const loser = room.status(100_000).clock.?.running.?;
    try expect(!try room.tick(159_999, 159));
    try expectEqual(.result_recorded, (try fixture.play(room, 160, 0)).rejected.room);
    try expect(try room.tick(160_000, 160));
    try expect(!try room.tick(161_000, 161));
    try expectEqual(api.GameStatus.finished, try fixture.status());
    try expectEqual(.time, room.status(0).result.?.reason);
    try expectEqual(@as(?engine.PlayerId, 1 - loser), room.status(0).result.?.winner);
    try expectEqual(.result_recorded, (try fixture.play(room, 200, 0)).rejected.room);
    try expectEqual(null, (try fixture.exported()).seed);

    try expectEqual(null, try room.playOn(200, 1));
    try expectEqual(null, try room.playOn(200, 1));
    try expectEqual(api.GameStatus.finished, try fixture.status());
    try expectEqual(null, try room.playOn(201, 2));
    try expectEqual(api.GameStatus.live, try fixture.status());
    try expectEqual(null, room.status(0).clock);
    try expect(try fixture.play(room, 900, 0) == .accepted);
    try expect(!try room.tick(9_000_000, 9000));

    const rebuilt = try fixture.load(1000);
    defer rebuilt.destroy();
    try expect(rebuilt.status(0).untimed);
    try expectEqual(.time, rebuilt.status(0).result.?.reason);
    try expect(!rebuilt.status(0).closed);

    // Ended outside the log (an account deleted, a guest expired) while playing on.
    try fixture.store.db.exec("UPDATE games SET status = 'finished'");
    const closed = try fixture.load(1000);
    defer closed.destroy();
    try expect(closed.status(0).closed);
    try expect(closed.status(0).untimed);
    try fixture.store.db.exec("UPDATE games SET status = 'live'");

    // Conceding in play-on finishes the game and leaves the result.
    const conceder: api.UserId = @as(api.UserId, 1 - loser) + 1;
    try expect(try fixture.send(rebuilt, 1001, conceder, .concede) == .accepted);
    try expectEqual(api.GameStatus.finished, try fixture.status());
    try expectEqual(.time, rebuilt.status(0).result.?.reason);
    try expect((try fixture.exported()).seed != null);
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

test "a game the database ended takes no more commands" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    try fixture.store.db.exec("UPDATE games SET status = 'finished', winner_user_id = 2");
    const room = try fixture.load(100);
    defer room.destroy();
    try expectEqual(@as(?engine.PlayerId, 1), room.status(0).result.?.winner);
    try expectEqual(.result_recorded, (try fixture.play(room, 101, 0)).rejected.room);
    try expectEqual(.not_allowed, (try room.playOn(101, 1)).?.room);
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
    try expectEqual(.unavailable, (try room.playOn(102, 1)).?.room);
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

test "the end of a log is kept for the flag and the play-ons" {
    var fixture: Fixture = undefined;
    try fixture.init(1);
    defer fixture.deinit();
    const room = try fixture.load(100);
    defer room.destroy();
    room.next_seq = games.export_commands_max - 3;
    try room.pause(101);
    try expectEqual(@as(usize, 0), try fixture.rows());
    room.next_seq = games.export_commands_max - 2;
    try expectEqual(.game_too_long, (try fixture.play(room, 101, 0)).rejected.room);
    try expect(try room.tick(160_000, 160));
    try expectEqual(null, try room.playOn(161, 1));
    try expectEqual(null, try room.playOn(161, 2));
    try expectEqual(games.export_commands_max + 1, room.next_seq);
}
