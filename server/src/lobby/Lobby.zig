//! The open tables: a state machine with no I/O. Time and randomness are passed in. Each public
//! function takes the one lock and copies its result into the caller's arena; the caller tells
//! the sockets afterwards, so this lock is never held while sending.

const std = @import("std");
const api = @import("api");
const invite = @import("invite.zig");
const slot = @import("slot.zig");
const rules = @import("../lists/validate.zig");
const data = @import("data");
const Allocator = std.mem.Allocator;
const assert = std.debug.assert;
const Slot = slot.Slot;

const Lobby = @This();

/// Soft limit, tables open at once.
pub const tables_max = 256;
pub const clock_minutes_max = api.table_clock_minutes_max;
/// A seated player with no socket for longer than this leaves the table, seconds.
pub const away_s_max = 60;
/// A table that started is remembered for its players this long, seconds, so a tab that
/// reconnects in between still learns of the game.
pub const start_kept_s = away_s_max;

pub const Error = error{
    LobbyFull,
    AlreadySeated,
    TableNotFound,
    TableFull,
    NotHost,
    NotSeated,
    Started,
    WrongCode,
    ListMissing,
    NotReady,
    ListMismatch,
    NameInvalid,
    MineralsInvalid,
    GasInvalid,
    ClockInvalid,
    SettingsLocked,
    ResumeFixed,
    SeatReserved,
};

/// What happened to one table, and who knew it before.
pub const Change = slot.Change;

/// A table whose game is being written; it is frozen until `finishStart` or `abortStart`.
pub const Starting = struct {
    settings: api.TableSettings,
    /// In table seat order. `list_id` is null only at a table opened from a saved game.
    players: [2]struct { user_id: api.UserId, list_id: ?api.ListId, fingerprint: u64 },
    resumed: ?api.TableResume,
};

const RecentStart = struct {
    started: api.TableStarted,
    players: [2]api.UserId,
    at_s: u32,
};

// Gap: open tables live in memory and are lost on restart; they are not persisted.
io: std.Io,
mutex: std.Io.Mutex = .init,
slots: [tables_max]?Slot = @splat(null),
id_last: api.TableId = 0,
/// Soft limit: games that started in the last `start_kept_s`; a full table overwrites the oldest.
recent_starts: [tables_max]?RecentStart = @splat(null),

pub fn init(io: std.Io) Lobby {
    return .{ .io = io };
}

pub fn deinit(lobby: *Lobby) void {
    lobby.* = undefined;
}

pub fn create(
    lobby: *Lobby,
    arena: Allocator,
    host: api.PublicUser,
    request: api.TableCreate,
    random: [invite.random_len]u8,
    now_s: u32,
    host_online: bool,
) !Change {
    return lobby.openTable(arena, host, request, null, random, now_s, host_online);
}

/// `create` for a table that goes on from a saved game.
pub fn createResumed(
    lobby: *Lobby,
    arena: Allocator,
    host: api.PublicUser,
    request: api.TableCreate,
    resumed: api.TableResume,
    random: [invite.random_len]u8,
    now_s: u32,
    host_online: bool,
) !Change {
    assert(!request.settings.ranked);
    return lobby.openTable(arena, host, request, resumed, random, now_s, host_online);
}

fn openTable(
    lobby: *Lobby,
    arena: Allocator,
    host: api.PublicUser,
    request: api.TableCreate,
    resumed: ?api.TableResume,
    random: [invite.random_len]u8,
    now_s: u32,
    host_online: bool,
) !Change {
    try check(request);
    const seat: slot.Seat = .{
        .user = try .init(host),
        .away_since_s = if (host_online) null else now_s,
    };
    const name: slot.Name = try .init(request.name);
    lobby.lock();
    defer lobby.unlock();
    if (lobby.seatedAt(host.id) != null) return error.AlreadySeated;
    const free = for (&lobby.slots) |*maybe| {
        if (maybe.* == null) break maybe;
    } else return error.LobbyFull;
    lobby.id_last += 1;
    free.* = .{
        .id = lobby.id_last,
        .name = name,
        .settings = request.settings,
        .invite_code = invite.code(random),
        .created_at_s = now_s,
        .seats = .{ seat, null },
        .resumed = resumed,
    };
    const table = &free.*.?;
    return .{
        .table_id = table.id,
        .table = try table.view(arena, host.id),
        .seated_before = .{ null, null },
        .public_before = false,
    };
}

/// Whether a seated list fits the table's new limits and map (R-011), found with the full list.
pub const Verdict = struct { user_id: api.UserId, list_id: api.ListId, fits: bool };

/// Host only. Both players must confirm again. While either is ready the match settings are
/// fixed; the name and the privacy are not match settings. When the limits or the map change, a
/// seated list that `verdicts` say no longer fits is unseated.
pub fn update(
    lobby: *Lobby,
    arena: Allocator,
    table_id: api.TableId,
    user_id: api.UserId,
    request: api.TableCreate,
    verdicts: []const Verdict,
) !Change {
    try check(request);
    const name: slot.Name = try .init(request.name);
    lobby.lock();
    defer lobby.unlock();
    const table = try lobby.open(table_id);
    if (table.hostId() != user_id) return error.NotHost;
    if (table.anyReady()) {
        if (!sameMatch(table.settings, request.settings)) return error.SettingsLocked;
    }
    if (table.resumed != null) {
        var fixed = request.settings;
        fixed.clock_minutes = table.settings.clock_minutes;
        if (!sameMatch(table.settings, fixed)) return error.ResumeFixed;
    }
    const before = table.before();
    const moved = !std.meta.eql(table.settings.limits, request.settings.limits) or
        table.settings.map != request.settings.map;
    table.name = name;
    table.settings = request.settings;
    for (&table.seats) |*maybe| {
        const seat = if (maybe.*) |*seat| seat else continue;
        seat.ready = false;
        const list = seat.list orelse continue;
        if (moved and unfit(verdicts, seat.user.id, list.id)) seat.list = null;
    }
    return before.after(arena, table);
}

/// Joining the table the user already sits at (an invite link opened again) changes nothing.
pub fn join(
    lobby: *Lobby,
    arena: Allocator,
    table_id: api.TableId,
    user: api.PublicUser,
    code: ?[]const u8,
    now_s: u32,
    user_online: bool,
) !Change {
    // A player with no socket is away from the moment they sit, so they are pruned too.
    const seat: slot.Seat = .{
        .user = try .init(user),
        .away_since_s = if (user_online) null else now_s,
    };
    lobby.lock();
    defer lobby.unlock();
    if (lobby.seatedAt(user.id)) |own| {
        if (own.id != table_id) return error.AlreadySeated;
        const unchanged = try lobby.open(table_id);
        return unchanged.before().after(arena, unchanged);
    }
    const table = try lobby.open(table_id);
    if (table.settings.private) {
        const given = code orelse return error.WrongCode;
        if (!std.ascii.eqlIgnoreCase(given, &table.invite_code)) return error.WrongCode;
    }
    if (table.resumed) |resumed| {
        // Anyone else would read that side's hidden roster (ADR-0012).
        if (table.settings.closed_lists and user.id != resumed.opponent_id) {
            return error.SeatReserved;
        }
    }
    if (table.seats[1] != null) return error.TableFull;
    const before = table.before();
    table.seats[1] = seat;
    return before.after(arena, table);
}

/// The host leaving closes the table.
pub fn leave(
    lobby: *Lobby,
    arena: Allocator,
    table_id: api.TableId,
    user_id: api.UserId,
) !Change {
    lobby.lock();
    defer lobby.unlock();
    const table = try lobby.open(table_id);
    const index = table.seatOf(user_id) orelse return error.NotSeated;
    return lobby.vacate(arena, table, index);
}

/// Takes the user out of whatever table they sit at; null when there is none. A table whose
/// game is being written is left alone.
pub fn evict(lobby: *Lobby, arena: Allocator, user_id: api.UserId) !?Change {
    lobby.lock();
    defer lobby.unlock();
    const table = lobby.seatedAt(user_id) orelse return null;
    if (table.started) return null;
    return try lobby.vacate(arena, table, table.seatOf(user_id).?);
}

/// A different list takes back that player's `ready` (F11).
pub fn setSeat(
    lobby: *Lobby,
    arena: Allocator,
    table_id: api.TableId,
    user_id: api.UserId,
    list: ?api.ListSummary,
    fingerprint: u64,
    ready: bool,
) !Change {
    const chosen: ?slot.List = if (list) |summary| try .init(summary, fingerprint) else null;
    lobby.lock();
    defer lobby.unlock();
    const table = try lobby.open(table_id);
    const index = table.seatOf(user_id) orelse return error.NotSeated;
    if (table.resumed != null) {
        if (chosen != null) return error.ResumeFixed;
    } else {
        if (ready and chosen == null) return error.ListMissing;
        if (chosen) |new| {
            if (!fits(table.settings, new)) return error.ListMismatch;
        }
    }
    const seat = &table.seats[index].?;
    const old_id: ?api.ListId = if (seat.list) |old| old.id else null;
    const new_id: ?api.ListId = if (chosen) |new| new.id else null;
    const before = table.before();
    seat.list = chosen;
    seat.ready = ready and old_id == new_id;
    return before.after(arena, table);
}

fn unfit(verdicts: []const Verdict, user_id: api.UserId, list_id: api.ListId) bool {
    for (verdicts) |verdict| {
        if (verdict.user_id == user_id and verdict.list_id == list_id) return !verdict.fits;
    }
    // No verdict: the list was seated after the handler's snapshot, so it is unchecked.
    return true;
}

/// The settings of the table the user sits at.
pub fn settingsOf(lobby: *Lobby, user_id: api.UserId) ?api.TableSettings {
    lobby.lock();
    defer lobby.unlock();
    return if (lobby.seatedAt(user_id)) |table| table.settings else null;
}

/// A user's list was edited, or deleted (`summary` null). If it is the one chosen at their table
/// the seat takes the new summary and loses `ready`; null when it is not chosen there.
pub fn listChanged(
    lobby: *Lobby,
    arena: Allocator,
    user_id: api.UserId,
    list_id: api.ListId,
    summary: ?api.ListSummary,
    fingerprint: u64,
    still_fits: bool,
) !?Change {
    const chosen: ?slot.List = if (summary) |new| try .init(new, fingerprint) else null;
    lobby.lock();
    defer lobby.unlock();
    const table = lobby.seatedAt(user_id) orelse return null;
    // Also at a frozen table: `abortStart` then leaves the seat as the edit made it.
    const seat = &table.seats[table.seatOf(user_id).?].?;
    const old = seat.list orelse return null;
    if (old.id != list_id) return null;
    const before = table.before();
    // An edit to a list that no longer fits the table (R-011) unseats it.
    seat.list = if (still_fits) chosen else null;
    seat.ready = false;
    return try before.after(arena, table);
}

/// What the table can tell from a seat's summary: a scale table takes only lists built for that
/// scale, and every table limits Minerals. It skips the map-scale rule of a Custom table (R-011)
/// and whether the whole list is legal there: both are `validate.fitsTable`, which the handlers
/// ask with the full list.
pub fn fits(settings: api.TableSettings, list: slot.List) bool {
    switch (settings.limits) {
        .scale => |scale| switch (list.limits) {
            .scale => |own| if (own != scale) return false,
            .custom => return false,
        },
        .custom => {},
    }
    return list.minerals <= mineralsMax(settings.limits);
}

fn mineralsMax(limits: api.Limits) u32 {
    return switch (limits) {
        .scale => |scale| data.engagement_scale.mineralsMax(scale),
        .custom => |custom| custom.minerals_max,
    };
}

/// Host only, both seats ready. Freezes the table while the caller writes the game.
pub fn beginStart(lobby: *Lobby, table_id: api.TableId, user_id: api.UserId) Error!Starting {
    lobby.lock();
    defer lobby.unlock();
    const table = try lobby.open(table_id);
    if (table.hostId() != user_id) return error.NotHost;
    if (table.status() != .ready) return error.NotReady;
    var starting: Starting = .{
        .settings = table.settings,
        .players = undefined,
        .resumed = table.resumed,
    };
    for (&starting.players, table.seats) |*player, seat| {
        player.* = .{ .user_id = seat.?.user.id, .list_id = null, .fingerprint = 0 };
        if (table.resumed != null) continue;
        const list = seat.?.list.?;
        if (!fits(table.settings, list)) return error.ListMismatch;
        player.list_id = list.id;
        player.fingerprint = list.fingerprint;
    }
    table.started = true;
    return starting;
}

pub fn abortStart(lobby: *Lobby, table_id: api.TableId) void {
    lobby.lock();
    defer lobby.unlock();
    // Nothing else can remove a started table.
    const table = lobby.find(table_id).?;
    assert(table.started);
    table.started = false;
}

/// The game exists: the table goes, and its players can learn of the game from `startedFor`.
pub fn finishStart(
    lobby: *Lobby,
    table_id: api.TableId,
    game_id: api.GameId,
    now_s: u32,
) Change {
    lobby.lock();
    defer lobby.unlock();
    const table = lobby.find(table_id).?;
    assert(table.started);
    const before = table.before();
    lobby.remember(.{
        .started = .{ .table_id = table_id, .game_id = game_id },
        .players = .{ table.seats[0].?.user.id, table.seats[1].?.user.id },
        .at_s = now_s,
    });
    lobby.remove(table_id);
    return before.removed();
}

/// The table of `user_id` that started within `start_kept_s` of `now_s`, if any.
pub fn startedFor(lobby: *Lobby, user_id: api.UserId, now_s: u32) ?api.TableStarted {
    lobby.lock();
    defer lobby.unlock();
    var newest: ?RecentStart = null;
    for (lobby.recent_starts) |maybe| {
        const recent = maybe orelse continue;
        if (now_s -| recent.at_s > start_kept_s) continue;
        if (recent.players[0] != user_id and recent.players[1] != user_id) continue;
        if (newest == null or recent.at_s >= newest.?.at_s) newest = recent;
    }
    return if (newest) |recent| recent.started else null;
}

/// Overwrites an empty place, or else the oldest start.
fn remember(lobby: *Lobby, recent: RecentStart) void {
    var oldest: *?RecentStart = &lobby.recent_starts[0];
    for (&lobby.recent_starts) |*maybe| {
        const held = maybe.* orelse {
            maybe.* = recent;
            return;
        };
        if (held.at_s < oldest.*.?.at_s) oldest = maybe;
    }
    oldest.* = recent;
}

/// Null when there is no such table, or it is private and `viewer` is not at it.
pub fn get(
    lobby: *Lobby,
    arena: Allocator,
    table_id: api.TableId,
    viewer: api.UserId,
) !?api.Table {
    lobby.lock();
    defer lobby.unlock();
    const table = lobby.find(table_id) orelse return null;
    if (!table.visibleTo(viewer)) return null;
    return try table.view(arena, viewer);
}

/// The public tables and the one `viewer` sits at, oldest first.
pub fn listVisible(lobby: *Lobby, arena: Allocator, viewer: api.UserId) ![]const api.Table {
    lobby.lock();
    defer lobby.unlock();
    var tables: std.ArrayList(api.Table) = .empty;
    for (&lobby.slots) |*maybe| {
        const table = if (maybe.*) |*table| table else continue;
        if (!table.visibleTo(viewer)) continue;
        try tables.append(arena, try table.view(arena, viewer));
    }
    std.mem.sort(api.Table, tables.items, {}, olderThan);
    return tables.items;
}

/// The user's last socket closed.
pub fn userGone(lobby: *Lobby, user_id: api.UserId, now_s: u32) void {
    lobby.setAway(user_id, now_s);
}

pub fn userBack(lobby: *Lobby, user_id: api.UserId) void {
    lobby.setAway(user_id, null);
}

/// Removes one player who has been away too long; call until null.
pub fn pruneOne(lobby: *Lobby, arena: Allocator, now_s: u32) !?Change {
    lobby.lock();
    defer lobby.unlock();
    for (&lobby.slots) |*maybe| {
        const table = if (maybe.*) |*table| table else continue;
        if (table.started) continue;
        for (table.seats, 0..) |seat, index| {
            const present = seat orelse continue;
            const since_s = present.away_since_s orelse continue;
            if (now_s -| since_s <= away_s_max) continue;
            return try lobby.vacate(arena, table, index);
        }
    }
    return null;
}

fn vacate(lobby: *Lobby, arena: Allocator, table: *Slot, index: usize) !Change {
    const before = table.before();
    if (index == 0) {
        lobby.remove(table.id);
        return before.removed();
    }
    table.seats[index] = null;
    return before.after(arena, table);
}

fn setAway(lobby: *Lobby, user_id: api.UserId, since_s: ?u32) void {
    lobby.lock();
    defer lobby.unlock();
    const table = lobby.seatedAt(user_id) orelse return;
    table.seats[table.seatOf(user_id).?].?.away_since_s = since_s;
}

fn lock(lobby: *Lobby) void {
    lobby.mutex.lockUncancelable(lobby.io);
}

fn unlock(lobby: *Lobby) void {
    lobby.mutex.unlock(lobby.io);
}

fn find(lobby: *Lobby, table_id: api.TableId) ?*Slot {
    for (&lobby.slots) |*maybe| {
        const table = if (maybe.*) |*table| table else continue;
        if (table.id == table_id) return table;
    }
    return null;
}

/// A table that may still change.
fn open(lobby: *Lobby, table_id: api.TableId) Error!*Slot {
    const table = lobby.find(table_id) orelse return error.TableNotFound;
    if (table.started) return error.Started;
    return table;
}

/// A user sits at one table at most.
fn seatedAt(lobby: *Lobby, user_id: api.UserId) ?*Slot {
    for (&lobby.slots) |*maybe| {
        const table = if (maybe.*) |*table| table else continue;
        if (table.seatOf(user_id) != null) return table;
    }
    return null;
}

fn remove(lobby: *Lobby, table_id: api.TableId) void {
    for (&lobby.slots) |*maybe| {
        const table = maybe.* orelse continue;
        if (table.id == table_id) maybe.* = null;
    }
}

/// Whether two settings play the same match: everything but who may see the table.
fn sameMatch(a: api.TableSettings, b: api.TableSettings) bool {
    var seen_alike = b;
    seen_alike.private = a.private;
    return std.meta.eql(a, seen_alike);
}

fn check(request: api.TableCreate) Error!void {
    const settings = request.settings;
    if (std.mem.trim(u8, request.name, " ").len == 0) return error.NameInvalid;
    switch (settings.limits) {
        .scale => {},
        .custom => |custom| {
            if (custom.minerals_max == 0) return error.MineralsInvalid;
            if (custom.minerals_max > rules.minerals_limit_max) return error.MineralsInvalid;
            if (custom.gas_max > rules.gas_limit_max) return error.GasInvalid;
        },
    }
    if (settings.clock_minutes) |minutes| {
        if (minutes == 0) return error.ClockInvalid;
        if (minutes > clock_minutes_max) return error.ClockInvalid;
    }
}

fn olderThan(_: void, a: api.Table, b: api.Table) bool {
    return a.id < b.id;
}

test {
    _ = @import("lobby_test.zig");
    _ = invite;
}
