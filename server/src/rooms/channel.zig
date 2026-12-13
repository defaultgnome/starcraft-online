//! The `game:<id>` channels on `/ws`: what a room's changes mean to each socket. Every use of a
//! room is a step of its channel, under the channel lock, so state changes and `seq`s are
//! ordered the same way.
//!
//! `app` is the `App`, or in tests anything with its `io`, `sockets` and `rooms`.

const std = @import("std");
const api = @import("api");
const engine = @import("engine");
const envelope = @import("envelope");
const account_store = @import("../auth/account_store.zig");
const games = @import("../games/access.zig");
const Room = @import("Room.zig");
const RoomHost = @import("RoomHost.zig");
const Allocator = std.mem.Allocator;
const Reason = envelope.ServerMessage.Reject.Reason;
const log = std.log.scoped(.rooms);

/// ms between two looks at the clocks.
const room_tick_ms = 1000;
/// Soft limit, s: an unwatched room leaves memory after this; it loads again when asked.
const room_idle_s_max = 30 * 60;

/// Sends the socket the game as its user sees it now, and follows the channel. Nothing is
/// caught up by events, so `last_seq` is not needed.
pub fn subscribe(
    app: anytype,
    arena: Allocator,
    socket: anytype,
    game_id: api.GameId,
    last_seq: u32,
    now_ms: i64,
) !void {
    try app.rooms.ensure(&app.sockets, game_id, seconds(now_ms));
    const name: RoomHost.ChannelName = .of(game_id);
    const snapshot: Snapshot = .{ .rooms = &app.rooms, .game_id = game_id, .now_ms = now_ms };
    app.sockets.subscribe(name.slice(), socket, last_seq, arena, snapshot) catch |err| {
        if (err != error.UnknownChannel) return err;
        // Unloaded as idle in between: it loads again, once.
        try app.rooms.ensure(&app.sockets, game_id, seconds(now_ms));
        try app.sockets.subscribe(name.slice(), socket, last_seq, arena, snapshot);
    };
}

/// A player's command. A refusal goes to its socket alone, at `seq` 0.
pub fn command(
    app: anytype,
    arena: Allocator,
    socket: anytype,
    game_id: api.GameId,
    client_id: u32,
    asked: engine.Command,
    now_ms: i64,
) !void {
    const user_id = app.sockets.userOf(socket) orelse return;
    try app.rooms.ensure(&app.sockets, game_id, seconds(now_ms));
    // So a clock that just ran out is recorded, and announced, before the command is judged.
    tickOne(app, arena, game_id, now_ms);
    const refusal = send(app, arena, game_id, user_id, client_id, asked, now_ms);
    if (refusal) |reason| reject(app, arena, socket, game_id, client_id, reason);
}

/// What a seated player asks of the room itself, not of the engine.
pub const Agreement = union(enum) { play_on, save: envelope.ClientMessage.Save, review_ok };

/// This player agrees: to play on after a loss on time, to save the game, or to end the score
/// review.
pub fn agree(
    app: anytype,
    arena: Allocator,
    socket: anytype,
    game_id: api.GameId,
    agreement: Agreement,
    now_ms: i64,
) !void {
    const user_id = app.sockets.userOf(socket) orelse return;
    try app.rooms.ensure(&app.sockets, game_id, seconds(now_ms));
    var refusal: ?Reason = null;
    var failed = false;
    publish(app, arena, game_id, AgreeStep{
        .agreement = agreement,
        .rooms = &app.rooms,
        .game_id = game_id,
        .user_id = user_id,
        .now_ms = now_ms,
        .refusal = &refusal,
        .failed = &failed,
    });
    if (failed) drop(app, game_id);
    // Neither message has a `client_id`.
    if (refusal) |reason| reject(app, arena, socket, game_id, 0, reason);
}

/// Records clocks and score reviews that ran out, and lets idle rooms go.
pub fn tick(app: anytype, arena: Allocator, now_ms: i64) void {
    var buffer: [RoomHost.rooms_max]api.GameId = undefined;
    for (app.rooms.loadedIds(&buffer)) |game_id| {
        tickOne(app, arena, game_id, now_ms);
        var idle = false;
        publish(app, arena, game_id, IdleStep{
            .rooms = &app.rooms,
            .game_id = game_id,
            .now_s = seconds(now_ms),
            .idle = &idle,
        });
        if (idle) app.rooms.unloadUnwatched(&app.sockets, game_id);
    }
}

/// Every running clock pauses until its room loads again.
pub fn shutdown(app: anytype, arena: Allocator, now_ms: i64) void {
    var buffer: [RoomHost.rooms_max]api.GameId = undefined;
    for (app.rooms.loadedIds(&buffer)) |game_id| {
        publish(app, arena, game_id, PauseStep{
            .rooms = &app.rooms,
            .game_id = game_id,
            .now_s = seconds(now_ms),
        });
    }
}

/// Deletes the account, which concedes its games in the store (one transaction: a failed delete
/// concedes nothing). First each loaded room of the user's is closed, so it takes no command
/// while the store changes under it; then every such room is dropped, whether the delete worked
/// or not, so it reloads from the store and its subscribers reconnect to what is stored.
pub fn deleteAccount(app: anytype, arena: Allocator, user_id: api.UserId, now_s: u32) !void {
    // A clock that ran out while a game was unloaded is recorded when it loads, so the concede
    // below, which skips finished games, cannot give the win to the player who flagged.
    for (try games.liveTimedGamesOf(app.rooms.store, arena, user_id)) |game_id| {
        try app.rooms.ensure(&app.sockets, game_id, now_s);
    }
    var buffer: [RoomHost.rooms_max]api.GameId = undefined;
    const closed = closeRooms(app, arena, user_id, &buffer);
    const deleted = account_store.deleteAccount(app.rooms.store, user_id, now_s);
    for (closed) |game_id| drop(app, game_id);
    try deleted;
    dropClosed(app, arena, user_id);
}

/// Closes each loaded room that seats the user and is not over: it refuses commands from now on.
/// Returns those rooms; the caller drops them (a closed room that stayed would misreport the
/// stored game).
pub fn closeRooms(
    app: anytype,
    arena: Allocator,
    user_id: api.UserId,
    buffer: *[RoomHost.rooms_max]api.GameId,
) []const api.GameId {
    var ids: [RoomHost.rooms_max]api.GameId = undefined;
    var count: usize = 0;
    for (app.rooms.settledIds(&ids)) |game_id| {
        var closed = false;
        publish(app, arena, game_id, CloseStep{
            .rooms = &app.rooms,
            .game_id = game_id,
            .user_id = user_id,
            .closed = &closed,
        });
        if (!closed) continue;
        buffer[count] = game_id;
        count += 1;
    }
    return buffer[0..count];
}

/// Drops each room of the user's that the store closed behind its back.
fn dropClosed(app: anytype, arena: Allocator, user_id: api.UserId) void {
    var buffer: [RoomHost.rooms_max]api.GameId = undefined;
    for (app.rooms.settledIds(&buffer)) |game_id| {
        var stale = false;
        publish(app, arena, game_id, StaleStep{
            .rooms = &app.rooms,
            .game_id = game_id,
            .user_id = user_id,
            .stale = &stale,
        });
        if (stale) drop(app, game_id);
    }
}

/// The server's ticker thread, until `stopping`.
pub fn runTicker(app: anytype, stopping: *std.atomic.Value(bool)) void {
    var arena: std.heap.ArenaAllocator = .init(app.gpa);
    defer arena.deinit();
    while (!stopping.load(.acquire)) {
        app.io.sleep(.fromMilliseconds(room_tick_ms), .awake) catch |err| {
            log.warn("the room ticker stops: {t}", .{err});
            return;
        };
        tick(app, arena.allocator(), std.Io.Clock.real.now(app.io).toMilliseconds());
        _ = arena.reset(.retain_capacity);
    }
}

/// One command as a step; why it was refused, or null.
fn send(
    app: anytype,
    arena: Allocator,
    game_id: api.GameId,
    user_id: api.UserId,
    client_id: u32,
    asked: engine.Command,
    now_ms: i64,
) ?Reason {
    var refusal: ?Reason = null;
    var failed = false;
    publish(app, arena, game_id, CommandStep{
        .rooms = &app.rooms,
        .game_id = game_id,
        .user_id = user_id,
        .client_id = client_id,
        .asked = asked,
        .now_ms = now_ms,
        .refusal = &refusal,
        .failed = &failed,
    });
    if (failed) drop(app, game_id);
    return refusal;
}

fn tickOne(app: anytype, arena: Allocator, game_id: api.GameId, now_ms: i64) void {
    var failed = false;
    publish(app, arena, game_id, TickStep{
        .rooms = &app.rooms,
        .game_id = game_id,
        .now_ms = now_ms,
        .failed = &failed,
    });
    if (failed) drop(app, game_id);
}

fn publish(app: anytype, arena: Allocator, game_id: api.GameId, step: anytype) void {
    const name: RoomHost.ChannelName = .of(game_id);
    app.sockets.publish(name.slice(), arena, step) catch |err| {
        log.warn("game {d}: not announced: {t}", .{ game_id, err });
    };
}

/// A room that may be ahead of its log or of its subscribers: they are disconnected, players
/// and spectators alike, so they reconnect to a room rebuilt from the log.
fn drop(app: anytype, game_id: api.GameId) void {
    const name: RoomHost.ChannelName = .of(game_id);
    app.sockets.closeSubscribers(name.slice());
    app.rooms.unload(&app.sockets, game_id);
}

fn reject(
    app: anytype,
    arena: Allocator,
    socket: anytype,
    game_id: api.GameId,
    client_id: u32,
    reason: Reason,
) void {
    const message: envelope.ServerMessage = .{
        .reject = .{ .client_id = client_id, .reason = reason },
    };
    const bytes = encode(arena, game_id, 0, message) catch |err| {
        log.warn("game {d}: refusal not encoded: {t}", .{ game_id, err });
        return;
    };
    app.sockets.sendTo(socket, bytes);
}

fn encode(
    arena: Allocator,
    game_id: api.GameId,
    seq: u32,
    message: envelope.ServerMessage,
) ![]const u8 {
    const name: RoomHost.ChannelName = .of(game_id);
    const wrapped: envelope.ServerEnvelope = .{
        .channel = name.slice(),
        .seq = seq,
        .message = message,
    };
    return std.json.Stringify.valueAlloc(arena, wrapped, .{});
}

fn seconds(now_ms: i64) u32 {
    return @intCast(@divFloor(now_ms, std.time.ms_per_s));
}

const Snapshot = struct {
    rooms: *RoomHost,
    game_id: api.GameId,
    now_ms: i64,

    pub fn catchUp(
        snapshot: Snapshot,
        arena: Allocator,
        user_id: api.UserId,
        _: u32,
        seq: u32,
    ) ![]const u8 {
        const room = snapshot.rooms.locate(snapshot.game_id) orelse return error.RoomGone;
        if (room.dead) return error.RoomGone;
        return encode(arena, snapshot.game_id, seq, .{ .view = .{
            .view = try room.viewFor(arena, room.seatOf(user_id)),
            .room = room.status(snapshot.now_ms),
        } });
    }
};

/// One message for every subscriber.
const Same = struct {
    bytes: []const u8,

    pub fn bytesFor(same: Same, _: api.UserId) ?[]const u8 {
        return same.bytes;
    }
};

/// The `events` of one command: each seat and the spectators have their own State hash, and
/// the sender's copies carry the `ack`.
const Events = struct {
    players: [2]api.UserId,
    sender: api.UserId,
    /// Seat 0, seat 1, spectator.
    plain: [3][]const u8,
    acked: []const u8,

    pub fn bytesFor(events: Events, user_id: api.UserId) ?[]const u8 {
        if (user_id == events.sender) return events.acked;
        for (events.players, events.plain[0..2]) |player, bytes| {
            if (player == user_id) return bytes;
        }
        return events.plain[2];
    }

    fn init(
        arena: Allocator,
        room: *const Room,
        seq: u32,
        events: []const engine.Event,
        step: CommandStep,
    ) !Events {
        const status = room.status(step.now_ms);
        const sender_seat = room.seatOf(step.user_id);
        var result: Events = .{
            .players = room.players,
            .sender = step.user_id,
            .plain = undefined,
            .acked = &.{},
        };
        for ([_]?engine.PlayerId{ 0, 1, null }, &result.plain) |seat, *bytes| {
            const seen = try room.viewFor(arena, seat);
            var message: envelope.ServerMessage = .{ .events = .{
                .events = events,
                .hash = try room.hashFor(arena, seat),
                .effect_options = seen.effect_options,
                .choice_options = seen.choice_options,
                .room = status,
            } };
            bytes.* = try encode(arena, room.game_id, seq, message);
            if (seat != sender_seat) continue;
            message.events.ack = step.client_id;
            result.acked = try encode(arena, room.game_id, seq, message);
        }
        return result;
    }
};

const CommandStep = struct {
    rooms: *RoomHost,
    game_id: api.GameId,
    user_id: api.UserId,
    client_id: u32,
    asked: engine.Command,
    now_ms: i64,
    refusal: *?Reason,
    failed: *bool,

    pub fn run(step: CommandStep, arena: Allocator, seq: u32) !?Events {
        const room = step.rooms.locate(step.game_id) orelse {
            step.refusal.* = .{ .room = .unavailable };
            return null;
        };
        const now_s = seconds(step.now_ms);
        const outcome = room.command(arena, now_s, step.user_id, step.asked) catch |err| {
            return step.fail(err);
        };
        switch (outcome) {
            .rejected => |reason| {
                step.refusal.* = reason;
                return null;
            },
            .accepted => |events| return Events.init(arena, room, seq, events, step) catch |err| {
                // Logged, but nobody will hear of it.
                room.dead = true;
                return step.fail(err);
            },
        }
    }

    fn fail(step: CommandStep, err: anyerror) ?Events {
        log.warn("game {d}: a command was lost: {t}", .{ step.game_id, err });
        step.failed.* = true;
        step.refusal.* = .{ .room = .unavailable };
        return null;
    }
};

const AgreeStep = struct {
    agreement: Agreement,
    rooms: *RoomHost,
    game_id: api.GameId,
    user_id: api.UserId,
    now_ms: i64,
    refusal: *?Reason,
    failed: *bool,

    pub fn run(step: AgreeStep, arena: Allocator, seq: u32) !?Same {
        const room = step.rooms.locate(step.game_id) orelse {
            step.refusal.* = .{ .room = .unavailable };
            return null;
        };
        const now_s = seconds(step.now_ms);
        const taken = switch (step.agreement) {
            .play_on => room.playOn(now_s, step.user_id),
            .save => |ask| room.save(now_s, step.user_id, ask),
            .review_ok => room.reviewOk(now_s, step.user_id),
        };
        step.refusal.* = taken catch |err| {
            log.warn("game {d}: {t} was lost: {t}", .{ step.game_id, step.agreement, err });
            step.failed.* = true;
            step.refusal.* = .{ .room = .unavailable };
            return null;
        };
        if (step.refusal.* != null) return null;
        return roomChanged(arena, room, seq, step.now_ms) catch |err| {
            // Logged, but nobody will hear of it.
            room.dead = true;
            log.warn("game {d}: not announced: {t}", .{ step.game_id, err });
            step.failed.* = true;
            step.refusal.* = .{ .room = .unavailable };
            return null;
        };
    }
};

const TickStep = struct {
    rooms: *RoomHost,
    game_id: api.GameId,
    now_ms: i64,
    failed: *bool,

    pub fn run(step: TickStep, arena: Allocator, seq: u32) !?Same {
        const room = step.rooms.locate(step.game_id) orelse return null;
        const changed = room.tick(step.now_ms, seconds(step.now_ms)) catch |err| {
            log.warn("game {d}: the room change was not recorded: {t}", .{ step.game_id, err });
            step.failed.* = true;
            return null;
        };
        if (!changed) return null;
        return roomChanged(arena, room, seq, step.now_ms) catch |err| {
            room.dead = true;
            log.warn("game {d}: the room change was not announced: {t}", .{ step.game_id, err });
            step.failed.* = true;
            return null;
        };
    }
};

const IdleStep = struct {
    rooms: *RoomHost,
    game_id: api.GameId,
    now_s: u32,
    idle: *bool,

    pub fn run(step: IdleStep, _: Allocator, _: u32) !?Same {
        const room = step.rooms.locate(step.game_id) orelse return null;
        const since_s = room.idle_since_s.load(.monotonic);
        step.idle.* = since_s != 0 and step.now_s -| since_s > room_idle_s_max;
        return null;
    }
};

const CloseStep = struct {
    rooms: *RoomHost,
    game_id: api.GameId,
    user_id: api.UserId,
    closed: *bool,

    pub fn run(step: CloseStep, _: Allocator, _: u32) !?Same {
        const room = step.rooms.locate(step.game_id) orelse return null;
        if (room.seatOf(step.user_id) == null or room.isOver()) return null;
        room.closed = true;
        step.closed.* = true;
        return null;
    }
};

const StaleStep = struct {
    rooms: *RoomHost,
    game_id: api.GameId,
    user_id: api.UserId,
    stale: *bool,

    pub fn run(step: StaleStep, arena: Allocator, _: u32) !?Same {
        const room = step.rooms.locate(step.game_id) orelse return null;
        if (room.seatOf(step.user_id) == null) return null;
        // A room that is over for good already says so; a saved one still offers Resume.
        if (room.isOver() and !room.saved) return null;
        const stored = try games.loadForRoom(step.rooms.store, arena, step.game_id);
        step.stale.* = if (stored) |game| game.status == .finished else false;
        return null;
    }
};

const PauseStep = struct {
    rooms: *RoomHost,
    game_id: api.GameId,
    now_s: u32,

    pub fn run(step: PauseStep, _: Allocator, _: u32) !?Same {
        const room = step.rooms.locate(step.game_id) orelse return null;
        room.pause(step.now_s) catch |err| {
            log.warn("game {d}: its clock did not pause: {t}", .{ step.game_id, err });
        };
        return null;
    }
};

fn roomChanged(arena: Allocator, room: *const Room, seq: u32, now_ms: i64) !Same {
    const message: envelope.ServerMessage = .{ .room = .{ .room = room.status(now_ms) } };
    return .{ .bytes = try encode(arena, room.game_id, seq, message) };
}
