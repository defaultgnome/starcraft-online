//! What happens on `/ws`, and what the server pushes there. `http.zig` calls `opened`,
//! `received` and `closed` for each socket. A new channel gets a branch in `received`.

const std = @import("std");
const api = @import("api");
const envelope = @import("envelope");
const App = @import("../App.zig");
const http = @import("../http.zig");
const Lobby = @import("../lobby/Lobby.zig");
const sessions = @import("../store/sessions.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.hub);

var unknown_channel_logged: std.atomic.Value(bool) = .init(false);
var full_logged: std.atomic.Value(bool) = .init(false);

pub fn opened(
    app: *App,
    socket: http.Socket,
    user_id: api.UserId,
    session: sessions.Hash,
) void {
    const presence: Presence = .{ .lobby = &app.lobby, .now_s = nowSeconds(app) };
    const came_online = app.notifier.sockets.add(socket, user_id, session, presence) catch |err| {
        switch (err) {
            error.Full => if (!full_logged.swap(true, .monotonic)) {
                log.warn("socket limit reached", .{});
            },
            error.TooManyForUser => log.debug("user {d} has too many sockets", .{user_id}),
        }
        return socket.close();
    };
    // Checked again now that `signedOut` can see the socket: the session may have ended
    // since the upgrade was allowed.
    if (!sessionLive(app, &session)) return socket.close();
    if (!came_online) return;
    var arena = std.heap.ArenaAllocator.init(app.gpa);
    defer arena.deinit();
    broadcastOnline(app, arena.allocator());
}

fn sessionLive(app: *App, session: *const sessions.Hash) bool {
    const found = sessions.verify(&app.store, session, nowSeconds(app)) catch |err| {
        log.warn("session not rechecked: {t}", .{err});
        return false;
    };
    return found != null;
}

pub fn received(app: *App, socket: http.Socket, text: []const u8) void {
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
    if (!std.mem.eql(u8, parsed.channel, "lobby")) {
        if (!unknown_channel_logged.swap(true, .monotonic)) {
            log.info("ignoring channel {s}", .{parsed.channel});
        }
        return;
    }
    switch (parsed.message) {
        .subscribe => subscribeLobby(app, arena.allocator(), socket) catch |err| {
            // Closing makes the client reconnect and subscribe again.
            log.warn("snapshot failed: {t}", .{err});
            socket.close();
        },
        // The lobby takes no commands.
        .command => socket.close(),
    }
}

/// Also called for a socket `opened` never saw: the upgrade can fail in between.
pub fn closed(app: *App, socket: http.Socket) void {
    const now_s = nowSeconds(app);
    const presence: Presence = .{ .lobby = &app.lobby, .now_s = now_s };
    const removed = app.notifier.sockets.remove(socket, presence) orelse return;
    var arena = std.heap.ArenaAllocator.init(app.gpa);
    defer arena.deinit();
    if (removed.last) broadcastOnline(app, arena.allocator());
    prune(app, arena.allocator(), now_s) catch |err| log.warn("prune failed: {t}", .{err});
}

/// Marks players back or away. The registry calls it under its lock, so a reconnect cannot
/// fall between a socket's removal and its user being marked away.
const Presence = struct {
    lobby: *Lobby,
    now_s: u32,

    pub fn back(presence: Presence, user_id: api.UserId) void {
        presence.lobby.userBack(user_id);
    }

    pub fn gone(presence: Presence, user_id: api.UserId) void {
        presence.lobby.userGone(user_id, presence.now_s);
    }
};

/// Drops players who have been offline too long, and says so.
pub fn prune(app: *App, arena: Allocator, now_s: u32) !void {
    // Bounded: each pass empties a seat.
    for (0..2 * Lobby.tables_max) |_| {
        const change = try app.lobby.pruneOne(arena, now_s) orelse return;
        publish(app, arena, change);
    }
}

/// For one session that just ended: closes its sockets. The seat is the user's, so it goes
/// only once no session is left.
pub fn sessionEnded(
    app: *App,
    arena: Allocator,
    user_id: api.UserId,
    session: *const sessions.Hash,
    now_s: u32,
) !void {
    app.notifier.sockets.closeSession(session);
    if (!try sessions.anyLive(&app.store, user_id, now_s)) evict(app, arena, user_id);
}

/// For a user whose sessions just ended: closes their sockets and gives up their seat. A
/// browser still signed in reconnects.
pub fn signedOut(app: *App, arena: Allocator, user_id: api.UserId) void {
    app.notifier.sockets.closeUser(user_id);
    evict(app, arena, user_id);
}

fn evict(app: *App, arena: Allocator, user_id: api.UserId) void {
    const evicted = app.lobby.evict(arena, user_id) catch |err| {
        log.warn("user {d} not removed from their table: {t}", .{ user_id, err });
        return;
    };
    if (evicted) |change| publish(app, arena, change);
}

/// Tells each lobby subscriber what `change` means to them. The change has already happened,
/// so a failure is logged rather than returned.
// ponytail: two changes at once may arrive out of order; the web refetches, so it settles.
pub fn publish(app: *App, arena: Allocator, change: Lobby.Change) void {
    const seq = app.notifier.sockets.nextSeq();
    const messages = Messages.init(arena, seq, change) catch |err| {
        log.warn("table {d} not announced: {t}", .{ change.table_id, err });
        return;
    };
    app.notifier.sockets.sendToLobby(messages);
}

pub fn tableStarted(
    app: *App,
    arena: Allocator,
    user_id: api.UserId,
    started: api.TableStarted,
) void {
    const seq = app.notifier.sockets.nextSeq();
    const bytes = encode(arena, seq, .{ .table_started = started }) catch |err| {
        log.warn("game {d} not announced: {t}", .{ started.game_id, err });
        return;
    };
    app.notifier.sockets.sendToUser(user_id, bytes);
}

/// One change, encoded once for each audience.
const Messages = struct {
    change: Lobby.Change,
    seated: ?[]const u8,
    public: ?[]const u8,
    removed: []const u8,

    fn init(arena: Allocator, seq: u32, change: Lobby.Change) !Messages {
        const removed: api.LobbyMessage = .{ .table_removed = .{ .table_id = change.table_id } };
        var messages: Messages = .{
            .change = change,
            .seated = null,
            .public = null,
            .removed = try encode(arena, seq, removed),
        };
        var table = change.table orelse return messages;
        messages.seated = try encode(arena, seq, .{ .table_upserted = .{ .table = table } });
        table.invite_code = null;
        messages.public = try encode(arena, seq, .{ .table_upserted = .{ .table = table } });
        return messages;
    }

    pub fn bytesFor(messages: Messages, user_id: api.UserId) ?[]const u8 {
        return switch (messages.change.audienceOf(user_id)) {
            .seated => messages.seated,
            .public => messages.public,
            .removed => messages.removed,
            .nothing => null,
        };
    }
};

const Everyone = struct {
    bytes: []const u8,

    pub fn bytesFor(everyone: Everyone, _: api.UserId) ?[]const u8 {
        return everyone.bytes;
    }
};

fn subscribeLobby(app: *App, arena: Allocator, socket: http.Socket) !void {
    // Subscribed before the snapshot is built, so no change falls between the two.
    const user_id = app.notifier.sockets.subscribeLobby(socket) orelse return;
    try prune(app, arena, nowSeconds(app));
    const bytes = try encode(arena, app.notifier.sockets.nextSeq(), .{ .snapshot = .{
        .tables = try app.lobby.listVisible(arena, user_id),
        .online_count = app.notifier.sockets.onlineCount(),
    } });
    app.notifier.sockets.sendToSocket(socket, bytes);
}

fn broadcastOnline(app: *App, arena: Allocator) void {
    const seq = app.notifier.sockets.nextSeq();
    const count = app.notifier.sockets.onlineCount();
    const bytes = encode(arena, seq, .{ .online = .{ .count = count } }) catch |err| {
        log.warn("online count not announced: {t}", .{err});
        return;
    };
    app.notifier.sockets.sendToLobby(Everyone{ .bytes = bytes });
}

fn encode(arena: Allocator, seq: u32, message: api.LobbyMessage) ![]const u8 {
    const wrapped: api.LobbyEnvelope = .{ .channel = "lobby", .seq = seq, .message = message };
    return std.json.Stringify.valueAlloc(arena, wrapped, .{});
}

fn nowSeconds(app: *App) u32 {
    return @intCast(std.Io.Clock.real.now(app.io).toSeconds());
}
