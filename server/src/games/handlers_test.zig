//! Requests through the routes to `GET /api/games/:id/export.json`.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Client = @import("../client_test.zig");
const history = @import("../store/history.zig");
const retention = @import("../store/retention.zig");

fn insertGame(app: *App, comptime status: []const u8, comptime id: []const u8) !void {
    try app.store.db.exec(
        "INSERT INTO games (id, status, settings_json, seed, rules_version, ranked, created_at) " ++
            "VALUES (" ++ id ++ ", '" ++ status ++ "', '{}', x'0102ff', 'r1', 1, 5)",
    );
    try app.store.db.exec(
        "INSERT INTO game_players (game_id, seat, user_id, faction, list_snapshot_json) " ++
            "VALUES (" ++ id ++ ", 0, 1, 'terran', '{}'), (" ++ id ++ ", 1, 2, 'zerg', '{}')",
    );
}

test "a finished game exports with its commands and its seed" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    var mira = try Client.signUp(app, arena, "Mira");
    _ = try Client.signUp(app, arena, "Vex");
    try insertGame(app, "finished", "7");
    try app.store.db.exec(
        \\INSERT INTO game_commands VALUES (7, 1, 1, 8, '{"a":1}', '[1]')
    );

    const answer = try mira.get("/api/games/7/export.json");
    try std.testing.expectEqual(200, answer.status);
    const found = try answer.json(api.GameExport, arena);
    try std.testing.expectEqual(api.GameStatus.finished, found.status);
    try std.testing.expectEqual(2, found.players.len);
    try std.testing.expectEqual(1, found.commands.len);
    try std.testing.expectEqual(null, found.setup_json);
    // The stored seed, x'0102ff', as hex.
    try std.testing.expectEqualStrings("0102ff", found.seed.?);
}

test "anyone may export a finished game, signed in or not" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    _ = try Client.signUp(app, arena, "Mira");
    _ = try Client.signUp(app, arena, "Vex");
    try insertGame(app, "finished", "7");
    var stranger = Client.anonymous(app, arena);
    try std.testing.expectEqual(200, (try stranger.get("/api/games/7/export.json")).status);
}

test "every unfinished game and a missing game are a 404, without the seed" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    var mira = try Client.signUp(app, arena, "Mira");
    _ = try Client.signUp(app, arena, "Vex");
    try insertGame(app, "live", "8");
    try insertGame(app, "setup", "9");
    try insertGame(app, "abandoned", "10");
    try insertGame(app, "saved", "11");
    // Even a player of the game: Closed Lists hide a running game's export.
    inline for (.{ "8", "9", "10", "11" }) |id| {
        const answer = try mira.get("/api/games/" ++ id ++ "/export.json");
        try std.testing.expectEqual(404, answer.status);
        try std.testing.expect(std.mem.find(u8, answer.body, "0102ff") == null);
    }
    try std.testing.expectEqual(404, (try mira.get("/api/games/99/export.json")).status);
    try std.testing.expectEqual(404, (try mira.get("/api/games/abc/export.json")).status);
}

test "an address that exports too often gets a 429; others and its sign-ins do not" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    _ = try Client.signUp(app, arena, "Mira");
    _ = try Client.signUp(app, arena, "Vex");
    try insertGame(app, "finished", "7");
    var client = Client.anonymous(app, arena);
    client.address = "2001:db8:1:2::1";
    for (0..30) |_| {
        try std.testing.expectEqual(200, (try client.get("/api/games/7/export.json")).status);
    }
    // The same /64.
    client.address = "2001:db8:1:2::9";
    const refused = try client.get("/api/games/7/export.json");
    try std.testing.expectEqual(429, refused.status);
    // A replay reads as much, so it spends the same allowance.
    try std.testing.expectEqual(429, (try client.get("/api/games/7/replay")).status);
    const failure = try refused.json(api.Failure, arena);
    try std.testing.expectEqual(api.FailureCode.rate_limited, failure.code);
    try std.testing.expect(app.rate_limit.allow(.address, client.address, client.now_s));
    client.address = "10.0.0.2";
    try std.testing.expectEqual(200, (try client.get("/api/games/7/export.json")).status);
}

test "a 404 spends none of the export allowance" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    var mira = try Client.signUp(app, arena, "Mira");
    _ = try Client.signUp(app, arena, "Vex");
    try insertGame(app, "live", "8");
    // A missing game, an unfinished one and a bad id; by export and by replay.
    for (0..20) |_| {
        try std.testing.expectEqual(404, (try mira.get("/api/games/7/export.json")).status);
        try std.testing.expectEqual(404, (try mira.get("/api/games/8/replay")).status);
        try std.testing.expectEqual(404, (try mira.get("/api/games/abc/export.json")).status);
    }
    try insertGame(app, "finished", "9");
    for (0..30) |_| {
        try std.testing.expectEqual(200, (try mira.get("/api/games/9/export.json")).status);
    }
    try std.testing.expectEqual(429, (try mira.get("/api/games/9/export.json")).status);
}

test "a flood of 404s from many addresses evicts no other window" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    // Quiet: filling the table is expected to warn once.
    app.rate_limit.eviction_reported = true;
    var buffer: [24]u8 = undefined;
    // Every slot holds a live window; the first is used up.
    for (0..10) |_| try std.testing.expect(app.rate_limit.allow(.login, "10.9.9.9", 1));
    for (1..4096) |index| {
        const name = try std.fmt.bufPrint(&buffer, "10.1.{d}.{d}", .{ index / 256, index % 256 });
        try std.testing.expect(app.rate_limit.allow(.login, name, 1));
    }
    var client = Client.anonymous(app, arena);
    for (0..50) |index| {
        client.address = try std.fmt.bufPrint(&buffer, "10.2.0.{d}", .{index});
        try std.testing.expectEqual(404, (try client.get("/api/games/7/export.json")).status);
    }
    try std.testing.expect(!app.rate_limit.allow(.login, "10.9.9.9", client.now_s));
}

test "a purged game keeps its score, and has no export, replay or room" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    var mira = try Client.signUp(app, arena, "Mira");
    _ = try Client.signUp(app, arena, "Vex");
    try insertGame(app, "finished", "7");
    try app.store.db.exec(
        \\UPDATE games SET settings_json = '{"limits":{"scale":"standard"},"clock_minutes":90,
        \\  "ranked":true,"map":"hollowmere_divide","private":false}';
        \\UPDATE game_players SET vp = 4 + seat, result = iif(seat = 0, 'loss', 'win')
    );
    const kept = try (try mira.get("/api/games/7")).json(api.GameInfo, arena);
    try std.testing.expectEqual(null, kept.summary);
    try std.testing.expectEqual(1, try retention.purgeReplays(&app.store, mira.now_s +| 1 << 30));

    const found = try (try mira.get("/api/games/7")).json(api.GameInfo, arena);
    try std.testing.expectEqual(4, found.summary.?[0].vp);
    try std.testing.expectEqual(@as(?api.GameResult, .win), found.summary.?[1].result);
    try std.testing.expectEqual(404, (try mira.get("/api/games/7/export.json")).status);
    try std.testing.expectEqual(404, (try mira.get("/api/games/7/replay")).status);
    const page = try history.page(&app.store, arena, 1, null, 10);
    try std.testing.expect(page.entries[0].replay_purged);
    try std.testing.expectEqual(4, page.entries[0].me.vp);
    try std.testing.expectError(error.ReplayPurged, app.rooms.ensure(&app.sockets, 7, 1));
}

test "a replay needs a sign-in and a finished game" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    var mira = try Client.signUp(app, arena, "Mira");
    _ = try Client.signUp(app, arena, "Vex");
    try insertGame(app, "live", "7");
    var nobody = Client.anonymous(app, arena);
    try std.testing.expectEqual(401, (try nobody.get("/api/games/7/replay")).status);
    try std.testing.expectEqual(404, (try mira.get("/api/games/7/replay")).status);
}

test "a signed-in user reads a game and finds their own live one" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    var mira = try Client.signUp(app, arena, "Mira");
    var vex = try Client.signUp(app, arena, "Vex");
    var ari = try Client.signUp(app, arena, "Ari");
    const settings =
        \\'{"limits":{"scale":"standard"},"clock_minutes":90,"ranked":true,
        \\"map":"hollowmere_divide","private":false}'
    ;
    try insertGame(app, "live", "7");
    try insertGame(app, "live", "8");
    try insertGame(app, "finished", "9");
    try app.store.db.exec("UPDATE games SET settings_json = " ++ settings);

    const answer = try vex.get("/api/games/7");
    try std.testing.expectEqual(200, answer.status);
    const found = try answer.json(api.GameInfo, arena);
    try std.testing.expectEqualStrings("game:7", found.channel);
    try std.testing.expectEqual(@as(?u8, 1), found.seat);
    try std.testing.expectEqual(@as(?u32, 90), found.clock_minutes);
    try std.testing.expectEqualStrings("Mira", found.players[0].user.username);
    try std.testing.expectEqual(api.Faction.zerg, found.players[1].faction);
    const watched = try (try ari.get("/api/games/7")).json(api.GameInfo, arena);
    try std.testing.expectEqual(null, watched.seat);

    const own = try (try mira.get("/api/me/game")).json(api.ActiveGame, arena);
    try std.testing.expectEqual(@as(?api.GameId, 8), own.game_id);
    const none = try (try ari.get("/api/me/game")).json(api.ActiveGame, arena);
    try std.testing.expectEqual(null, none.game_id);

    try std.testing.expectEqual(404, (try mira.get("/api/games/99")).status);
    var nobody = Client.anonymous(app, arena);
    try std.testing.expectEqual(401, (try nobody.get("/api/games/7")).status);
    try std.testing.expectEqual(401, (try nobody.get("/api/me/game")).status);
}
