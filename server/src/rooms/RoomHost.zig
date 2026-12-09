//! The rooms in memory, and the one way to get to one (ARCHITECTURE §7). A room is used only
//! inside a step of its channel: `unload` closes the channel, which waits for that step, before
//! the room is freed.
//!
//! Lock order: channel, then this table, then the store. `load_mutex` is never taken in a step.

const std = @import("std");
const api = @import("api");
const Store = @import("../store/Store.zig");
const Room = @import("Room.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.rooms);

const RoomHost = @This();

/// Soft limit, games in memory: one more evicts the game idle the longest that nobody watches
/// and whose clock is not running, and with none to evict is refused.
pub const rooms_max = 256;

io: std.Io,
gpa: Allocator,
store: *Store,
mutex: std.Io.Mutex = .init,
/// One load or unload at a time: loading may append to the log, and a room and its channel
/// come and go together.
load_mutex: std.Io.Mutex = .init,
rooms: [rooms_max]?*Room = @splat(null),
full_reported: bool = false,

/// "game:<id>".
pub const ChannelName = struct {
    bytes: [16]u8,
    len: u8,

    pub fn of(game_id: api.GameId) ChannelName {
        var name: ChannelName = .{ .bytes = undefined, .len = 0 };
        // "game:" and the 10 digits of a u32 fit.
        const written = std.fmt.bufPrint(&name.bytes, "game:{d}", .{game_id}) catch unreachable;
        name.len = @intCast(written.len);
        return name;
    }

    pub fn slice(name: *const ChannelName) []const u8 {
        return name.bytes[0..name.len];
    }
};

pub fn init(io: std.Io, gpa: Allocator, store: *Store) RoomHost {
    return .{ .io = io, .gpa = gpa, .store = store };
}

pub fn deinit(host: *RoomHost) void {
    for (&host.rooms) |*slot| {
        if (slot.*) |room| room.destroy();
        slot.* = null;
    }
}

/// Loads the game's room, if it is not in memory, and opens its channel.
pub fn ensure(host: *RoomHost, sockets: anytype, game_id: api.GameId, now_s: u32) !void {
    const name: ChannelName = .of(game_id);
    host.load_mutex.lockUncancelable(host.io);
    defer host.load_mutex.unlock(host.io);
    if (host.locate(game_id) != null) return sockets.openChannel(name.slice());
    try host.makeSpace(sockets);
    const room = try Room.load(host.gpa, host.store, game_id, now_s);
    errdefer room.destroy();
    try sockets.openChannel(name.slice());
    host.lock();
    defer host.unlock();
    // `makeSpace` left a slot, and only a holder of `load_mutex` fills one.
    for (&host.rooms) |*slot| {
        if (slot.* != null) continue;
        slot.* = room;
        return;
    }
    unreachable;
}

/// For use inside a step of the game's channel only.
pub fn locate(host: *RoomHost, game_id: api.GameId) ?*Room {
    host.lock();
    defer host.unlock();
    for (host.rooms) |slot| {
        const room = slot orelse continue;
        if (room.game_id == game_id) return room;
    }
    return null;
}

/// Closes the game's channel and frees its room. Not from inside a step.
pub fn unload(host: *RoomHost, sockets: anytype, game_id: api.GameId) void {
    host.load_mutex.lockUncancelable(host.io);
    defer host.load_mutex.unlock(host.io);
    const name: ChannelName = .of(game_id);
    sockets.closeChannel(name.slice());
    if (host.take(game_id)) |room| room.destroy();
}

/// `unload`, unless a socket follows the game.
pub fn unloadUnwatched(host: *RoomHost, sockets: anytype, game_id: api.GameId) void {
    host.load_mutex.lockUncancelable(host.io);
    defer host.load_mutex.unlock(host.io);
    _ = host.evict(sockets, game_id);
}

/// Whether one more game fits, with eviction.
pub fn hasSpace(host: *RoomHost, sockets: anytype) bool {
    var buffer: [rooms_max]Idle = undefined;
    const idle = host.unloadable(&buffer) orelse return true;
    for (idle) |candidate| {
        const name: ChannelName = .of(candidate.game_id);
        if (!sockets.hasSubscribers(name.slice())) return true;
    }
    return false;
}

pub fn loadedIds(host: *RoomHost, buffer: *[rooms_max]api.GameId) []const api.GameId {
    host.lock();
    defer host.unlock();
    var count: usize = 0;
    for (host.rooms) |slot| {
        const room = slot orelse continue;
        buffer[count] = room.game_id;
        count += 1;
    }
    return buffer[0..count];
}

/// `loadedIds` once any load under way is done.
pub fn settledIds(host: *RoomHost, buffer: *[rooms_max]api.GameId) []const api.GameId {
    host.load_mutex.lockUncancelable(host.io);
    defer host.load_mutex.unlock(host.io);
    return host.loadedIds(buffer);
}

/// Needs `load_mutex`.
fn makeSpace(host: *RoomHost, sockets: anytype) error{RoomsFull}!void {
    var buffer: [rooms_max]Idle = undefined;
    const idle = host.unloadable(&buffer) orelse return;
    for (idle) |candidate| {
        if (host.evict(sockets, candidate.game_id)) return;
    }
    if (!host.full_reported) log.warn("all {d} rooms are in use", .{rooms_max});
    host.full_reported = true;
    return error.RoomsFull;
}

/// Needs `load_mutex`. False when somebody follows the game.
fn evict(host: *RoomHost, sockets: anytype, game_id: api.GameId) bool {
    const name: ChannelName = .of(game_id);
    if (!sockets.closeChannelIfEmpty(name.slice())) return false;
    if (host.take(game_id)) |room| room.destroy();
    return true;
}

const Idle = struct {
    game_id: api.GameId,
    since_s: u32,

    fn longer(_: void, a: Idle, b: Idle) bool {
        return a.since_s < b.since_s;
    }
};

/// Null when a slot is free; else the games that may leave memory, the longest idle first.
fn unloadable(host: *RoomHost, buffer: *[rooms_max]Idle) ?[]const Idle {
    host.lock();
    defer host.unlock();
    var count: usize = 0;
    for (host.rooms) |slot| {
        const room = slot orelse return null;
        const since_s = room.idle_since_s.load(.monotonic);
        if (since_s == 0) continue;
        buffer[count] = .{ .game_id = room.game_id, .since_s = since_s };
        count += 1;
    }
    std.mem.sort(Idle, buffer[0..count], {}, Idle.longer);
    return buffer[0..count];
}

fn take(host: *RoomHost, game_id: api.GameId) ?*Room {
    host.lock();
    defer host.unlock();
    for (&host.rooms) |*slot| {
        const room = slot.* orelse continue;
        if (room.game_id != game_id) continue;
        slot.* = null;
        return room;
    }
    return null;
}

fn lock(host: *RoomHost) void {
    host.mutex.lockUncancelable(host.io);
}

fn unlock(host: *RoomHost) void {
    host.mutex.unlock(host.io);
}
