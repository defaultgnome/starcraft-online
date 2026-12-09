//! Requests through the routes: who is signed in, and what another site may not do.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Client = @import("../client_test.zig");
const http = @import("../http.zig");
const routes = @import("../routes.zig");
const expectEqual = std.testing.expectEqual;

/// The routes that answer a stranger with something other than 401.
const open_to_strangers = [_][]const u8{
    "/api/health",
    "/api/auth/register",
    "/api/auth/login",
    "/api/auth/guest",
    "/api/auth/logout",
    "/api/auth/verify-email",
    "/api/auth/reset/request",
    "/api/auth/reset/confirm",
    "/api/auth/discord/start",
    "/api/auth/discord/callback",
    "/api/users/:id",
    "/api/users/:id/history",
    "/api/leaderboard",
    "/api/games/:id/export.json",
    // Checks the origin before the session: see the socket test.
    "/ws",
};

test "every other route is a 401 without a session" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    for (routes.all) |route| {
        const open = for (open_to_strangers) |path| {
            if (std.mem.eql(u8, path, route.path)) break true;
        } else false;
        if (open) continue;
        var path_buffer: [64]u8 = undefined;
        const path = path_buffer[0..std.mem.replacementSize(u8, route.path, ":id", "1")];
        _ = std.mem.replace(u8, route.path, ":id", "1", path);
        var fake = http.Fake.init(route.method, path);
        defer fake.deinit();
        if (route.method != .GET) fake.json(.{});
        expectEqual(401, (try fake.send(app, 100)).status) catch |err| {
            std.debug.print("route {s}\n", .{route.path});
            return err;
        };
    }
}

test "signing in gives a cookie that signs the next request in" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    var register = http.Fake.init(.POST, "/api/auth/register");
    defer register.deinit();
    register.json(api.RegisterRequest{
        .username = "Mira",
        .email = "mira@example.com",
        .password = "correct horse",
    });
    try expectEqual(201, (try register.send(app, 100)).status);

    var login = http.Fake.init(.POST, "/api/auth/login");
    defer login.deinit();
    login.json(api.LoginRequest{ .login = "Mira", .password = "correct horse" });
    const reply = try login.send(app, 101);
    try expectEqual(200, reply.status);

    var me = http.Fake.init(.GET, "/api/me");
    defer me.deinit();
    me.signedIn(reply.setCookie(App.session_cookie).?);
    const answer = try me.send(app, 102);
    try expectEqual(200, answer.status);
    const found = try answer.json(api.Me, me.arena());
    try std.testing.expectEqualStrings("Mira", found.username);
}

test "another site's form changes nothing, even with the player's cookie" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const app = try App.createForTest();
    defer app.destroyForTest();
    var mira = try Client.signUp(app, arena.allocator(), "Mira");
    var form = http.Fake.init(.POST, "/api/auth/logout");
    defer form.deinit();
    form.signedIn(&mira.token.?);
    form.body("text/plain", "{}");
    try expectEqual(400, (try form.send(app, 100)).status);
    try expectEqual(200, (try mira.get("/api/me")).status);
}

test "the socket is refused to another origin, and to a stranger" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const app = try App.createForTest();
    defer app.destroyForTest();
    const mira = try Client.signUp(app, arena.allocator(), "Mira");
    const token = &mira.token.?;
    try expectEqual(403, try socketStatus(app, null, token));
    try expectEqual(403, try socketStatus(app, "http://elsewhere.example", token));
    try expectEqual(401, try socketStatus(app, "http://localhost", null));
    // Past both checks: this request just asks for no upgrade.
    try expectEqual(400, try socketStatus(app, "http://localhost", token));
}

fn socketStatus(app: *App, origin: ?[]const u8, token: ?[]const u8) !u16 {
    var fake = http.Fake.init(.GET, "/ws");
    defer fake.deinit();
    if (origin) |value| fake.inner.header("origin", value);
    if (token) |value| fake.signedIn(value);
    return (try fake.send(app, 100)).status;
}
