//! The `lobby` channel on `/ws`: what lobby changes mean to each socket. Every edit of the lobby
//! goes through `apply`, which runs it as a step of the registry's channel, under the channel
//! lock: the change and its `seq` are ordered the same way. Lock order is the registry's
//! (channel, registry, lobby). So a lobby edit made over HTTP may wait behind a slow lobby
//! publish, at most `registry.send_ms_max`.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Auth = @import("../auth/Auth.zig");
const http = @import("../http.zig");
const invite = @import("invite.zig");
const Lobby = @import("Lobby.zig");
const registry = @import("../notify/registry.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.lobby);

/// The registry's name for this channel; `App.init` opens it.
pub const name = "lobby";

/// One mutating call of `Lobby`, with its arguments.
pub const Edit = union(enum) {
    create: struct {
        host: api.PublicUser,
        request: api.TableCreate,
        random: [invite.random_len]u8,
        now_s: u32,
        host_online: bool,
        /// Set for a table opened from a saved game.
        resumed: ?api.TableResume = null,
    },
    update: struct {
        table_id: api.TableId,
        user_id: api.UserId,
        request: api.TableCreate,
        verdicts: []const Lobby.Verdict,
    },
    join: struct {
        table_id: api.TableId,
        user: api.PublicUser,
        code: ?[]const u8,
        now_s: u32,
        user_online: bool,
    },
    leave: struct { table_id: api.TableId, user_id: api.UserId },
    set_seat: struct {
        table_id: api.TableId,
        user_id: api.UserId,
        list: ?api.ListSummary,
        fingerprint: u64,
        ready: bool,
    },
    list_changed: struct {
        fits: bool,
        user_id: api.UserId,
        list_id: api.ListId,
        summary: ?api.ListSummary,
        fingerprint: u64,
    },
    evict: api.UserId,
    /// With the time, in seconds.
    prune_one: u32,
    finish_start: struct { table_id: api.TableId, game_id: api.GameId, now_s: u32 },
};

/// Runs `edit` and tells the subscribers what it means to each. Null when nothing changed
/// (`evict` of an unseated user, `prune_one` with nobody to prune). A refusal such as
/// `error.TableFull` passes through, and sends nothing and consumes no `seq`.
pub fn apply(app: *App, arena: Allocator, edit: Edit) !?Lobby.Change {
    var changed: ?Lobby.Change = null;
    const step: Step = .{ .lobby = &app.lobby, .edit = edit, .out = &changed };
    app.sockets.publish(name, arena, step) catch |err| {
        // The edit happened, but the announcement failed: the caller still answers with it.
        if (changed == null) return err;
        log.warn("lobby change not announced: {t}", .{err});
    };
    return changed;
}

/// `apply` for an edit that always changes something.
pub fn applied(app: *App, arena: Allocator, edit: Edit) !Lobby.Change {
    return try apply(app, arena, edit) orelse unreachable;
}

/// Drops players who have been offline too long, and says so.
pub fn prune(app: *App, arena: Allocator, now_s: u32) !void {
    // Bounded: each pass empties a seat.
    for (0..2 * Lobby.tables_max) |_| {
        _ = try apply(app, arena, .{ .prune_one = now_s }) orelse return;
    }
}

/// For one session that just ended: closes its sockets. The seat is the user's, so it goes
/// only once no session is left.
pub fn sessionEnded(
    app: *App,
    arena: Allocator,
    user_id: api.UserId,
    session: *const Auth.Hash,
    now_s: u32,
) !void {
    app.sockets.closeSession(session);
    if (!try app.auth.anyLive(user_id, now_s)) evict(app, arena, user_id);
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
    fits: bool,
) void {
    const edit: Edit = .{ .list_changed = .{
        .fits = fits,
        .user_id = user_id,
        .list_id = list_id,
        .summary = summary,
        .fingerprint = fingerprint,
    } };
    _ = apply(app, arena, edit) catch |err| {
        log.warn("list {d} not updated at its table: {t}", .{ list_id, err });
    };
}

fn evict(app: *App, arena: Allocator, user_id: api.UserId) void {
    _ = apply(app, arena, .{ .evict = user_id }) catch |err| {
        log.warn("user {d} not removed from their table: {t}", .{ user_id, err });
    };
}

/// Tells the two players of a table that its game exists; nobody else hears it.
pub fn tableStarted(
    app: *App,
    arena: Allocator,
    started: api.TableStarted,
    players: [2]api.UserId,
) void {
    const step: StartedStep = .{ .started = started, .players = players };
    app.sockets.publish(name, arena, step) catch |err| {
        log.warn("game {d} not announced: {t}", .{ started.game_id, err });
    };
}

/// A socket that subscribes gets a snapshot at the channel's current `seq`. The lobby keeps no
/// history, so `last_seq` is not needed.
pub fn subscribe(
    app: *App,
    arena: Allocator,
    socket: http.Socket,
    last_seq: u32,
    now_s: u32,
) !void {
    try prune(app, arena, now_s);
    const snapshot: Snapshot = .{ .app = app, .now_s = now_s };
    try app.sockets.subscribe(name, socket, last_seq, arena, snapshot);
}

pub fn broadcastOnline(app: *App, arena: Allocator) void {
    app.sockets.publish(name, arena, OnlineStep{ .sockets = &app.sockets }) catch |err| {
        log.warn("online count not announced: {t}", .{err});
    };
}

fn encode(arena: Allocator, seq: u32, message: api.LobbyMessage) ![]const u8 {
    const wrapped: api.LobbyEnvelope = .{ .channel = name, .seq = seq, .message = message };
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

/// One `Edit` as a publish step: one `Lobby` call, then the encoding.
const Step = struct {
    lobby: *Lobby,
    edit: Edit,
    /// The change, for the caller to answer with.
    out: *?Lobby.Change,

    pub fn run(step: Step, arena: Allocator, seq: u32) !?Messages {
        const change = try step.call(arena) orelse return null;
        step.out.* = change;
        return Messages.init(arena, seq, change) catch |err| {
            // The change stands; only its announcement is lost, and the web refetches.
            log.warn("table {d} not announced: {t}", .{ change.table_id, err });
            return null;
        };
    }

    fn call(step: Step, arena: Allocator) !?Lobby.Change {
        const lobby = step.lobby;
        return switch (step.edit) {
            .create => |a| if (a.resumed) |resumed| try lobby.createResumed(
                arena,
                a.host,
                a.request,
                resumed,
                a.random,
                a.now_s,
                a.host_online,
            ) else try lobby.create(
                arena,
                a.host,
                a.request,
                a.random,
                a.now_s,
                a.host_online,
            ),
            .update => |a| try lobby.update(arena, a.table_id, a.user_id, a.request, a.verdicts),
            .join => |a| try lobby.join(
                arena,
                a.table_id,
                a.user,
                a.code,
                a.now_s,
                a.user_online,
            ),
            .leave => |a| try lobby.leave(arena, a.table_id, a.user_id),
            .set_seat => |a| try lobby.setSeat(
                arena,
                a.table_id,
                a.user_id,
                a.list,
                a.fingerprint,
                a.ready,
            ),
            .list_changed => |a| try lobby.listChanged(
                arena,
                a.user_id,
                a.list_id,
                a.summary,
                a.fingerprint,
                a.fits,
            ),
            .evict => |user_id| try lobby.evict(arena, user_id),
            .prune_one => |now_s| try lobby.pruneOne(arena, now_s),
            .finish_start => |a| lobby.finishStart(a.table_id, a.game_id, a.now_s),
        };
    }
};

/// The online count, read inside the step: channel lock, then registry lock.
const OnlineStep = struct {
    sockets: *registry.Sockets,

    pub fn run(step: OnlineStep, arena: Allocator, seq: u32) !?Everyone {
        const count = step.sockets.onlineCount();
        return .{ .bytes = try encode(arena, seq, .{ .online = .{ .count = count } }) };
    }
};

const StartedStep = struct {
    started: api.TableStarted,
    players: [2]api.UserId,

    pub fn run(step: StartedStep, arena: Allocator, seq: u32) !?Players {
        const bytes = try encode(arena, seq, .{ .table_started = step.started });
        return .{ .bytes = bytes, .players = step.players };
    }
};

/// What a subscriber is sent: the lobby as the viewer sees it, at the channel's `seq`.
const Snapshot = struct {
    app: *App,
    now_s: u32,

    pub fn catchUp(
        snapshot: Snapshot,
        arena: Allocator,
        user_id: api.UserId,
        _: u32,
        seq: u32,
    ) ![]const u8 {
        const app = snapshot.app;
        return encode(arena, seq, .{ .snapshot = .{
            .tables = try app.lobby.listVisible(arena, user_id),
            .online_count = app.sockets.onlineCount(),
            .started = app.lobby.startedFor(user_id, snapshot.now_s),
        } });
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

/// For the two players of one table only.
const Players = struct {
    bytes: []const u8,
    players: [2]api.UserId,

    pub fn bytesFor(players: Players, user_id: api.UserId) ?[]const u8 {
        for (players.players) |player| {
            if (player == user_id) return players.bytes;
        }
        return null;
    }
};

const test_request: api.TableCreate = .{ .name = "Table", .settings = .{
    .limits = .{ .scale = .skirmish },
    .clock_minutes = null,
    .private = false,
    .ranked = false,
    .map = .hollowmere_divide,
} };

fn testUser(id: api.UserId) api.PublicUser {
    return .{ .id = id, .username = "Mira", .icon_id = 0, .deleted = false, .guest = false };
}

fn lobbySeq(app: *App) u32 {
    for (app.sockets.channels) |channel| {
        const held = channel.name orelse continue;
        if (std.mem.eql(u8, held.slice(), name)) return channel.seq;
    }
    unreachable;
}

test "an edit consumes a seq; a refused edit or no change does not" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const app = try App.createForTest();
    defer app.destroyForTest();
    const create: Edit = .{ .create = .{
        .host = testUser(1),
        .request = test_request,
        .random = @splat(0),
        .now_s = 0,
        .host_online = true,
    } };
    const table_id = (try applied(app, arena.allocator(), create)).table_id;
    try std.testing.expectEqual(@as(u32, 1), lobbySeq(app));
    const again = apply(app, arena.allocator(), create);
    try std.testing.expectError(error.AlreadySeated, again);
    const join: Edit = .{ .join = .{
        .table_id = table_id,
        .user = testUser(2),
        .code = null,
        .now_s = 0,
        .user_online = true,
    } };
    _ = try applied(app, arena.allocator(), join);
    const third = apply(app, arena.allocator(), .{ .join = .{
        .table_id = table_id,
        .user = testUser(3),
        .code = null,
        .now_s = 0,
        .user_online = true,
    } });
    try std.testing.expectError(error.TableFull, third);
    try std.testing.expectEqual(@as(?Lobby.Change, null), try apply(app, arena.allocator(), .{
        .evict = 9,
    }));
    try std.testing.expectEqual(@as(u32, 2), lobbySeq(app));
}

test "a subscriber's snapshot carries the channel's seq and the tables it may see" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const app = try App.createForTest();
    defer app.destroyForTest();
    _ = try applied(app, arena.allocator(), .{ .create = .{
        .host = testUser(1),
        .request = test_request,
        .random = @splat(0),
        .now_s = 0,
        .host_online = true,
    } });
    const snapshot: Snapshot = .{ .app = app, .now_s = 0 };
    const bytes = try snapshot.catchUp(arena.allocator(), 5, 0, lobbySeq(app));
    const parsed = try std.json.parseFromSliceLeaky(
        std.json.Value,
        arena.allocator(),
        bytes,
        .{},
    );
    try std.testing.expectEqualStrings("snapshot", parsed.object.get("type").?.string);
    try std.testing.expectEqual(@as(i64, 1), parsed.object.get("seq").?.integer);
    const tables = parsed.object.get("payload").?.object.get("tables").?.array;
    try std.testing.expectEqual(@as(usize, 1), tables.items.len);
}

test "a snapshot carries the viewer's table that started lately, then forgets it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const app = try App.createForTest();
    defer app.destroyForTest();
    const allocator = arena.allocator();
    const table = try app.lobby.create(allocator, testUser(1), test_request, @splat(0), 0, true);
    _ = try app.lobby.join(arena.allocator(), table.table_id, testUser(2), null, 0, true);
    for ([_]api.UserId{ 1, 2 }) |user_id| {
        const list: api.ListSummary = .{
            .id = user_id,
            .name = "Rush",
            .faction = .terran,
            .limits = .{ .scale = .skirmish },
            .minerals = 90,
        };
        _ = try app.lobby.setSeat(arena.allocator(), table.table_id, user_id, list, 0, false);
        _ = try app.lobby.setSeat(arena.allocator(), table.table_id, user_id, list, 0, true);
    }
    _ = try app.lobby.beginStart(table.table_id, 1);
    _ = try applied(app, arena.allocator(), .{ .finish_start = .{
        .table_id = table.table_id,
        .game_id = 9,
        .now_s = 100,
    } });
    const kept = [_]u32{ 100, 100 + Lobby.start_kept_s };
    for (kept) |now_s| {
        const snapshot: Snapshot = .{ .app = app, .now_s = now_s };
        const bytes = try snapshot.catchUp(arena.allocator(), 2, 0, 0);
        const parsed = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{});
        const started = parsed.object.get("payload").?.object.get("started").?.object;
        try std.testing.expectEqual(@as(i64, 9), started.get("game_id").?.integer);
    }
    const late: Snapshot = .{ .app = app, .now_s = 101 + Lobby.start_kept_s };
    const bytes = try late.catchUp(arena.allocator(), 2, 0, 0);
    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), bytes, .{});
    try std.testing.expect(parsed.object.get("payload").?.object.get("started").? == .null);
}

test "a started table is announced to its two players only" {
    const players: Players = .{ .bytes = "started", .players = .{ 4, 7 } };
    try std.testing.expectEqualStrings("started", players.bytesFor(4).?);
    try std.testing.expectEqualStrings("started", players.bytesFor(7).?);
    try std.testing.expectEqual(@as(?[]const u8, null), players.bytesFor(5));
}

test "logging out one of two sessions keeps the seat; the last one gives it up" {
    const users = @import("../store/users.zig");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const app = try App.createForTest();
    defer app.destroyForTest();
    const id = try users.insert(&app.store, .{ .username = "Mira" }, 0);
    const first = (try app.auth.createSession(id, null, 0)).?;
    const second = (try app.auth.createSession(id, null, 0)).?;
    const host = try users.publicUser(&app.store, arena.allocator(), id);
    _ = try app.lobby.create(arena.allocator(), host, test_request, @splat(0), 0, true);
    for ([_]Auth.Token{ first, second }, [_]usize{ 1, 0 }) |token, tables_left| {
        try app.auth.endSession(&token);
        const hash = Auth.tokenHash(&token).?;
        try sessionEnded(app, arena.allocator(), id, &hash, 1);
        const tables = try app.lobby.listVisible(arena.allocator(), id);
        try std.testing.expectEqual(tables_left, tables.len);
    }
}
