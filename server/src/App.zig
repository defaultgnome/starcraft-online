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
const RoomHost = @import("rooms/RoomHost.zig");
const registry = @import("notify/registry.zig");
const hub = @import("notify/hub.zig");
const password = @import("auth/password.zig");
const discord = @import("auth/discord.zig");
const lobby_channel = @import("lobby/channel.zig");

const App = @This();

pub const session_cookie = "sc_session";

io: std.Io,
gpa: std.mem.Allocator,
config: Config,
store: Store,
auth: Auth,
lobby: Lobby,
sockets: registry.Sockets,
rooms: RoomHost,
rate_limit: RateLimiter,
hasher: password.Hasher,
discord_gate: discord.Gate,
reports: hub.Reports,
/// Whether the missing `X-Forwarded-For` has been logged.
forwarding_reported: std.atomic.Value(bool),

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
        .sockets = .{ .io = io },
        .rooms = .init(io, gpa, &app.store),
        .rate_limit = .init(io),
        .hasher = .init(io),
        .discord_gate = .{},
        .reports = .{},
        .forwarding_reported = .init(false),
    };
    try app.sockets.openChannel(lobby_channel.name);
}

pub fn deinit(app: *App) void {
    app.rate_limit.deinit();
    app.rooms.deinit();
    app.lobby.deinit();
    app.auth.deinit();
    app.store.close();
}

pub const Session = struct { user_id: api.UserId, hash: sessions.Hash, guest: bool };

/// Who the request's cookie signs in, sliding the cookie's expiry along with the session's.
pub fn optionalUser(app: *App, ex: *http.Exchange) !?Session {
    const token = ex.cookie(session_cookie) orelse return null;
    const verified = try app.auth.verify(token, ex.now_s) orelse return null;
    if (verified.slid) {
        const max_age_s: ?u32 = if (verified.guest) null else sessions.lifetime_s;
        try ex.setCookie(session_cookie, token, max_age_s);
    }
    return .{
        .user_id = verified.user_id,
        // `verify` accepted the token, so it is well formed.
        .hash = Auth.tokenHash(token).?,
        .guest = verified.guest,
    };
}

/// `optionalUser`, or a 401 response.
pub fn requireSession(app: *App, ex: *http.Exchange) !Session {
    return try app.optionalUser(ex) orelse ex.fail(.unauthorized, "Sign in first.", null);
}

pub fn requireUser(app: *App, ex: *http.Exchange) !api.UserId {
    return (try app.requireSession(ex)).user_id;
}

/// `initForTest` on the heap: `App` holds the socket registry, too large for a small stack.
pub fn createForTest() !*App {
    const app = try std.testing.allocator.create(App);
    errdefer std.testing.allocator.destroy(app);
    try app.initForTest();
    return app;
}

pub fn destroyForTest(app: *App) void {
    app.deinit();
    std.testing.allocator.destroy(app);
}

/// An in-memory server for tests.
pub fn initForTest(app: *App) !void {
    try app.init(std.testing.io, std.testing.allocator, .{
        .port = 0,
        .database_path = ":memory:",
        .static_dir = "web/dist",
        .public_url = "http://localhost",
        .cookie_secure = false,
        .dev_mode = false,
        .discord = null,
    });
}
