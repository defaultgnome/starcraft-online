//! One running game: the engine State, the clock and the log. It knows no sockets: it says what
//! happened and the channel tells it. Not thread safe: the channel's lock orders every call.
//!
//! Every row is appended before anyone is told of it. When an append fails the room is ahead of
//! its log and must be dropped, so the next one is rebuilt without that row.

const std = @import("std");
const assert = std.debug.assert;
const api = @import("api");
const engine = @import("engine");
const envelope = @import("envelope");
const Store = @import("../store/Store.zig");
const games = @import("../store/games.zig");
const users = @import("../store/users.zig");
const game_log = @import("../store/game_log.zig");
const Clock = @import("clock.zig").Clock;
const RoomEntry = @import("entry.zig").RoomEntry;
const game_setup = @import("setup.zig");
const Allocator = std.mem.Allocator;
const Reason = envelope.ServerMessage.Reject.Reason;
const log = std.log.scoped(.room);

const Room = @This();

/// Soft limit, bytes: a game's memory past which the State is copied into a fresh arena. Each
/// command leaves garbage behind.
const room_arena_bytes_compact = 8 * 1024 * 1024;
/// Log rows kept free for what may follow the last timed command: the flag and both play-ons.
const rows_after_flag_max = 3;
/// How long the score review waits for both OKs (75.24).
const review_s = 30;

gpa: Allocator,
store: *Store,
game_id: api.GameId,
/// The Setup, which the State borrows from.
setup_arena: std.heap.ArenaAllocator,
game_arena: std.heap.ArenaAllocator,
scratch: std.heap.ArenaAllocator,
state: engine.State,
clock: Clock,
/// Indexed by seat.
players: [2]api.UserId,
result: ?envelope.Result = null,
play_on: [2]bool = .{ false, false },
untimed: bool = false,
/// The database ended the game without a log row (a player's account was deleted).
closed: bool = false,
ranked: bool,
/// Seats that agreed to save. A command withdraws both, so an offer is answered in the
/// position it was made in.
save_agreed: [2]bool = .{ false, false },
/// Offers to save made by each seat, withdrawn ones included.
save_offers: [2]u32 = .{ 0, 0 },
/// The log `seq` of the pending offer to save; 0 when none is.
save_offer: u32 = 0,
/// Saved with no result: the game is never continued, only resumed as a new one.
saved: bool = false,
/// The score review between Rounds: commands wait and no clock runs.
review: ?Review = null,
/// A change did not reach the log, so the State may be ahead of it: the room takes nothing
/// more and is to be dropped.
dead: bool = false,
next_seq: u32 = 1,
/// When the room was last used; 0 only until it is first touched. Read by
/// `RoomHost` from any thread.
idle_since_s: std.atomic.Value(u32) = .init(0),

/// Soft limit: offers to save a ranked game, per seat. Each offer and withdrawal is a log row,
/// and a full log would leave the opponent unable to move while their clock runs.
pub const save_offers_per_seat_max = 5;

pub const Review = struct { started_s: u32, ok: [2]bool = .{ false, false } };

pub const Outcome = union(enum) {
    rejected: Reason,
    /// The events live until the room's next command.
    accepted: []const engine.Event,
};

/// The only way a room comes to exist: the stored Setup, then every row of the log again.
/// `error.RebuildMismatch`: a row no longer does what it did.
pub fn load(
    gpa: Allocator,
    store: *Store,
    game_id: api.GameId,
    now_s: u32,
) !*Room {
    var temporary: std.heap.ArenaAllocator = .init(gpa);
    defer temporary.deinit();
    const arena = temporary.allocator();
    const stored = try games.loadForRoom(store, arena, game_id) orelse return error.GameNotFound;
    const room = try create(gpa, store, game_id, stored);
    errdefer room.destroy();
    for (try games.lineage(store, arena, game_id)) |generation| {
        // Each game of the lineage starts its own clock, seats and agreements; the State
        // carries on.
        if (generation.game_id == game_id) {
            try room.takeOver(arena, stored);
        } else {
            const earlier = try games.loadForRoom(store, arena, generation.game_id) orelse
                return error.Corrupt;
            try room.takeOver(arena, earlier);
        }
        for (try game_log.load(store, arena, generation.game_id)) |row| try room.replay(row);
    }
    const paused = room.clock.paused;
    // Ended by something the log does not hold.
    const flagged = room.result != null and !room.untimed;
    room.saved = stored.status == .saved;
    if (room.saved) room.clock.run(null);
    if (stored.status == .finished and room.state.public.stage != .ended and !flagged) {
        room.closed = true;
        room.result = room.result orelse .{ .winner = stored.winner, .reason = .concede };
        room.clock.run(null);
    }
    if (paused) try room.writeEntry(now_s, .clock_resume, null);
    // A clock that ran out while the room was unloaded flags now (ADR-0014).
    _ = try room.tick(milliseconds(now_s), now_s);
    room.touch(now_s);
    return room;
}

pub fn destroy(room: *Room) void {
    const gpa = room.gpa;
    room.setup_arena.deinit();
    room.game_arena.deinit();
    room.scratch.deinit();
    gpa.destroy(room);
}

/// The user's seat; null for a spectator.
pub fn seatOf(room: *const Room, user_id: api.UserId) ?engine.PlayerId {
    for (room.players, 0..) |player, seat| {
        if (player == user_id) return @intCast(seat);
    }
    return null;
}

/// No further command is taken, unless the players agree to play on.
pub fn isOver(room: *const Room) bool {
    if (room.closed or room.saved or room.state.public.stage == .ended) return true;
    return room.result != null and !room.untimed;
}

/// Runs `user_id`'s command. `arena` holds nothing the room keeps.
pub fn command(
    room: *Room,
    arena: Allocator,
    now_s: u32,
    user_id: api.UserId,
    asked: engine.Command,
) !Outcome {
    if (room.dead) return refused(.unavailable);
    const seat = room.seatOf(user_id) orelse return refused(.not_seated);
    // The default of a Decision is the engine's own tool: a clock that runs out is a loss.
    if (asked == .timeout) return refused(.not_allowed);
    if (room.isOver()) return refused(.result_recorded);
    // Out of time, though `tick` has not written it yet: no grace.
    if (room.clock.outOfTime(milliseconds(now_s)) != null) return refused(.result_recorded);
    if (room.next_seq > room.commandSeqMax()) return refused(.game_too_long);
    _ = try room.closeReviewWhenDue(now_s);
    if (room.review != null and asked != .concede) return refused(.score_review);
    try room.compactWhenLarge();
    errdefer room.dead = true;
    const stepped = try engine.step(
        room.game_arena.allocator(),
        &room.scratch,
        &room.state,
        seat,
        asked,
    );
    const events = switch (stepped) {
        .rejected => |rejection| return .{ .rejected = .{ .engine = rejection } },
        .accepted => |events| events,
    };
    const row: game_log.Row = .{
        .seq = room.next_seq,
        .user_id = user_id,
        .ts_s = now_s,
        .command_json = try std.json.Stringify.valueAlloc(arena, asked, .{}),
        .events_json = try std.json.Stringify.valueAlloc(arena, events, .{}),
    };
    try room.append(row, room.endingOf(events, now_s));
    room.clock.advance(now_s);
    room.follow(events, now_s);
    room.touch(now_s);
    return .{ .accepted = events };
}

/// True when the room changed: a clock ran out and its player has lost, or the score review
/// ended.
pub fn tick(room: *Room, now_ms: i64, now_s: u32) !bool {
    if (room.dead or room.isOver()) return false;
    const reviewed = try room.closeReviewWhenDue(now_s);
    const player = room.clock.outOfTime(now_ms) orelse return reviewed;
    // The loss is dated when the clock ran out, not when a reloaded room noticed.
    const at_s = @min(now_s, room.clock.outAtS(player));
    const result: envelope.Result = .{ .winner = 1 - player, .reason = .time };
    const entry: RoomEntry = .{ .flag = .{ .player = player } };
    try room.writeEntry(at_s, entry, .{ .result = room.outcome(result.winner, at_s) });
    room.touch(now_s);
    return true;
}

/// This seat agrees to play on after a loss on time; null when taken.
pub fn playOn(room: *Room, now_s: u32, user_id: api.UserId) !?Reason {
    if (room.dead) return .{ .room = .unavailable };
    const seat = room.seatOf(user_id) orelse return .{ .room = .not_seated };
    const result = room.result orelse return .{ .room = .not_allowed };
    if (result.reason != .time or room.untimed or room.closed) {
        return .{ .room = .not_allowed };
    }
    if (room.play_on[seat]) return null;
    // Nobody is there to play on against; the exit is to concede.
    var lookup: std.heap.ArenaAllocator = .init(room.gpa);
    defer lookup.deinit();
    const other = try users.findById(room.store, lookup.allocator(), room.players[1 - seat]);
    if (other == null or other.?.deleted_at_s != null) return .{ .room = .not_allowed };
    if (room.next_seq > games.export_commands_max) return .{ .room = .game_too_long };
    // `live` again, so the seed stays secret while dice are still rolled (ADR-0029).
    const ending: ?game_log.Ending = if (room.play_on[1 - seat]) .{ .status = .live } else null;
    try room.writeEntry(now_s, .{ .play_on = .{ .player = seat } }, ending);
    room.touch(now_s);
    return null;
}

/// This seat has seen the scoring; null when taken. A late or repeated OK changes nothing.
pub fn reviewOk(room: *Room, now_s: u32, user_id: api.UserId) !?Reason {
    if (room.dead) return .{ .room = .unavailable };
    const seat = room.seatOf(user_id) orelse return .{ .room = .not_seated };
    if (room.isOver() or try room.closeReviewWhenDue(now_s)) return null;
    const review = room.review orelse return null;
    if (review.ok[seat]) return null;
    if (room.next_seq > room.commandSeqMax()) return .{ .room = .game_too_long };
    try room.writeEntry(now_s, .{ .review_ok = .{ .player = seat } }, null);
    room.touch(now_s);
    return null;
}

/// This seat saves the game, or on a ranked game proposes it, accepts the pending offer or
/// withdraws its own; null when taken.
pub fn save(
    room: *Room,
    now_s: u32,
    user_id: api.UserId,
    ask: envelope.ClientMessage.Save,
) !?Reason {
    if (room.dead) return .{ .room = .unavailable };
    const seat = room.seatOf(user_id) orelse return .{ .room = .not_seated };
    if (room.isOver() or room.result != null) return .{ .room = .not_allowed };
    // Out of time, though `tick` has not written it yet: a save does not escape the loss.
    if (room.clock.outOfTime(milliseconds(now_s)) != null) return .{ .room = .not_allowed };
    const mine = room.save_agreed[seat];
    const theirs = room.save_agreed[1 - seat];
    switch (ask.action) {
        .propose => {
            if (mine) return null;
            // An offer is waiting: it is answered by name, so that it is the one seen.
            if (theirs) return .{ .room = .not_allowed };
            if (room.save_offers[seat] >= save_offers_per_seat_max) {
                return .{ .room = .save_offers_spent };
            }
        },
        .accept => if (!theirs or ask.offer != room.save_offer) {
            return .{ .room = .offer_withdrawn };
        },
        .withdraw => if (!mine) return null,
    }
    if (room.next_seq > room.commandSeqMax()) return .{ .room = .game_too_long };
    const saves = ask.action == .accept or (ask.action == .propose and !room.ranked);
    const ending: ?game_log.Ending = if (saves) .{ .status = .saved } else null;
    const entry: RoomEntry = if (ask.action == .withdraw)
        .{ .save_withdraw = .{ .player = seat } }
    else
        .{ .save = .{ .player = seat } };
    try room.writeEntry(now_s, entry, ending);
    room.touch(now_s);
    return null;
}

/// The server is stopping: the time until the room is loaded again is nobody's.
pub fn pause(room: *Room, now_s: u32) !void {
    if (room.dead or room.isOver() or room.clock.total_ms == null) return;
    // A score review stops the clocks, but its downtime must not be charged once it ends.
    if (room.clock.running == null and room.review == null) return;
    if (room.clock.paused) return;
    // The pause and its resume must both fit; at the very end of a log the downtime is charged.
    if (room.next_seq + 1 > room.commandSeqMax()) return;
    try room.writeEntry(now_s, .clock_pause, null);
}

pub fn status(room: *const Room, now_ms: i64) envelope.RoomStatus {
    const timed = room.clock.total_ms != null and !room.untimed;
    return .{
        .clock = if (timed) .{
            .remaining_ms = .{
                room.clock.remainingMs(0, now_ms),
                room.clock.remainingMs(1, now_ms),
            },
            .running = room.clock.running,
        } else null,
        .result = room.result,
        .play_on = room.play_on,
        .untimed = room.untimed,
        .closed = room.closed,
        .save = room.save_agreed,
        .saved = room.saved,
        .save_offer = room.save_offer,
        .review = room.reviewStatus(now_ms),
    };
}

/// What `seat`, or a spectator (null), sees. It aliases the State: use it before the next call.
pub fn viewFor(room: *const Room, arena: Allocator, seat: ?engine.PlayerId) !engine.GameView {
    return engine.view(arena, &room.state, seat);
}

pub fn hashFor(room: *const Room, arena: Allocator, seat: ?engine.PlayerId) ![]const u8 {
    const seen = try room.viewFor(arena, seat);
    return engine.query.hashView(arena, &seen);
}

/// The last `seq` a command or a pause may take: a log past `export_commands_max` never loads.
fn commandSeqMax(room: *const Room) u32 {
    if (room.untimed or room.clock.total_ms == null) return games.export_commands_max;
    return games.export_commands_max - rows_after_flag_max;
}

fn reviewStatus(room: *const Room, now_ms: i64) ?envelope.Review {
    if (room.isOver()) return null;
    const review = room.review orelse return null;
    const left_ms = milliseconds(review.started_s + review_s) - now_ms;
    return .{
        .ok = review.ok,
        .remaining_ms = @intCast(std.math.clamp(left_ms, 0, review_s * std.time.ms_per_s)),
    };
}

/// Ends a score review whose time has run out; true when it did.
fn closeReviewWhenDue(room: *Room, now_s: u32) !bool {
    const review = room.review orelse return false;
    const due_s = review.started_s + review_s;
    if (now_s < due_s or room.next_seq > room.commandSeqMax()) return false;
    // After a restart the end is dated at the resume, so the downtime stays nobody's.
    try room.writeEntry(@max(due_s, room.clock.last_ts_s), .review_end, null);
    return true;
}

fn refused(reason: envelope.RoomRefusal) Outcome {
    return .{ .rejected = .{ .room = reason } };
}

/// A room at the start of its game, not yet taken over by anyone.
fn create(
    gpa: Allocator,
    store: *Store,
    game_id: api.GameId,
    stored: games.StoredGame,
) !*Room {
    const room = try gpa.create(Room);
    errdefer gpa.destroy(room);
    room.* = .{
        .gpa = gpa,
        .store = store,
        .game_id = game_id,
        .setup_arena = .init(gpa),
        .game_arena = .init(gpa),
        .scratch = .init(gpa),
        .state = undefined,
        .clock = undefined,
        .players = undefined,
        .ranked = undefined,
    };
    errdefer {
        room.setup_arena.deinit();
        room.game_arena.deinit();
    }
    room.state = try game_setup.open(
        room.setup_arena.allocator(),
        room.game_arena.allocator(),
        room.game_id,
        stored,
    );
    return room;
}

/// `stored`'s players and clock take the State as it now is: nothing is agreed or decided.
fn takeOver(room: *Room, temporary: Allocator, stored: games.StoredGame) !void {
    const settings = std.json.parseFromSliceLeaky(
        games.StoredSettings,
        temporary,
        stored.settings_json,
        .{ .ignore_unknown_fields = true },
    ) catch return error.Corrupt;
    const minutes_max = std.math.maxInt(u32) / std.time.ms_per_min;
    if (settings.clock_minutes) |minutes| if (minutes > minutes_max) return error.Corrupt;
    room.clock = .init(settings.clock_minutes, stored.created_at_s);
    room.players = stored.players;
    room.ranked = settings.ranked;
    room.result = null;
    room.play_on = .{ false, false };
    room.untimed = false;
    room.save_agreed = .{ false, false };
    room.save_offer = 0;
    room.save_offers = .{ 0, 0 };
    room.saved = false;
    room.review = null;
    room.clock.run(room.toAct());
}

/// One stored row, with the same effect it had when written.
fn replay(room: *Room, row: game_log.Row) !void {
    var temporary: std.heap.ArenaAllocator = .init(room.gpa);
    defer temporary.deinit();
    const arena = temporary.allocator();
    if (row.seq != room.next_seq) return room.mismatch(row.seq);
    room.clock.advance(row.ts_s);
    const user_id = row.user_id orelse {
        const entry = std.json.parseFromSliceLeaky(RoomEntry, arena, row.command_json, .{}) catch
            return error.Corrupt;
        switch (entry) {
            .flag, .play_on, .save, .save_withdraw, .review_ok => |seat| {
                if (seat.player > 1) return error.Corrupt;
            },
            .clock_pause, .clock_resume, .review_end => {},
        }
        const reviews = entry == .review_ok or entry == .review_end;
        if (reviews and room.review == null) return error.Corrupt;
        // As when written: `apply` runs with the row already counted.
        room.next_seq += 1;
        room.apply(entry, row.ts_s);
        return;
    };
    const seat = room.seatOf(user_id) orelse return error.Corrupt;
    const asked = std.json.parseFromSliceLeaky(engine.Command, arena, row.command_json, .{}) catch
        return error.Corrupt;
    try room.compactWhenLarge();
    const stepped = try engine.step(
        room.game_arena.allocator(),
        &room.scratch,
        &room.state,
        seat,
        asked,
    );
    if (stepped != .accepted) return room.mismatch(row.seq);
    const events_json = try std.json.Stringify.valueAlloc(arena, stepped.accepted, .{});
    if (!std.mem.eql(u8, events_json, row.events_json)) return room.mismatch(row.seq);
    room.next_seq += 1;
    room.follow(stepped.accepted, row.ts_s);
}

fn mismatch(room: *const Room, seq: u32) error{RebuildMismatch} {
    log.warn("game {d}: row {d} of its log does not replay", .{ room.game_id, seq });
    return error.RebuildMismatch;
}

/// After a command's events: the result they may bring, the score review between Rounds, and
/// whose clock runs.
fn follow(room: *Room, events: []const engine.Event, ts_s: u32) void {
    room.save_agreed = .{ false, false };
    room.save_offer = 0;
    if (room.result == null) {
        if (endIn(events)) |ended| room.result = .{
            .winner = ended.winner,
            .reason = switch (ended.reason) {
                .concede => .concede,
                .instant_win => .instant_win,
                .final_score => .final_score,
            },
        };
    }
    // A game that ended shows its result instead. Any other command ends a review, so a log
    // from before reviews existed does not leave one open.
    const reviews = endIn(events) == null and cleanedUp(events);
    room.review = if (reviews) .{ .started_s = ts_s } else null;
    room.clock.run(room.toAct());
}

/// A Room entry's effect, written now or replayed.
fn apply(room: *Room, entry: RoomEntry, ts_s: u32) void {
    switch (entry) {
        .flag => |seat| room.result = .{ .winner = 1 - seat.player, .reason = .time },
        .play_on => |seat| {
            room.play_on[seat.player] = true;
            room.untimed = room.play_on[0] and room.play_on[1];
        },
        .clock_pause => room.clock.pause(ts_s),
        .clock_resume => room.clock.unpause(ts_s),
        .save => |seat| {
            room.save_agreed[seat.player] = true;
            room.save_offers[seat.player] += 1;
            room.saved = !room.ranked or room.save_agreed[1 - seat.player];
            room.save_offer = if (room.saved) 0 else room.next_seq - 1;
        },
        .save_withdraw => |seat| {
            room.save_agreed[seat.player] = false;
            room.save_offer = 0;
        },
        .review_ok => |seat| {
            room.review.?.ok[seat.player] = true;
            if (room.review.?.ok[1 - seat.player]) room.review = null;
        },
        .review_end => room.review = null,
    }
    room.clock.run(room.toAct());
}

/// Whose clock runs: nobody's once the game has its result, or during a score review.
fn toAct(room: *const Room) ?engine.PlayerId {
    if (room.result != null or room.saved or room.review != null) return null;
    const top = room.state.public.decisionTop() orelse return null;
    return top.player();
}

fn writeEntry(room: *Room, now_s: u32, entry: RoomEntry, ending: ?game_log.Ending) !void {
    var buffer: [64]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // The longest entry is far shorter than the buffer.
    std.json.Stringify.value(entry, .{}, &writer) catch unreachable;
    errdefer room.dead = true;
    try room.append(.{
        .seq = room.next_seq,
        .user_id = null,
        .ts_s = now_s,
        .command_json = writer.buffered(),
        .events_json = "[]",
    }, ending);
    room.clock.advance(now_s);
    room.apply(entry, now_s);
}

fn append(room: *Room, row: game_log.Row, ending: ?game_log.Ending) !void {
    assert(row.seq == room.next_seq);
    if (ending) |also| {
        try game_log.appendEnding(room.store, room.game_id, row, also);
    } else {
        try game_log.append(room.store, room.game_id, row);
    }
    room.next_seq += 1;
}

/// What a command's events do to the stored game: nothing unless they end it.
fn endingOf(room: *const Room, events: []const engine.Event, now_s: u32) ?game_log.Ending {
    const ended = endIn(events) orelse return null;
    // A result recorded on time stays; play-on only finishes the game.
    if (room.result != null) return .{ .status = .finished };
    return .{ .result = room.outcome(ended.winner, now_s) };
}

fn outcome(room: *const Room, winner: ?engine.PlayerId, now_s: u32) games.Outcome {
    const players = room.state.public.players;
    return .{
        .winner = winner,
        .vp = .{ players[0].victory_points, players[1].victory_points },
        .now_s = now_s,
    };
}

/// Everything is in the log, so an idle room may leave memory; a timed game whose clock runs
/// out meanwhile records the loss when it loads again.
fn touch(room: *Room, now_s: u32) void {
    room.idle_since_s.store(@max(now_s, 1), .monotonic);
}

fn compactWhenLarge(room: *Room) !void {
    if (room.game_arena.queryCapacity() <= room_arena_bytes_compact) return;
    var fresh: std.heap.ArenaAllocator = .init(room.gpa);
    errdefer fresh.deinit();
    const state = try engine.compact(fresh.allocator(), &room.state);
    room.game_arena.deinit();
    room.game_arena = fresh;
    room.state = state;
}

fn endIn(events: []const engine.Event) ?engine.GameResult {
    for (events) |event| {
        if (event == .game_ended) return event.game_ended;
    }
    return null;
}

fn cleanedUp(events: []const engine.Event) bool {
    for (events) |event| {
        if (event == .round_cleaned_up) return true;
    }
    return false;
}

fn milliseconds(seconds: u32) i64 {
    return @as(i64, seconds) * std.time.ms_per_s;
}
