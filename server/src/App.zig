//! Everything a handler can reach. One per process, shared by every request thread: each module
//! locks itself.

const std = @import("std");
const api = @import("api");
const Config = @import("config.zig").Config;
const http = @import("http.zig");
const Store = @import("store/Store.zig");
const sessions = @import("store/sessions.zig");
const Auth = @import("auth/Auth.zig");
const RateLimiter = @import("auth/rate_limit.zig").RateLimiter;
const Lobby = @import("lobby/Lobby.zig");
const Notifier = @import("notify/Notifier.zig");

const App = @This();

pub const session_cookie = "sc_session";

io: std.Io,
gpa: std.mem.Allocator,
config: Config,
store: Store,
auth: Auth,
lobby: Lobby,
notifier: Notifier,
rate_limit: RateLimiter,

/// In place: `auth` keeps a pointer to `store`.
pub fn init(app: *App, io: std.Io, gpa: std.mem.Allocator, config: Config) !void {
    const path = try gpa.dupeSentinel(u8, config.database_path, 0);
    defer gpa.free(path);
    app.* = .{
        .io = io,
        .gpa = gpa,
        .config = config,
        .store = try Store.open(io, path),
        .auth = .init(io, &app.store),
        .lobby = .init(io),
        .notifier = .init(io),
        .rate_limit = .init(io),
    };
}

pub fn deinit(app: *App) void {
    app.rate_limit.deinit();
    app.notifier.deinit();
    app.lobby.deinit();
    app.auth.deinit();
    app.store.close();
}

/// The signed-in user, or a 401 response.
pub fn requireUser(app: *App, ex: *http.Exchange) !api.UserId {
    if (ex.cookie(session_cookie)) |token| {
        if (try app.auth.verify(token, ex.now_s)) |session| {
            if (session.slid) try ex.setCookie(session_cookie, token, sessions.lifetime_s);
            return session.user_id;
        }
    }
    return ex.fail(.unauthorized, "Sign in first.", null);
}
