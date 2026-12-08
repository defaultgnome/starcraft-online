//! The `lobby` channel on `/ws`: what lobby changes mean to each socket. Lock order is the
//! registry's, then the lobby's: `Presence` is the only place both are held.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Auth = @import("../auth/Auth.zig");
const http = @import("../http.zig");
const Lobby = @import("Lobby.zig");
const sessions = @import("../store/sessions.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.lobby);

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
    app.sockets.closeSession(session);
    if (!try sessions.anyLive(&app.store, user_id, now_s)) evict(app, arena, user_id);
}

/// For a user whose sessions just ended: closes their sockets and gives up their seat. A
/// browser still signed in reconnects.
pub fn signedOut(app: *App, arena: Allocator, user_id: api.UserId) void {
    app.sockets.closeUser(user_id);
    evict(app, arena, user_id);
}

/// A user's list was edited (`summary` null: deleted): a table that had it chosen changes.
pub fn listChanged(
    app: *App,
    arena: Allocator,
    user_id: api.UserId,
    list_id: api.ListId,
    summary: ?api.ListSummary,
    fingerprint: u64,
) void {
    const lobby = &app.lobby;
    const changed = lobby.listChanged(arena, user_id, list_id, summary, fingerprint) catch |err| {
        log.warn("list {d} not updated at its table: {t}", .{ list_id, err });
        return;
    };
    if (changed) |change| publish(app, arena, change);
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
    const seq = app.sockets.nextSeq();
    const messages = Messages.init(arena, seq, change) catch |err| {
        log.warn("table {d} not announced: {t}", .{ change.table_id, err });
        return;
    };
    app.sockets.sendToLobby(messages);
}

pub fn tableStarted(
    app: *App,
    arena: Allocator,
    user_id: api.UserId,
    started: api.TableStarted,
) void {
    const seq = app.sockets.nextSeq();
    const bytes = encode(arena, seq, .{ .table_started = started }) catch |err| {
        log.warn("game {d} not announced: {t}", .{ started.game_id, err });
        return;
    };
    app.sockets.sendToUser(user_id, bytes);
}

pub fn subscribe(app: *App, arena: Allocator, socket: http.Socket, now_s: u32) !void {
    // Subscribed before the snapshot is built, so no change falls between the two.
    const user_id = app.sockets.subscribeLobby(socket) orelse return;
    try prune(app, arena, now_s);
    const bytes = try encode(arena, app.sockets.nextSeq(), .{ .snapshot = .{
        .tables = try app.lobby.listVisible(arena, user_id),
        .online_count = app.sockets.onlineCount(),
    } });
    app.sockets.sendToSocket(socket, bytes);
}

pub fn broadcastOnline(app: *App, arena: Allocator) void {
    const seq = app.sockets.nextSeq();
    const count = app.sockets.onlineCount();
    const bytes = encode(arena, seq, .{ .online = .{ .count = count } }) catch |err| {
        log.warn("online count not announced: {t}", .{err});
        return;
    };
    app.sockets.sendToLobby(Everyone{ .bytes = bytes });
}

fn encode(arena: Allocator, seq: u32, message: api.LobbyMessage) ![]const u8 {
    const wrapped: api.LobbyEnvelope = .{ .channel = "lobby", .seq = seq, .message = message };
    return std.json.Stringify.valueAlloc(arena, wrapped, .{});
}

/// Marks players back or away. The registry calls it under its lock, so a reconnect cannot
/// fall between a socket's removal and its user being marked away.
pub const Presence = struct {
    lobby: *Lobby,
    now_s: u32,

    pub fn back(presence: Presence, user_id: api.UserId) void {
        presence.lobby.userBack(user_id);
    }

    pub fn gone(presence: Presence, user_id: api.UserId) void {
        presence.lobby.userGone(user_id, presence.now_s);
    }
};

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

test "logging out one of two sessions keeps the seat; the last one gives it up" {
    const users = @import("../store/users.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var app: App = undefined;
    try app.initForTest();
    defer app.deinit();
    const id = try users.insert(&app.store, .{ .username = "Mira" }, 0);
    const first = (try app.auth.createSession(id, null, 0)).?;
    const second = (try app.auth.createSession(id, null, 0)).?;
    const host = try users.publicUser(&app.store, arena.allocator(), id);
    const request: api.TableCreate = .{ .name = "Table", .settings = .{
        .scale = .skirmish,
        .minerals_limit = 1000,
        .clock_minutes = null,
        .private = false,
        .ranked = false,
        .map = .ashfall_ruins,
    } };
    _ = try app.lobby.create(arena.allocator(), host, request, @splat(0), 0, true);
    for ([_]Auth.Token{ first, second }, [_]usize{ 1, 0 }) |token, tables_left| {
        try app.auth.endSession(&token);
        const hash = Auth.tokenHash(&token).?;
        try sessionEnded(&app, arena.allocator(), id, &hash, 1);
        const tables = try app.lobby.listVisible(arena.allocator(), id);
        try std.testing.expectEqual(tables_left, tables.len);
    }
}
