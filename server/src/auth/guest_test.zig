//! Requests through the routes as a guest: signing in, playing, what is refused and how it ends.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Client = @import("../client_test.zig");
const http = @import("../http.zig");
const account = @import("account.zig");
const users = @import("../store/users.zig");
const games = @import("../store/games.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const day_s = 24 * 60 * 60;

const phalanx: api.ListInput = .{
    .name = "Daelaam Phalanx",
    .faction = .protoss,
    .limits = .{ .scale = .standard },
    .mission_cards = &.{ .supply_drop, .frontlines },
    .deployment_cards = &.{ .typhoon, .gauntlet },
    .faction_card = .khalai,
    .tactical_cards = &.{ .gateway, .nexus },
    .units = &.{
        .{ .profile = .zealot, .models = 3 },
        .{ .profile = .stalker, .models = 2 },
    },
};

const table_request: api.TableCreate = .{ .name = "Ashfall", .settings = .{
    .limits = .{ .scale = .standard },
    .clock_minutes = null,
    .ranked = false,
    .map = .hollowmere_divide,
    .private = false,
} };

const Server = struct {
    app: *App,
    arena: std.heap.ArenaAllocator,

    fn init() !Server {
        return .{ .app = try App.createForTest(), .arena = .init(std.testing.allocator) };
    }

    fn deinit(server: *Server) void {
        server.arena.deinit();
        server.app.destroyForTest();
    }

    fn guest(server: *Server) !Client {
        return Client.guest(server.app, server.arena.allocator());
    }

    fn row(server: *Server, user_id: api.UserId) !users.UserRow {
        const arena = server.arena.allocator();
        return (try users.findById(&server.app.store, arena, user_id)).?;
    }

    fn deletedCount(server: *Server, ids: []const api.UserId) !u32 {
        var count: u32 = 0;
        for (ids) |id| count += @intFromBool((try server.row(id)).deleted_at_s != null);
        return count;
    }

    /// Saves a list, takes `table_path`'s seat with it and says ready.
    fn ready(server: *Server, client: *Client, table_path: []const u8) !void {
        const arena = server.arena.allocator();
        const saved = try client.post("/api/lists", phalanx);
        try expectEqual(201, saved.status);
        const list_id = (try saved.json(api.ArmyList, arena)).id;
        const seat = try std.fmt.allocPrint(arena, "{s}/seat", .{table_path});
        for ([_]bool{ false, true }) |is_ready| {
            const update: api.SeatUpdate = .{ .list_id = list_id, .ready = is_ready };
            try expectEqual(200, (try client.put(seat, update)).status);
        }
    }

    /// Both players seated and ready, and the game started.
    fn play(server: *Server, host: *Client, joiner: *Client) !api.GameId {
        const arena = server.arena.allocator();
        const created = try host.post("/api/tables", table_request);
        try expectEqual(201, created.status);
        const table = try created.json(api.Table, arena);
        const path = try std.fmt.allocPrint(arena, "/api/tables/{d}", .{table.id});
        const join = try std.fmt.allocPrint(arena, "{s}/join", .{path});
        const joined = try joiner.post(join, api.TableJoin{ .invite_code = null });
        try expectEqual(200, joined.status);
        try server.ready(host, path);
        try server.ready(joiner, path);
        const start = try std.fmt.allocPrint(arena, "{s}/start", .{path});
        try expectEqual(200, (try host.post(start, .{})).status);
        const active = try host.get("/api/me/game");
        return (try active.json(api.ActiveGame, arena)).game_id.?;
    }
};

test "a guest signs in with a name and a browser-session cookie" {
    var server = try Server.init();
    defer server.deinit();
    var fake = http.Fake.init(.POST, "/api/auth/guest");
    defer fake.deinit();
    fake.json(.{});
    fake.from("10.0.0.1");
    const reply = try fake.send(server.app, 100);
    try expectEqual(201, reply.status);
    const cookie = reply.header("Set-Cookie").?;
    try expect(std.mem.startsWith(u8, cookie, App.session_cookie));
    try expect(std.mem.find(u8, cookie, "Max-Age") == null);
    const me = try reply.json(api.Me, fake.arena());
    try expect(me.guest);
    try expect(account.isGuestName(me.username));
    try expect(!me.has_password);
    try expectEqual(null, me.email);
}

test "a signed-in player is not made a guest, and an address gets ten tries" {
    var server = try Server.init();
    defer server.deinit();
    var member = try Client.signUp(server.app, server.arena.allocator(), "Mira");
    try expectEqual(409, (try member.post("/api/auth/guest", .{})).status);
    var visitor = Client.anonymous(server.app, server.arena.allocator());
    for (0..10) |_| try expectEqual(201, (try visitor.post("/api/auth/guest", .{})).status);
    try expectEqual(429, (try visitor.post("/api/auth/guest", .{})).status);
}

test "a guest keeps its name and gets no password or Discord link" {
    var server = try Server.init();
    defer server.deinit();
    const arena = server.arena.allocator();
    var guest = try server.guest();
    const change: api.PasswordChange = .{ .current_password = "", .new_password = "correct horse" };
    try expectEqual(403, (try guest.post("/api/me/password", change)).status);
    try expectEqual(null, (try server.row(guest.user_id)).password_hash);

    const name = (try server.row(guest.user_id)).username;
    var update: api.MeUpdate = .{ .username = "Mira", .icon_id = 3, .settings = .{} };
    const renamed = try guest.put("/api/me", update);
    try expectEqual(403, renamed.status);
    try std.testing.expectEqualStrings("A guest keeps its name.", try renamed.message(arena));
    update.username = name;
    try expectEqual(200, (try guest.put("/api/me", update)).status);
    try expectEqual(3, (try server.row(guest.user_id)).icon_id);

    server.app.config.discord = .{ .client_id = "id", .client_secret = "secret" };
    var fake = http.Fake.init(.GET, "/api/auth/discord/start?intent=link");
    defer fake.deinit();
    fake.signedIn(&guest.token.?);
    const reply = try fake.send(server.app, 100);
    try expectEqual(302, reply.status);
    try std.testing.expectEqualStrings(
        "/settings/account?failure=forbidden",
        reply.header("Location").?,
    );
}

test "a guest plays; signing out drops its lists and concedes its game" {
    var server = try Server.init();
    defer server.deinit();
    const arena = server.arena.allocator();
    var guest = try server.guest();
    var member = try Client.signUp(server.app, arena, "Mira");
    const game_id = try server.play(&guest, &member);

    try expectEqual(204, (try guest.post("/api/auth/logout", .{})).status);
    try expect((try server.row(guest.user_id)).deleted_at_s != null);
    try expectEqual(401, (try guest.get("/api/me")).status);
    const game = (try games.loadForRoom(&server.app.store, arena, game_id)).?;
    try expectEqual(api.GameStatus.finished, game.status);
    const history_path = try std.fmt.allocPrint(arena, "/api/users/{d}/history", .{member.user_id});
    const history = try (try member.get(history_path)).json(api.HistoryPage, arena);
    try expectEqual(api.GameResult.win, history.entries[0].me.result.?);
    try expect(history.entries[0].opponent.user.guest);
    try expect(account.isGuestName(history.entries[0].opponent.user.username));
    const statement = try server.app.store.db.prepare("SELECT count(*) FROM lists");
    defer statement.deinit();
    try expect(try statement.step());
    // Only the opponent's list is left.
    try expectEqual(1, try statement.columnInt(u32, 0));
}

test "a guest has no profile and no place on the leaderboard" {
    var server = try Server.init();
    defer server.deinit();
    const arena = server.arena.allocator();
    var guest = try server.guest();
    var member = try Client.signUp(server.app, arena, "Mira");
    _ = try server.play(&guest, &member);
    // The member leaves the game, so the guest has a finished win.
    const delete: api.AccountDelete = .{ .confirm_username = "Mira" };
    try expectEqual(204, (try member.send(.DELETE, "/api/me", delete)).status);
    const profile = try std.fmt.allocPrint(arena, "/api/users/{d}", .{guest.user_id});
    try expectEqual(404, (try guest.get(profile)).status);
    const history = try std.fmt.allocPrint(arena, "{s}/history", .{profile});
    try expectEqual(200, (try guest.get(history)).status);
    const board = try guest.get("/api/leaderboard");
    try expectEqual(0, (try board.json([]const api.LeaderboardEntry, arena)).len);
}

test "the next new guest ends the expired ones, a batch at a time" {
    var server = try Server.init();
    defer server.deinit();
    const store = &server.app.store;
    // Seventeen guests nobody is signed in as: one more than a batch.
    var expired: [17]api.UserId = undefined;
    for (&expired, 0..) |*id, index| {
        var buffer: [16]u8 = undefined;
        const name = try std.fmt.bufPrint(&buffer, "Guest {d}", .{index});
        id.* = try users.insert(store, .{ .username = name, .guest = true }, 0);
    }
    const live = try server.guest();
    // Making `live` swept one batch, in no set order.
    try expectEqual(16, try server.deletedCount(&expired));
    const young = try users.insert(store, .{ .username = "Guest 99", .guest = true }, 90);
    _ = try server.guest();
    try expectEqual(17, try server.deletedCount(&expired));
    try expectEqual(null, (try server.row(live.user_id)).deleted_at_s);
    try expectEqual(null, (try server.row(young)).deleted_at_s);

    // A day on, the first guest's session is over.
    var later = Client.anonymous(server.app, server.arena.allocator());
    later.now_s = 100 + day_s;
    try expectEqual(201, (try later.post("/api/auth/guest", .{})).status);
    try expect((try server.row(live.user_id)).deleted_at_s != null);
}
