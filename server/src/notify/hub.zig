//! What happens on `/ws`. `http.zig` calls `opened`, `received` and `closed` for each socket.
//! A new channel gets its own file, opened in `App.init`, and a branch in `route`.

const std = @import("std");
const api = @import("api");
const envelope = @import("envelope");
const App = @import("../App.zig");
const http = @import("../http.zig");
const channel = @import("../lobby/channel.zig");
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
    session: sessions.Hash,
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
    if (!sessionLive(app, &session)) return socket.close();
    if (!came_online) return;
    var arena = std.heap.ArenaAllocator.init(app.gpa);
    defer arena.deinit();
    channel.broadcastOnline(app, arena.allocator());
}

fn sessionLive(app: *App, session: *const sessions.Hash) bool {
    const found = sessions.verify(&app.store, session, nowSeconds(app)) catch |err| {
        log.warn("session not rechecked: {t}", .{err});
        return false;
    };
    return found != null;
}

pub fn received(app: *App, socket: http.Socket, text: []const u8) void {
    const now_ms = std.Io.Clock.awake.now(app.io).toMilliseconds();
    if (!app.sockets.admit(socket, now_ms)) {
        if (!app.reports.rate.swap(true, .monotonic)) {
            log.warn("socket past messages_per_window_max, closing it", .{});
        }
        return socket.close();
    }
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

/// A subscribe to the lobby gets its snapshot. A channel nobody opened, a command on the lobby
/// and a socket that follows too many channels are refused; the socket stays open.
fn route(app: *App, arena: Allocator, socket: http.Socket, parsed: envelope.ClientEnvelope) void {
    if (refusalOf(parsed)) |reason| return refuse(app, arena, socket, parsed.channel, reason);
    switch (parsed.message) {
        .subscribe => |subscribe| {
            channel.subscribe(app, arena, socket, subscribe.last_seq, nowSeconds(app)) catch |err| {
                if (err == error.TooManySubscriptions) {
                    return refuse(app, arena, socket, parsed.channel, .too_many_subscriptions);
                }
                // Closing makes the client reconnect and subscribe again.
                log.warn("snapshot failed: {t}", .{err});
                socket.close();
            };
        },
        .unsubscribe => app.sockets.unsubscribe(parsed.channel, socket),
        .command, .play_on => unreachable,
    }
}

/// Why `parsed` is not honoured whatever the registry says; null when it may go on.
fn refusalOf(parsed: envelope.ClientEnvelope) ?envelope.Notice.Reason {
    const is_lobby = std.mem.eql(u8, parsed.channel, channel.name);
    return switch (parsed.message) {
        .subscribe => if (is_lobby) null else .unknown_channel,
        .unsubscribe => null,
        .command, .play_on => if (is_lobby) .no_commands else .unknown_channel,
    };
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

test "only the lobby is subscribed to, and it takes no commands" {
    const subscribe: envelope.ClientMessage = .{ .subscribe = .{ .last_seq = 0 } };
    const command: envelope.ClientMessage = .{ .command = .{
        .client_id = 1,
        .command = .{ .hold = .{ .unit = 1 } },
    } };
    const lobby: envelope.ClientEnvelope = .{ .channel = "lobby", .seq = 0, .message = subscribe };
    const game: envelope.ClientEnvelope = .{ .channel = "game:7", .seq = 0, .message = subscribe };
    try std.testing.expectEqual(null, refusalOf(lobby));
    try std.testing.expectEqual(.unknown_channel, refusalOf(game));
    try std.testing.expectEqual(.no_commands, refusalOf(.{
        .channel = "lobby",
        .seq = 0,
        .message = command,
    }));
    try std.testing.expectEqual(.unknown_channel, refusalOf(.{
        .channel = "game:7",
        .seq = 0,
        .message = command,
    }));
}

test "a refusal is a notice at seq 0 on the refused channel" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const bytes = try refusalBytes(arena.allocator(), "game:7", .unknown_channel);
    try std.testing.expectEqualStrings(
        \\{"channel":"game:7","seq":0,"type":"refused","payload":{"reason":"unknown_channel"}}
    , bytes);
}
