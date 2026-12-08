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

test "a finished game exports with its commands, and never its seed" {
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
    try std.testing.expect(std.mem.find(u8, answer.body, "seed") == null);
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

test "a live, a setup and a missing game are all a 404" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = try App.createForTest();
    defer app.destroyForTest();
    var mira = try Client.signUp(app, arena, "Mira");
    _ = try Client.signUp(app, arena, "Vex");
    try insertGame(app, "live", "8");
    try insertGame(app, "setup", "9");
    // Even a player of the game: Closed Lists hide a running game's export.
    try std.testing.expectEqual(404, (try mira.get("/api/games/8/export.json")).status);
    try std.testing.expectEqual(404, (try mira.get("/api/games/9/export.json")).status);
    try std.testing.expectEqual(404, (try mira.get("/api/games/99/export.json")).status);
    try std.testing.expectEqual(404, (try mira.get("/api/games/abc/export.json")).status);
}
