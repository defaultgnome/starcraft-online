//! What happens on `/ws`. `http.zig` calls `opened`, `received` and `closed` for each socket.
//! A new channel gets its own file and a branch in `received`.

const std = @import("std");
const api = @import("api");
const envelope = @import("envelope");
const App = @import("../App.zig");
const http = @import("../http.zig");
const channel = @import("../lobby/channel.zig");
const sessions = @import("../store/sessions.zig");
const log = std.log.scoped(.hub);

var unknown_channel_logged: std.atomic.Value(bool) = .init(false);
var full_logged: std.atomic.Value(bool) = .init(false);
var per_user_logged: std.atomic.Value(bool) = .init(false);
var rate_logged: std.atomic.Value(bool) = .init(false);

pub fn opened(
    app: *App,
    socket: http.Socket,
    user_id: api.UserId,
    session: sessions.Hash,
) void {
    const presence: channel.Presence = .{ .lobby = &app.lobby, .now_s = nowSeconds(app) };
    const came_online = app.sockets.add(socket, user_id, session, presence) catch |err| {
        switch (err) {
            error.Full => if (!full_logged.swap(true, .monotonic)) {
                log.warn("socket limit reached", .{});
            },
            error.TooManyForUser => if (!per_user_logged.swap(true, .monotonic)) {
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
        if (!rate_logged.swap(true, .monotonic)) {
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
    const is_lobby = std.mem.eql(u8, parsed.channel, channel.name);
    switch (parsed.message) {
        .subscribe => |subscribe| {
            if (!is_lobby) return ignoreUnknown(parsed.channel);
            channel.subscribe(
                app,
                arena.allocator(),
                socket,
                subscribe.last_seq,
                nowSeconds(app),
            ) catch |err| {
                // Closing makes the client reconnect and subscribe again.
                log.warn("snapshot failed: {t}", .{err});
                socket.close();
            };
        },
        // The lobby takes no commands.
        .command => if (is_lobby) socket.close() else ignoreUnknown(parsed.channel),
    }
}

fn ignoreUnknown(name: []const u8) void {
    if (!unknown_channel_logged.swap(true, .monotonic)) log.info("ignoring channel {s}", .{name});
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
