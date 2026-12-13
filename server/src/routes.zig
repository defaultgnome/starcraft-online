//! Every route the server answers.

const api = @import("api");
const engine = @import("engine");
const App = @import("App.zig");
const http = @import("http.zig");
const account = @import("auth/account_handlers.zig");
const guest = @import("auth/guest.zig");
const verify = @import("auth/verify_handlers.zig");
const reset = @import("auth/reset_handlers.zig");
const discord = @import("auth/discord_handlers.zig");
const lists = @import("lists/handlers.zig");
const profiles = @import("profiles/handlers.zig");
const tables = @import("lobby/handlers.zig");
const games = @import("games/handlers.zig");

pub const all = [_]http.Route{
    get("/api/health", health),
    post("/api/auth/register", account.register),
    post("/api/auth/login", account.login),
    post("/api/auth/guest", guest.create),
    post("/api/auth/logout", account.logout),
    get("/api/me", account.me),
    put("/api/me", account.updateMe),
    delete("/api/me", account.deleteMe),
    post("/api/me/password", account.changePassword),
    delete("/api/me/discord", discord.unlinkDiscord),
    post("/api/auth/verify-email", verify.verifyEmail),
    post("/api/auth/reset/request", reset.requestReset),
    post("/api/auth/reset/confirm", reset.confirmReset),
    get("/api/auth/discord/start", discord.discordStart),
    get("/api/auth/discord/callback", discord.discordCallback),
    get("/api/lists", lists.all),
    post("/api/lists", lists.create),
    put("/api/lists/:id", lists.update),
    delete("/api/lists/:id", lists.delete),
    post("/api/lists/:id/validate", lists.validate),
    get("/api/users/:id", profiles.profile),
    get("/api/users/:id/history", profiles.history),
    get("/api/leaderboard", profiles.leaderboard),
    get("/api/tables", tables.all),
    post("/api/tables", tables.create),
    get("/api/tables/:id", tables.get),
    put("/api/tables/:id", tables.update),
    post("/api/tables/:id/join", tables.join),
    post("/api/tables/:id/leave", tables.leave),
    put("/api/tables/:id/seat", tables.seat),
    post("/api/tables/:id/start", tables.start),
    get("/api/me/game", games.active),
    get("/api/games/:id", games.info),
    post("/api/games/:id/resume", tables.resumeGame),
    get("/api/games/:id/export.json", games.exportJson),
    get("/api/games/:id/replay", games.replay),
    get("/ws", http.upgradeSocket),
};

fn health(_: *App, ex: *http.Exchange) anyerror!void {
    const body: api.Health = .{ .ok = true, .rules_version = engine.RulesVersion.current.label() };
    try ex.ok(body);
}

fn get(path: []const u8, handler: http.Handler) http.Route {
    return .{ .method = .GET, .path = path, .handler = handler };
}

fn post(path: []const u8, handler: http.Handler) http.Route {
    return .{ .method = .POST, .path = path, .handler = handler };
}

fn put(path: []const u8, handler: http.Handler) http.Route {
    return .{ .method = .PUT, .path = path, .handler = handler };
}

fn delete(path: []const u8, handler: http.Handler) http.Route {
    return .{ .method = .DELETE, .path = path, .handler = handler };
}
