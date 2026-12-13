//! What happens on `/ws`. `http.zig` calls `opened`, `received` and `closed` for each socket.
//! A new channel gets its own file and a branch in `route`.

const std = @import("std");
const api = @import("api");
const envelope = @import("envelope");
const App = @import("../App.zig");
const http = @import("../http.zig");
const channel = @import("../lobby/channel.zig");
const games = @import("../rooms/channel.zig");
const Auth = @import("../auth/Auth.zig");
const sessions = @import("../store/sessions.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.hub);

/// Which soft limits are already in the log: each is reported once per server (`App.reports`).
pub const Reports = struct {
    unknown_channel: std.atomic.Value(bool) = .init(false),
    full: std.atomic.Value(bool) = .init(false),
    per_user: std.atomic.Value(bool) = .init(false),
    rate: std.atomic.Value(bool) = .init(false),
};

pub fn opened(
    app: *App,
    socket: http.Socket,
    user_id: api.UserId,
    session: Auth.Hash,
) void {
    const presence: channel.Presence = .{ .lobby = &app.lobby, .now_s = nowSeconds(app) };
    const came_online = app.sockets.add(socket, user_id, session, presence) catch |err| {
        switch (err) {
            error.Full => if (!app.reports.full.swap(true, .monotonic)) {
                log.warn("socket limit reached", .{});
            },
            error.TooManyForUser => if (!app.reports.per_user.swap(true, .monotonic)) {
                log.warn("a user reached the per-user socket limit", .{});
            },
        }
        return socket.close();
    };
    // Checked again now that `signedOut` can see the socket: the session may have ended
    // since the upgrade was allowed.
    const live = liveSession(app, &session) orelse return socket.close();
    if (live.guest) app.sockets.markGuest(socket);
    if (!came_online) return;
    var arena = std.heap.ArenaAllocator.init(app.gpa);
    defer arena.deinit();
    channel.broadcastOnline(app, arena.allocator());
}

fn liveSession(app: *App, session: *const Auth.Hash) ?sessions.Verified {
    return app.auth.verifyHash(session, nowSeconds(app)) catch |err| {
        log.warn("session not rechecked: {t}", .{err});
        return null;
    };
}

pub fn received(app: *App, socket: http.Socket, text: []const u8) void {
    const now_ms = std.Io.Clock.awake.now(app.io).toMilliseconds();
    if (!app.sockets.admit(socket, now_ms)) {
        if (!app.reports.rate.swap(true, .monotonic)) {
            log.warn("socket past messages_per_window_max, closing it", .{});
        }
        return socket.close();
    }
    keepGuest(app, socket);
    var arena = std.heap.ArenaAllocator.init(app.gpa);
    defer arena.deinit();
    const parsed = std.json.parseFromSliceLeaky(
        envelope.ClientEnvelope,
        arena.allocator(),
        text,
        .{},
    ) catch |err| {
        log.debug("malformed message: {t}", .{err});
        return socket.close();
    };
    route(app, arena.allocator(), socket, parsed);
}

/// A guest who only plays makes no requests, so its messages keep its session. Only a guest's:
/// this writes to the store.
fn keepGuest(app: *App, socket: http.Socket) void {
    const session = app.sockets.guestSessionOf(socket) orelse return;
    app.auth.touchGuest(&session, nowSeconds(app)) catch |err| {
        log.warn("guest session not extended: {t}", .{err});
    };
}

/// A subscribe gets the channel's snapshot. A channel nobody opened, a command on the lobby
/// and a socket that follows too many channels are refused; the socket stays open.
fn route(app: *App, arena: Allocator, socket: http.Socket, parsed: envelope.ClientEnvelope) void {
    if (refusalOf(parsed)) |reason| return refuse(app, arena, socket, parsed.channel, reason);
    if (parsed.message == .unsubscribe) return app.sockets.unsubscribe(parsed.channel, socket);
    if (gameOf(parsed.channel)) |game_id| {
        return routeGame(app, arena, socket, game_id, parsed);
    }
    // `refusalOf` leaves only a subscribe to the lobby.
    const last_seq = parsed.message.subscribe.last_seq;
    channel.subscribe(app, arena, socket, last_seq, nowSeconds(app)) catch |err| {
        if (err == error.TooManySubscriptions) {
            return refuse(app, arena, socket, parsed.channel, .too_many_subscriptions);
        }
        // Closing makes the client reconnect and subscribe again.
        log.warn("snapshot failed: {t}", .{err});
        socket.close();
    };
}

fn routeGame(
    app: *App,
    arena: Allocator,
    socket: http.Socket,
    game_id: api.GameId,
    parsed: envelope.ClientEnvelope,
) void {
    const now_ms = std.Io.Clock.real.now(app.io).toMilliseconds();
    const done = switch (parsed.message) {
        .subscribe => |asked| games.subscribe(
            app,
            arena,
            socket,
            game_id,
            asked.last_seq,
            now_ms,
        ),
        .command => |sent| games.command(
            app,
            arena,
            socket,
            game_id,
            sent.client_id,
            sent.command,
            now_ms,
        ),
        .play_on => games.agree(app, arena, socket, game_id, .play_on, now_ms),
        .review_ok => games.agree(app, arena, socket, game_id, .review_ok, now_ms),
        .save => |ask| games.agree(app, arena, socket, game_id, .{ .save = ask }, now_ms),
        .unsubscribe => unreachable,
    };
    done catch |err| {
        const reason: envelope.Notice.Reason = switch (err) {
            error.GameNotFound => .unknown_channel,
            error.TooManySubscriptions => .too_many_subscriptions,
            else => blk: {
                log.warn("game {d}: no room: {t}", .{ game_id, err });
                break :blk .room_unavailable;
            },
        };
        refuse(app, arena, socket, parsed.channel, reason);
    };
}

/// The id of a "game:<id>" channel whose id is a number.
fn gameOf(name: []const u8) ?api.GameId {
    const prefix = "game:";
    if (!std.mem.startsWith(u8, name, prefix)) return null;
    return std.fmt.parseInt(api.GameId, name[prefix.len..], 10) catch null;
}

/// Why `parsed` is not honoured whatever the server holds; null when it may go on.
fn refusalOf(parsed: envelope.ClientEnvelope) ?envelope.Notice.Reason {
    const is_lobby = std.mem.eql(u8, parsed.channel, channel.name);
    if (parsed.message == .unsubscribe) return null;
    if (is_lobby) return if (parsed.message == .subscribe) null else .no_commands;
    return if (gameOf(parsed.channel) != null) null else .unknown_channel;
}

fn refuse(
    app: *App,
    arena: Allocator,
    socket: http.Socket,
    channel_name: []const u8,
    reason: envelope.Notice.Reason,
) void {
    if (reason == .unknown_channel and !app.reports.unknown_channel.swap(true, .monotonic)) {
        // The name is the client's own, so only its length is logged.
        log.info("refusing an unknown channel (name of {d} bytes)", .{channel_name.len});
    }
    const bytes = refusalBytes(arena, channel_name, reason) catch |err| {
        log.warn("refusal not encoded: {t}", .{err});
        return;
    };
    app.sockets.sendTo(socket, bytes);
}

fn refusalBytes(
    arena: Allocator,
    channel_name: []const u8,
    reason: envelope.Notice.Reason,
) ![]const u8 {
    const notice: envelope.NoticeEnvelope = .{
        .channel = channel_name,
        .seq = 0,
        .message = .{ .refused = .{ .reason = reason } },
    };
    return std.json.Stringify.valueAlloc(arena, notice, .{});
}

/// Also called for a socket `opened` never saw: the upgrade can fail in between.
pub fn closed(app: *App, socket: http.Socket) void {
    const now_s = nowSeconds(app);
    const presence: channel.Presence = .{ .lobby = &app.lobby, .now_s = now_s };
    const removed = app.sockets.remove(socket, presence) orelse return;
    var arena = std.heap.ArenaAllocator.init(app.gpa);
    defer arena.deinit();
    if (removed.last) channel.broadcastOnline(app, arena.allocator());
    channel.prune(app, arena.allocator(), now_s) catch |err| log.warn("prune failed: {t}", .{err});
}

fn nowSeconds(app: *App) u32 {
    return @intCast(std.Io.Clock.real.now(app.io).toSeconds());
}

test "the lobby takes no commands; a game's id is a number" {
    const subscribe: envelope.ClientMessage = .{ .subscribe = .{ .last_seq = 0 } };
    const command: envelope.ClientMessage = .{ .command = .{
        .client_id = 1,
        .command = .{ .hold = .{ .unit = 1 } },
    } };
    const cases = [_]struct {
        name: []const u8,
        message: envelope.ClientMessage,
        refusal: ?envelope.Notice.Reason,
    }{
        .{ .name = "lobby", .message = subscribe, .refusal = null },
        .{ .name = "lobby", .message = command, .refusal = .no_commands },
        .{ .name = "lobby", .message = .{ .play_on = .{} }, .refusal = .no_commands },
        .{ .name = "lobby", .message = .{ .review_ok = .{} }, .refusal = .no_commands },
        .{ .name = "game:7", .message = subscribe, .refusal = null },
        .{ .name = "game:7", .message = command, .refusal = null },
        .{ .name = "game:x", .message = subscribe, .refusal = .unknown_channel },
        .{ .name = "chat:7", .message = command, .refusal = .unknown_channel },
    };
    for (cases) |case| {
        const parsed: envelope.ClientEnvelope = .{
            .channel = case.name,
            .seq = 0,
            .message = case.message,
        };
        try std.testing.expectEqual(case.refusal, refusalOf(parsed));
    }
}

test "a refusal is a notice at seq 0 on the refused channel" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const bytes = try refusalBytes(arena.allocator(), "game:7", .unknown_channel);
    try std.testing.expectEqualStrings(
        \\{"channel":"game:7","seq":0,"type":"refused","payload":{"reason":"unknown_channel"}}
    , bytes);
}
