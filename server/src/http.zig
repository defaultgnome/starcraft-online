//! The HTTP and WebSocket server. The only file that imports httpz (ADR-0017): handlers see
//! `Exchange` and `Socket`.

const std = @import("std");
const builtin = @import("builtin");
const httpz = @import("httpz");
const api = @import("api");
const App = @import("App.zig");
const Auth = @import("auth/Auth.zig");
const sessions = @import("store/sessions.zig");
const routes = @import("routes.zig");
const static = @import("static.zig");
const hub = @import("notify/hub.zig");
const rooms = @import("rooms/channel.zig");
const registry = @import("notify/registry.zig");
const Allocator = std.mem.Allocator;
const websocket = httpz.websocket;
const log = std.log.scoped(.http);
const is_windows = builtin.os.tag == .windows;

/// Soft limit, bytes: request bodies and WebSocket messages; bigger ones are refused.
const message_size_max = 64 * 1024;
/// Hard limit, ms: one blocking write by httpz to a WebSocket. A registry send may wait on it,
/// so it is no longer than that send may take.
const socket_write_ms_max = registry.send_ms_max;

pub const Method = enum { GET, POST, PUT, DELETE };
pub const Handler = *const fn (*App, *Exchange) anyerror!void;
pub const Route = struct { method: Method, path: []const u8, handler: Handler };

/// One request and its response.
pub const Exchange = struct {
    /// Freed when the request ends.
    arena: Allocator,
    now_s: u32,
    cookie_secure: bool,
    pattern: []const u8 = "",
    request: *httpz.Request,
    response: *httpz.Response,

    pub fn param(ex: *Exchange, name: []const u8) ?[]const u8 {
        return pathParam(ex.pattern, ex.request.url.path, name);
    }

    pub fn paramId(ex: *Exchange, name: []const u8) !u32 {
        if (ex.param(name)) |text| {
            if (parseId(text)) |id| return id;
        }
        return ex.fail(.not_found, "Not found.", null);
    }

    pub fn query(ex: *Exchange, name: []const u8) ?[]const u8 {
        const parameters = ex.request.query() catch |err| {
            log.warn("unreadable query string: {t}", .{err});
            return null;
        };
        return parameters.get(name);
    }

    pub fn cookie(ex: *Exchange, name: []const u8) ?[]const u8 {
        return ex.request.cookies().get(name);
    }

    /// The client's IP address: the peer's, or what our proxy on this host says it is.
    pub fn clientAddress(ex: *Exchange) []const u8 {
        const peer = ex.peerAddress();
        return forwardedAddress(peer, ex.request.header("x-forwarded-for"));
    }

    /// The socket's other end, without the port.
    pub fn peerAddress(ex: *Exchange) []const u8 {
        const full = std.fmt.allocPrint(ex.arena, "{f}", .{ex.request.address}) catch |err| {
            log.warn("client address lost: {t}", .{err});
            return "";
        };
        const port_at = std.mem.findScalarLast(u8, full, ':') orelse full.len;
        return full[0..port_at];
    }

    /// Strict: an unknown or missing field fails the request.
    pub fn body(ex: *Exchange, comptime T: type) !T {
        const text = ex.request.body() orelse
            return ex.fail(.invalid_input, "The request has no body.", null);
        return std.json.parseFromSliceLeaky(T, ex.arena, text, .{}) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => ex.fail(.invalid_input, "The request body is not valid.", null),
        };
    }

    pub fn ok(ex: *Exchange, value: anytype) !void {
        ex.response.status = 200;
        try ex.response.json(value, .{});
    }

    pub fn created(ex: *Exchange, value: anytype) !void {
        ex.response.status = 201;
        try ex.response.json(value, .{});
    }

    pub fn noContent(ex: *Exchange) void {
        ex.response.status = 204;
    }

    pub fn redirect(ex: *Exchange, location: []const u8) void {
        ex.response.status = 302;
        // Copied: the header is written after the handler returns.
        ex.response.headerOpts("Location", location, .{ .dupe_value = true }) catch |err| {
            log.warn("redirect failed: {t}", .{err});
            ex.response.status = 500;
        };
    }

    /// A 200 with raw bytes. All three slices must live as long as `arena`.
    pub fn file(
        ex: *Exchange,
        content_type: []const u8,
        cache_control: ?[]const u8,
        bytes: []const u8,
    ) void {
        ex.response.status = 200;
        ex.response.header("Content-Type", content_type);
        if (cache_control) |value| ex.response.header("Cache-Control", value);
        ex.response.body = bytes;
    }

    /// Writes the `Failure` response. Use as `return ex.fail(...)`.
    pub fn fail(
        ex: *Exchange,
        code: api.FailureCode,
        message: []const u8,
        field: ?[]const u8,
    ) error{Handled} {
        ex.response.status = statusOf(code);
        const failure: api.Failure = .{ .code = code, .message = message, .field = field };
        // The status still goes out if the body cannot be written.
        ex.response.json(failure, .{}) catch |err| log.warn("failure body lost: {t}", .{err});
        return error.Handled;
    }

    /// An HttpOnly, SameSite=Lax cookie for the whole site. A null `max_age_s` makes a
    /// browser-session cookie, gone when the browser closes.
    pub fn setCookie(ex: *Exchange, name: []const u8, value: []const u8, max_age_s: ?u32) !void {
        const cookie_max_age_s: ?i32 = if (max_age_s) |seconds|
            std.math.cast(i32, seconds) orelse std.math.maxInt(i32)
        else
            null;
        try ex.response.setCookie(name, value, .{
            .path = "/",
            .max_age = cookie_max_age_s,
            .http_only = true,
            .secure = ex.cookie_secure,
            .same_site = .lax,
        });
    }

    pub fn clearCookie(ex: *Exchange, name: []const u8) !void {
        try ex.setCookie(name, "", 0);
    }
};

/// An open WebSocket. `send` and `close` are safe from any thread.
///
/// They write to the descriptor themselves rather than through `websocket.Conn.write`: httpz
/// closes the descriptor before the hub hears of it, and `write` does not check, so a write
/// could reach a closed descriptor or one already reused by another connection. Under
/// `connection.lock` the descriptor is closed only after `_fd_closed` is set, so it is checked
/// there. Writes never block past a deadline: a reader too slow to take a message is cut off,
/// and its client reconnects for a fresh snapshot.
pub const Socket = struct {
    connection: *websocket.Conn,

    pub const SendError = error{ Closed, Timeout, BrokenPipe };

    /// `deadline_ms` is on the awake clock.
    pub fn send(socket: Socket, text: []const u8, deadline_ms: i64) SendError!void {
        const connection = socket.connection;
        connection.lock.lockUncancelable(connection.io);
        defer connection.lock.unlock(connection.io);
        if (@atomicLoad(bool, &connection._fd_closed, .monotonic)) return error.Closed;
        const handle = connection.stream.socket.handle;
        var header_buffer: [10]u8 = undefined;
        const header = websocket.proto.writeFrameHeader(&header_buffer, .text, text.len, false);
        var parts: [2]std.posix.iovec_const = .{
            .{ .base = header.ptr, .len = header.len },
            .{ .base = text.ptr, .len = text.len },
        };
        // httpz's own writes, also under the lock, get the usual bound back.
        defer setWriteTimeout(handle, socket_write_ms_max) catch |err| {
            // The socket is gone or broken; the next send finds that out.
            log.debug("write timeout not restored: {t}", .{err});
        };
        writeAll(connection.io, handle, &parts, deadline_ms) catch |err| {
            // Part of a frame may be out, which leaves the stream unusable.
            shutdownSocket(handle);
            return err;
        };
    }

    /// Ends the connection without a close frame: its reader sees the end and closes it.
    pub fn close(socket: Socket) void {
        const connection = socket.connection;
        connection.lock.lockUncancelable(connection.io);
        defer connection.lock.unlock(connection.io);
        if (@atomicLoad(bool, &connection._fd_closed, .monotonic)) return;
        shutdownSocket(connection.stream.socket.handle);
    }

    pub fn eql(a: Socket, b: Socket) bool {
        return a.connection == b.connection;
    }

    /// A blocking write under `SO_SNDTIMEO` set to the time left, since macOS ignores
    /// `MSG_DONTWAIT` on send. Past the deadline each write still gets a millisecond, so a send
    /// to many sockets is bounded by its deadline plus that per socket.
    fn writeAll(
        io: std.Io,
        handle: std.posix.fd_t,
        parts: []std.posix.iovec_const,
        deadline_ms: i64,
    ) SendError!void {
        var index: usize = 0;
        // Bounded by the deadline: each pass sends bytes or fails once it is past.
        while (index < parts.len) {
            try setWriteTimeout(handle, deadline_ms - nowMs(io));
            var sent = try writeVec(handle, parts[index..]) orelse continue;
            while (index < parts.len and sent >= parts[index].len) {
                sent -= parts[index].len;
                index += 1;
            }
            if (index < parts.len) {
                parts[index].base += sent;
                parts[index].len -= sent;
                if (nowMs(io) >= deadline_ms) return error.Timeout;
            }
        }
    }

    /// One gathered write: the bytes sent, or null when interrupted before any were.
    fn writeVec(handle: std.posix.fd_t, parts: []const std.posix.iovec_const) SendError!?usize {
        if (is_windows) {
            var buffers: [2]winsock.WSABUF = undefined;
            std.debug.assert(parts.len <= buffers.len);
            for (parts, buffers[0..parts.len]) |part, *buffer| {
                buffer.* = .{ .len = @intCast(part.len), .buf = part.base };
            }
            var sent: u32 = 0;
            const count: u32 = @intCast(parts.len);
            if (winsock.WSASend(handle, &buffers, count, &sent, 0, null, null) == 0) return sent;
            return switch (winsock.WSAGetLastError()) {
                winsock.WSAEINTR => null,
                winsock.WSAEWOULDBLOCK, winsock.WSAETIMEDOUT => error.Timeout,
                else => error.BrokenPipe,
            };
        }
        const result = std.c.writev(handle, parts.ptr, @intCast(parts.len));
        if (result < 0) return switch (std.posix.errno(result)) {
            .INTR => null,
            .AGAIN => error.Timeout,
            else => error.BrokenPipe,
        };
        return @intCast(result);
    }

    fn setWriteTimeout(handle: std.posix.fd_t, duration_ms: i64) SendError!void {
        const ms = std.math.clamp(duration_ms, 1, socket_write_ms_max);
        if (is_windows) {
            // Winsock takes the timeout as a DWORD of milliseconds.
            const timeout = std.mem.toBytes(@as(u32, @intCast(ms)));
            const result = winsock.setsockopt(
                handle,
                winsock.SOL_SOCKET,
                winsock.SO_SNDTIMEO,
                &timeout,
                timeout.len,
            );
            if (result != 0) return error.BrokenPipe;
            return;
        }
        const timeout = std.mem.toBytes(std.posix.timeval{
            .sec = @intCast(@divTrunc(ms, std.time.ms_per_s)),
            .usec = @intCast(@rem(ms, std.time.ms_per_s) * std.time.us_per_ms),
        });
        // `std.posix.setsockopt` treats EINVAL as unreachable; macOS returns it once shut down.
        const level = std.posix.SOL.SOCKET;
        const option = std.posix.SO.SNDTIMEO;
        const result = std.c.setsockopt(handle, level, option, &timeout, timeout.len);
        if (result != 0) return error.BrokenPipe;
    }

    fn nowMs(io: std.Io) i64 {
        return std.Io.Clock.awake.now(io).toMilliseconds();
    }
};

/// The `GET /ws` route: same origin and a session, then the socket goes to `notify/hub.zig`.
pub fn upgradeSocket(app: *App, ex: *Exchange) anyerror!void {
    const origin = ex.request.header("origin") orelse "";
    if (!std.mem.eql(u8, origin, app.config.public_url)) {
        return ex.fail(.forbidden, "This origin may not connect.", null);
    }
    const session = try app.requireSession(ex);
    const context: SocketClient.Context = .{
        .app = app,
        .user_id = session.user_id,
        .session = session.hash,
    };
    if (!try httpz.upgradeWebsocket(SocketClient, ex.request, ex.response, &context)) {
        return ex.fail(.invalid_input, "Expected a WebSocket upgrade.", null);
    }
    // httpz has already sent its 101; this is for the request log.
    ex.response.status = 101;
}

/// Listens on localhost and blocks until SIGINT or SIGTERM.
pub fn serve(app: *App) !void {
    const options = serverOptions(.localhost(app.config.port));
    var server = try httpz.Server(Dispatcher).init(app.io, app.gpa, options, .{ .app = app });
    defer server.deinit();

    running = &server;
    defer running = null;
    stopOnSignal(.INT);
    stopOnSignal(.TERM);

    var stopping: std.atomic.Value(bool) = .init(false);
    const ticker = try std.Thread.spawn(.{}, rooms.runTicker, .{ app, &stopping });
    defer stopRooms(app, ticker, &stopping);

    log.info("listening on http://localhost:{d}", .{app.config.port});
    try server.listen();
}

/// After the last request: the ticker ends, then every running clock pauses.
fn stopRooms(app: *App, ticker: std.Thread, stopping: *std.atomic.Value(bool)) void {
    stopping.store(true, .release);
    ticker.join();
    var arena: std.heap.ArenaAllocator = .init(app.gpa);
    defer arena.deinit();
    rooms.shutdown(app, arena.allocator(), std.Io.Clock.real.now(app.io).toMilliseconds());
}

fn serverOptions(address: httpz.Config.Address) httpz.Config {
    return .{
        .address = address,
        // `lazy_read_size` hands a too big body to `dispatch` unread; without it httpz
        // answers a plain-text 413 itself. A chunked body still gets that 413: httpz has no
        // hook there, and browsers send a Content-Length.
        .request = .{
            .max_body_size = message_size_max,
            .lazy_read_size = message_size_max + 1,
        },
        .websocket = .{ .max_message_size = message_size_max },
    };
}

/// Set while `serve` runs: a signal handler takes no context.
var running: ?*httpz.Server(Dispatcher) = null;

fn stopOnSignal(signal: std.posix.SIG) void {
    if (is_windows) {
        // Windows has no SIGTERM; one console handler covers Ctrl+C, Ctrl+Break and close.
        if (signal == .INT) _ = winsock.SetConsoleCtrlHandler(stopOnConsoleEvent, 1);
        return;
    }
    std.posix.sigaction(signal, &.{
        .handler = .{ .handler = stop },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    }, null);
}

fn stop(_: std.posix.SIG) callconv(.c) void {
    const server = running orelse return;
    running = null;
    server.stop();
}

fn stopOnConsoleEvent(_: u32) callconv(.winapi) i32 {
    stop(.INT);
    return 1;
}

/// Ends both directions of a socket; errors are ignored, as the socket is being given up.
fn shutdownSocket(handle: std.posix.fd_t) void {
    if (is_windows) {
        _ = winsock.shutdown(handle, winsock.SD_BOTH);
    } else {
        _ = std.c.shutdown(handle, std.c.SHUT.RDWR);
    }
}

/// The few Windows calls the socket code needs. httpz opens its sockets with Winsock, so its
/// handles are Winsock sockets; Zig's std no longer declares these.
const winsock = struct {
    const SOL_SOCKET = 0xffff;
    const SO_SNDTIMEO = 0x1005;
    const SD_BOTH = 2;
    const WSAEINTR = 10004;
    const WSAEWOULDBLOCK = 10035;
    const WSAETIMEDOUT = 10060;

    const WSABUF = extern struct { len: u32, buf: [*]const u8 };

    extern "ws2_32" fn WSASend(
        socket: std.posix.fd_t,
        buffers: [*]const WSABUF,
        buffer_count: u32,
        sent: *u32,
        flags: u32,
        overlapped: ?*anyopaque,
        completion: ?*anyopaque,
    ) callconv(.winapi) i32;
    extern "ws2_32" fn WSAGetLastError() callconv(.winapi) i32;
    extern "ws2_32" fn setsockopt(
        socket: std.posix.fd_t,
        level: i32,
        name: i32,
        value: [*]const u8,
        length: i32,
    ) callconv(.winapi) i32;
    extern "ws2_32" fn shutdown(socket: std.posix.fd_t, how: i32) callconv(.winapi) i32;
    extern "kernel32" fn SetConsoleCtrlHandler(
        handler: *const fn (u32) callconv(.winapi) i32,
        add: i32,
    ) callconv(.winapi) i32;
};

/// httpz calls `handle` for every request, so routing, logging and errors live in one place.
const Dispatcher = struct {
    app: *App,

    pub const WebsocketHandler = SocketClient;

    pub fn handle(
        dispatcher: Dispatcher,
        request: *httpz.Request,
        response: *httpz.Response,
    ) void {
        const app = dispatcher.app;
        const started = std.Io.Clock.awake.now(app.io);
        const now_s: u32 = @intCast(std.Io.Clock.real.now(app.io).toSeconds());
        respond(app, request, response, now_s);
        const elapsed = started.durationTo(std.Io.Clock.awake.now(app.io));
        // The path only: query strings carry OAuth codes.
        log.info("{t} {s} {d} {d}ms", .{
            request.method,
            request.url.path,
            response.status,
            elapsed.toMilliseconds(),
        });
    }
};

/// Runs one request through `dispatch`; an error no handler turned into a `Failure` becomes a 500.
fn respond(app: *App, request: *httpz.Request, response: *httpz.Response, now_s: u32) void {
    var ex: Exchange = .{
        .arena = request.arena,
        .now_s = now_s,
        .cookie_secure = app.config.cookie_secure,
        .request = request,
        .response = response,
    };
    reportUnforwarded(app, &ex);
    dispatch(app, &ex) catch |err| switch (err) {
        error.Handled => {},
        else => {
            log.warn("{t} {s}: {t}", .{ request.method, request.url.path, err });
            response.clearWriter();
            // `fail` writes the response; its error is only for handlers to return.
            ex.fail(.internal, "Something went wrong.", null) catch {};
        },
    };
}

/// Once: a proxy that leaves out `X-Forwarded-For` puts every player in one rate-limit bucket.
fn reportUnforwarded(app: *App, ex: *Exchange) void {
    if (app.config.dev_mode) return;
    if (!unforwarded(ex.peerAddress(), ex.request.header("x-forwarded-for"))) return;
    if (app.forwarding_reported.swap(true, .monotonic)) return;
    log.warn("request from this host without X-Forwarded-For: the proxy must append it", .{});
}

fn dispatch(app: *App, ex: *Exchange) anyerror!void {
    const path = ex.request.url.path;
    const method: ?Method = switch (ex.request.method) {
        .GET, .HEAD => .GET,
        .POST => .POST,
        .PUT => .PUT,
        .DELETE => .DELETE,
        else => null,
    };
    if (ex.request.body_len > message_size_max) {
        // Never read it: a slow sender would hold a worker thread. `.close` also stops
        // httpz draining it, at the price that a client still sending may miss the answer.
        ex.response.conn.handover = .close;
        return ex.fail(.invalid_input, "The request is too big.", null);
    }
    const is_api = std.mem.startsWith(u8, path, "/api/");
    // A cross-site form cannot send this content type: the CSRF guard.
    if (is_api and method != .GET and !isJson(ex.request.header("content-type"))) {
        return ex.fail(.invalid_input, "Send Content-Type: application/json.", null);
    }
    for (routes.all) |route| {
        if (method != route.method) continue;
        if (!pathMatches(route.path, path)) continue;
        ex.pattern = route.path;
        return route.handler(app, ex);
    }
    if (!is_api and method == .GET) return static.serve(app, ex, path);
    return ex.fail(.not_found, "Not found.", null);
}

const SocketClient = struct {
    app: *App,
    user_id: api.UserId,
    socket: Socket,
    session: sessions.Hash,

    const Context = struct { app: *App, user_id: api.UserId, session: sessions.Hash };

    pub fn init(connection: *websocket.Conn, context: *const Context) !SocketClient {
        // httpz's own writes (pongs, close frames) block under `connection.lock`, which
        // `Socket.send` also takes: this bounds how long they hold it.
        const handle = connection.stream.socket.handle;
        try Socket.setWriteTimeout(handle, socket_write_ms_max);
        return .{
            .app = context.app,
            .user_id = context.user_id,
            .socket = .{ .connection = connection },
            .session = context.session,
        };
    }

    pub fn afterInit(client: *SocketClient) !void {
        hub.opened(client.app, client.socket, client.user_id, client.session);
    }

    pub fn clientMessage(client: *SocketClient, text: []const u8) !void {
        hub.received(client.app, client.socket, text);
    }

    pub fn close(client: *SocketClient) void {
        hub.closed(client.app, client.socket);
    }
};

/// A proxy appends the address it saw, so only the last entry is trustworthy, and only from
/// a proxy on this host: anyone else can write the header. The front proxy must append
/// `X-Forwarded-For` (Caddy does); if it does not, every client shares the proxy's address and so
/// one rate-limit bucket (see `unforwarded`).
fn forwardedAddress(peer: []const u8, forwarded: ?[]const u8) []const u8 {
    if (!isLoopback(peer)) return peer;
    const list = forwarded orelse return peer;
    const comma = std.mem.findScalarLast(u8, list, ',');
    const last = std.mem.trim(u8, if (comma) |at| list[at + 1 ..] else list, " \t");
    return if (last.len == 0) peer else last;
}

/// A request from this host with no `X-Forwarded-For`: behind a proxy that does not append it.
fn unforwarded(peer: []const u8, forwarded: ?[]const u8) bool {
    return forwarded == null and isLoopback(peer);
}

fn isLoopback(peer: []const u8) bool {
    return std.mem.startsWith(u8, peer, "127.") or std.mem.eql(u8, peer, "[::1]");
}

fn statusOf(code: api.FailureCode) u16 {
    return switch (code) {
        .invalid_input => 400,
        .unauthorized => 401,
        .forbidden => 403,
        .not_found => 404,
        .conflict => 409,
        .rate_limited => 429,
        .unavailable => 503,
        .internal => 500,
    };
}

fn isJson(content_type: ?[]const u8) bool {
    var parts = std.mem.splitScalar(u8, content_type orelse return false, ';');
    const media_type = std.mem.trim(u8, parts.first(), " \t");
    return std.ascii.eqlIgnoreCase(media_type, "application/json");
}

/// A `:name` segment matches any one non-empty segment.
fn pathMatches(pattern: []const u8, path: []const u8) bool {
    var expected = std.mem.splitScalar(u8, pattern, '/');
    var actual = std.mem.splitScalar(u8, path, '/');
    while (expected.next()) |want| {
        const got = actual.next() orelse return false;
        if (std.mem.startsWith(u8, want, ":")) {
            if (got.len == 0) return false;
        } else if (!std.mem.eql(u8, want, got)) return false;
    }
    return actual.next() == null;
}

fn pathParam(pattern: []const u8, path: []const u8, name: []const u8) ?[]const u8 {
    var expected = std.mem.splitScalar(u8, pattern, '/');
    var actual = std.mem.splitScalar(u8, path, '/');
    while (expected.next()) |want| {
        const got = actual.next() orelse return null;
        if (!std.mem.startsWith(u8, want, ":")) continue;
        if (std.mem.eql(u8, want[1..], name)) return got;
    }
    return null;
}

/// Digits only: `parseInt` alone also takes "+1" and "1_0".
fn parseId(text: []const u8) ?u32 {
    for (text) |char| {
        if (!std.ascii.isDigit(char)) return null;
    }
    return std.fmt.parseInt(u32, text, 10) catch null;
}

/// A request that never touches a socket, so a test can drive it through the routes and see the
/// status and body a client would. Only tests use it. Its peer is a local proxy: `from` sets the
/// address the proxy forwards.
pub const Fake = struct {
    inner: httpz.testing.Testing,

    pub const Reply = struct {
        status: u16,
        body: []const u8,
        inner: httpz.testing.Testing.Response,

        pub fn header(reply: Reply, name: []const u8) ?[]const u8 {
            return reply.inner.headers.get(name);
        }

        /// The value of the cookie the reply sets, without its attributes.
        pub fn setCookie(reply: Reply, name: []const u8) ?[]const u8 {
            const line = reply.header("Set-Cookie") orelse return null;
            if (!std.mem.startsWith(u8, line, name)) return null;
            if (line.len <= name.len or line[name.len] != '=') return null;
            const end = std.mem.findScalar(u8, line, ';') orelse line.len;
            return line[name.len + 1 .. end];
        }

        /// The body as a `T`; the memory lives as long as the request.
        pub fn json(reply: Reply, comptime T: type, allocator: Allocator) !T {
            return std.json.parseFromSliceLeaky(T, allocator, reply.body, .{
                .ignore_unknown_fields = true,
            });
        }
    };

    pub fn init(method: Method, path: []const u8) Fake {
        var fake: Fake = .{ .inner = httpz.testing.init(.{}) };
        fake.inner.req.method = switch (method) {
            .GET => .GET,
            .POST => .POST,
            .PUT => .PUT,
            .DELETE => .DELETE,
        };
        fake.inner.url(path);
        return fake;
    }

    pub fn deinit(fake: *Fake) void {
        fake.inner.deinit();
    }

    /// Valid for the life of the request.
    pub fn arena(fake: *Fake) Allocator {
        return fake.inner.arena;
    }

    /// A JSON body, with the content type a browser's form cannot send.
    pub fn json(fake: *Fake, value: anytype) void {
        fake.inner.json(value);
        fake.inner.header("content-type", "application/json");
    }

    pub fn body(fake: *Fake, content_type: []const u8, text: []const u8) void {
        fake.inner.body(text);
        fake.inner.header("content-type", content_type);
    }

    pub fn from(fake: *Fake, address: []const u8) void {
        fake.inner.header("x-forwarded-for", address);
    }

    pub fn signedIn(fake: *Fake, token: []const u8) void {
        const line = std.fmt.allocPrint(fake.arena(), "{s}={s}", .{ App.session_cookie, token });
        fake.inner.header("cookie", line catch @panic("out of memory in a test"));
    }

    /// The reply of `app` to this request at `now_s`.
    pub fn send(fake: *Fake, app: *App, now_s: u32) !Reply {
        // A proxy always forwards, and the server says so once if it does not.
        if (fake.inner.req.header("x-forwarded-for") == null) fake.from("10.255.0.1");
        respond(app, fake.inner.req, fake.inner.res, now_s);
        const parsed = try fake.inner.parseResponse();
        return .{ .status = parsed.status, .body = parsed.body, .inner = parsed };
    }
};

test "route patterns match whole paths" {
    try std.testing.expect(pathMatches("/api/lists/:id", "/api/lists/7"));
    try std.testing.expect(!pathMatches("/api/lists/:id", "/api/lists"));
    try std.testing.expect(!pathMatches("/api/lists/:id", "/api/lists/"));
    try std.testing.expect(!pathMatches("/api/lists/:id", "/api/lists/7/validate"));
    try std.testing.expect(!pathMatches("/api/lists", "/api/tables"));
}

test "path parameters and ids" {
    const value = pathParam("/api/users/:id/history", "/api/users/42/history", "id").?;
    try std.testing.expectEqualStrings("42", value);
    try std.testing.expectEqual(null, pathParam("/api/lists", "/api/lists", "id"));
    try std.testing.expectEqual(@as(?u32, 42), parseId("42"));
    try std.testing.expectEqual(null, parseId("+1"));
    try std.testing.expectEqual(null, parseId("1_0"));
    try std.testing.expectEqual(null, parseId(""));
    try std.testing.expectEqual(null, parseId("4294967296"));
}

test "only a local proxy's last forwarded address is believed" {
    const expect = std.testing.expectEqualStrings;
    try expect("2.2.2.2", forwardedAddress("127.0.0.1", "1.1.1.1, 2.2.2.2"));
    try expect("2.2.2.2", forwardedAddress("[::1]", "2.2.2.2"));
    try expect("127.0.0.1", forwardedAddress("127.0.0.1", null));
    try expect("127.0.0.1", forwardedAddress("127.0.0.1", "1.1.1.1, "));
    try expect("9.9.9.9", forwardedAddress("9.9.9.9", "1.1.1.1"));
}

test "a request from this host without a forwarded address is noticed" {
    try std.testing.expect(unforwarded("127.0.0.1", null));
    try std.testing.expect(unforwarded("[::1]", null));
    try std.testing.expect(!unforwarded("127.0.0.1", "1.1.1.1"));
    try std.testing.expect(!unforwarded("9.9.9.9", null));
}

test "only a JSON content type passes the CSRF guard" {
    try std.testing.expect(isJson("application/json"));
    try std.testing.expect(isJson("Application/JSON; charset=utf-8"));
    try std.testing.expect(!isJson("text/plain"));
    try std.testing.expect(!isJson("application/jsonp"));
    try std.testing.expect(!isJson(null));
}

test "a body over the limit is answered with a Failure" {
    // httpz cannot listen on a Unix socket on Windows.
    if (is_windows) return error.SkipZigTest;
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var app: App = undefined;
    try app.init(io, gpa, .{
        .port = 0,
        .database_path = ":memory:",
        .static_dir = "web/dist",
        .public_url = "http://localhost",
        .cookie_secure = false,
        .dev_mode = false,
        .discord = null,
    });
    defer app.deinit();

    // A Unix socket: no port to collide with. Its path must be absolute and short.
    var random: u64 = undefined;
    io.random(std.mem.asBytes(&random));
    var buffer: [64]u8 = undefined;
    const path = try std.fmt.bufPrint(&buffer, "/tmp/sc-{x}.sock", .{random});
    defer std.Io.Dir.deleteFileAbsolute(io, path) catch {};

    const options = serverOptions(.{ .unix = path });
    var server = try httpz.Server(Dispatcher).init(io, gpa, options, .{ .app = &app });
    defer server.deinit();
    const thread = try server.listenInNewThread();
    defer thread.join();
    defer server.stop();

    try expectAnswer(path, message_size_max, message_size_max, "Not found.");
    // No body sent: the answer must not wait for it.
    try expectAnswer(path, message_size_max + 1, 0, "The request is too big.");
}

fn expectAnswer(
    socket_path: []const u8,
    declared_len: u32,
    sent_len: u32,
    message: []const u8,
) !void {
    const io = std.testing.io;
    const address = try std.Io.net.UnixAddress.init(socket_path);
    const stream = try address.connect(io);
    defer stream.close(io);

    var write_buffer: [1024]u8 = undefined;
    var writer = stream.writer(io, &write_buffer);
    try writer.interface.print("POST /api/limit HTTP/1.1\r\nHost: test\r\n" ++
        "Content-Type: application/json\r\nConnection: close\r\n" ++
        "Content-Length: {d}\r\n\r\n", .{declared_len});
    try writer.interface.splatByteAll(' ', sent_len);
    try writer.interface.flush();

    var read_buffer: [1024]u8 = undefined;
    var reader = stream.reader(io, &read_buffer);
    const answer = try reader.interface.allocRemaining(std.testing.allocator, .limited(4096));
    defer std.testing.allocator.free(answer);
    try std.testing.expect(std.mem.find(u8, answer, message) != null);
}

test "a socket write stops at its deadline and never touches a closed descriptor" {
    // Needs a Unix socket pair.
    if (is_windows) return error.SkipZigTest;
    const io = std.testing.io;
    var pair: [2]std.c.fd_t = undefined;
    try std.testing.expectEqual(0, std.c.socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &pair));
    defer _ = std.c.close(pair[0]);
    defer _ = std.c.close(pair[1]);
    var connection: websocket.Conn = .{
        .io = io,
        ._closed = false,
        .started = 0,
        .stream = .{ .socket = .{ .handle = pair[0], .address = undefined } },
        .address = undefined,
    };
    const socket: Socket = .{ .connection = &connection };

    try socket.send("hi", deadlineIn(io, 100));
    var frame: [4]u8 = undefined;
    try std.testing.expectEqual(4, std.c.read(pair[1], &frame, frame.len));
    try std.testing.expectEqualSlices(u8, &.{ 0x81, 2, 'h', 'i' }, &frame);

    // The peer never reads: the buffers fill, then the deadline cuts the socket off.
    const text: [message_size_max]u8 = @splat('x');
    const started = std.Io.Clock.awake.now(io).toMilliseconds();
    const failed: ?Socket.SendError = for (0..1024) |_| {
        socket.send(&text, deadlineIn(io, 50)) catch |err| break err;
    } else null;
    try std.testing.expectEqual(error.Timeout, failed.?);
    try std.testing.expect(std.Io.Clock.awake.now(io).toMilliseconds() - started < 1000);
    try std.testing.expectError(error.BrokenPipe, socket.send("hi", deadlineIn(io, 50)));

    connection._fd_closed = true;
    try std.testing.expectError(error.Closed, socket.send("hi", deadlineIn(io, 50)));
}

test "a socket whose session ended during the upgrade is closed once added" {
    // Needs a Unix socket pair.
    if (is_windows) return error.SkipZigTest;
    const io = std.testing.io;
    var app: App = undefined;
    try app.init(io, std.testing.allocator, .{
        .port = 0,
        .database_path = ":memory:",
        .static_dir = "web/dist",
        .public_url = "http://localhost",
        .cookie_secure = false,
        .dev_mode = false,
        .discord = null,
    });
    defer app.deinit();
    var pair: [2]std.c.fd_t = undefined;
    try std.testing.expectEqual(0, std.c.socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM, 0, &pair));
    defer _ = std.c.close(pair[0]);
    defer _ = std.c.close(pair[1]);
    var connection: websocket.Conn = .{
        .io = io,
        ._closed = false,
        .started = 0,
        .stream = .{ .socket = .{ .handle = pair[0], .address = undefined } },
        .address = undefined,
    };
    const socket: Socket = .{ .connection = &connection };
    // No such session: it was revoked between `requireUser` and now.
    hub.opened(&app, socket, 1, @splat(9));
    var byte: [1]u8 = undefined;
    try std.testing.expectEqual(0, std.c.recv(pair[1], &byte, 1, std.c.MSG.DONTWAIT));
    hub.closed(&app, socket);
}

fn deadlineIn(io: std.Io, duration_ms: i64) i64 {
    return std.Io.Clock.awake.now(io).toMilliseconds() + duration_ms;
}

test "a write without a JSON content type is refused before any handler runs" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    var form = Fake.init(.POST, "/api/auth/login");
    defer form.deinit();
    form.body("application/x-www-form-urlencoded", "login=a&password=b");
    try std.testing.expectEqual(400, (try form.send(app, 100)).status);
    var bare = Fake.init(.POST, "/api/auth/login");
    defer bare.deinit();
    try std.testing.expectEqual(400, (try bare.send(app, 100)).status);
    var json = Fake.init(.POST, "/api/auth/login");
    defer json.deinit();
    json.json(.{ .login = "nobody", .password = "wrong password" });
    try std.testing.expectEqual(401, (try json.send(app, 100)).status);
    // A read has no body to forge.
    var health = Fake.init(.GET, "/api/health");
    defer health.deinit();
    try std.testing.expectEqual(200, (try health.send(app, 100)).status);
}

test "an unknown API path is a 404, not the static files" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    var fake = Fake.init(.GET, "/api/nothing/here");
    defer fake.deinit();
    try std.testing.expectEqual(404, (try fake.send(app, 100)).status);
}
