//! Requests through the routes to `GET /api/games/:id/export.json`.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Client = @import("../client_test.zig");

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
    // The stored seed, x'0102ff', as hex.
    try std.testing.expectEqualStrings("0102ff", found.seed);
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
    var client = Client.anonymous(app, arena);
    client.address = "2001:db8:1:2::1";
    // A missing game counts too: looking it up takes the store lock.
    for (0..30) |_| {
        try std.testing.expectEqual(404, (try client.get("/api/games/7/export.json")).status);
    }
    // The same /64.
    client.address = "2001:db8:1:2::9";
    const refused = try client.get("/api/games/7/export.json");
    try std.testing.expectEqual(429, refused.status);
    const failure = try refused.json(api.Failure, arena);
    try std.testing.expectEqual(api.FailureCode.rate_limited, failure.code);
    try std.testing.expect(app.rate_limit.allow(.address, client.address, client.now_s));
    client.address = "10.0.0.2";
    try std.testing.expectEqual(404, (try client.get("/api/games/7/export.json")).status);
}
