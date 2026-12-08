//! The registry of open sockets. Sending happens under its lock, so a socket cannot be freed
//! while it is written to: `remove` waits.

const std = @import("std");
const api = @import("api");
const http = @import("../http.zig");
const sessions = @import("../store/sessions.zig");

/// Hard limit, ms: how long one send to many sockets may wait on slow readers. Past it, a
/// reader that cannot take its message at once is cut off.
pub const send_ms_max = 250;

/// Soft limit, open sockets: players reach it. One more is closed and the hub reports it once.
const sockets_max = 1024;
/// Soft limit, open sockets per user (tabs and devices): one more is closed.
const sockets_per_user_max = 8;
/// Soft limit, messages a socket may send per window: a client past it is closed.
pub const messages_per_window_max = 20;
/// The window `messages_per_window_max` counts in, ms.
pub const message_window_ms = 1000;

/// The server's open sockets.
pub const Sockets = Registry(http.Socket, sockets_max, sockets_per_user_max);

/// Generic over the socket so tests need no network. `Socket.send(bytes, deadline_ms)` must not
/// block past the deadline, so the lock is held at most `send_ms_max` per send.
pub fn Registry(comptime Socket: type, comptime capacity: u32, comptime per_user_max: u32) type {
    return struct {
        io: std.Io,
        mutex: std.Io.Mutex = .init,
        entries: [capacity]?Entry = @splat(null),
        /// The `seq` of the last lobby envelope.
        lobby_seq: u32 = 0,

        const Self = @This();
        const Entry = struct {
            socket: Socket,
            user_id: api.UserId,
            /// The session that opened it: signing that one out closes it.
            session: sessions.Hash,
            lobby_subscribed: bool = false,
            window_start_ms: i64 = 0,
            window_count: u32 = 0,
        };

        pub const Removed = struct {
            user_id: api.UserId,
            /// The user has no other socket: they are offline.
            last: bool,
        };

        /// True when this brought the user online. `presence.back(user_id)` runs under the
        /// lock, so it cannot cross a `remove` of the same user's last socket.
        pub fn add(
            self: *Self,
            socket: Socket,
            user_id: api.UserId,
            session: sessions.Hash,
            presence: anytype,
        ) error{ Full, TooManyForUser }!bool {
            self.lock();
            defer self.unlock();
            const count = self.socketsOf(user_id);
            if (count >= per_user_max) return error.TooManyForUser;
            for (&self.entries) |*entry| {
                if (entry.* != null) continue;
                entry.* = .{ .socket = socket, .user_id = user_id, .session = session };
                presence.back(user_id);
                return count == 0;
            }
            return error.Full;
        }

        /// Null for a socket that was never added. `presence.gone(user_id)` runs under the lock
        /// when this was the user's last socket.
        pub fn remove(self: *Self, socket: Socket, presence: anytype) ?Removed {
            self.lock();
            defer self.unlock();
            for (&self.entries) |*entry| {
                const present = entry.* orelse continue;
                if (!present.socket.eql(socket)) continue;
                entry.* = null;
                const last = self.socketsOf(present.user_id) == 0;
                if (last) presence.gone(present.user_id);
                return .{ .user_id = present.user_id, .last = last };
            }
            return null;
        }

        /// False when `socket` has sent more than `messages_per_window_max` in the current
        /// window (or is unknown): the caller closes it.
        pub fn admit(self: *Self, socket: Socket, now_ms: i64) bool {
            self.lock();
            defer self.unlock();
            for (&self.entries) |*maybe| {
                const entry = if (maybe.*) |*entry| entry else continue;
                if (!entry.socket.eql(socket)) continue;
                if (now_ms - entry.window_start_ms >= message_window_ms) {
                    entry.window_start_ms = now_ms;
                    entry.window_count = 0;
                }
                entry.window_count += 1;
                return entry.window_count <= messages_per_window_max;
            }
            return false;
        }

        /// The user has at least one socket.
        pub fn isOnline(self: *Self, user_id: api.UserId) bool {
            self.lock();
            defer self.unlock();
            return self.socketsOf(user_id) > 0;
        }

        /// Calls `presence.back(user_id)` under the lock when the user has a socket, so it is
        /// ordered against `remove`'s `gone`.
        pub fn markBackIfOnline(self: *Self, user_id: api.UserId, presence: anytype) void {
            self.lock();
            defer self.unlock();
            if (self.socketsOf(user_id) > 0) presence.back(user_id);
        }

        /// The socket's user, or null for an unknown socket.
        pub fn subscribeLobby(self: *Self, socket: Socket) ?api.UserId {
            self.lock();
            defer self.unlock();
            for (&self.entries) |*maybe| {
                const entry = if (maybe.*) |*entry| entry else continue;
                if (!entry.socket.eql(socket)) continue;
                entry.lobby_subscribed = true;
                return entry.user_id;
            }
            return null;
        }

        /// Ends the user's sockets; each `closed` event then removes its entry.
        pub fn closeUser(self: *Self, user_id: api.UserId) void {
            self.lock();
            defer self.unlock();
            for (&self.entries) |*maybe| {
                const entry = if (maybe.*) |*entry| entry else continue;
                if (entry.user_id != user_id) continue;
                entry.lobby_subscribed = false;
                entry.socket.close();
            }
        }

        /// Like `closeUser`, for the sockets of one session only.
        pub fn closeSession(self: *Self, session: *const sessions.Hash) void {
            self.lock();
            defer self.unlock();
            for (&self.entries) |*maybe| {
                const entry = if (maybe.*) |*entry| entry else continue;
                if (!std.mem.eql(u8, &entry.session, session)) continue;
                entry.lobby_subscribed = false;
                entry.socket.close();
            }
        }

        /// Distinct users with at least one socket.
        pub fn onlineCount(self: *Self) u32 {
            self.lock();
            defer self.unlock();
            var count: u32 = 0;
            for (self.entries, 0..) |maybe, index| {
                const entry = maybe orelse continue;
                const counted = for (self.entries[0..index]) |earlier| {
                    const other = earlier orelse continue;
                    if (other.user_id == entry.user_id) break true;
                } else false;
                if (!counted) count += 1;
            }
            return count;
        }

        pub fn nextSeq(self: *Self) u32 {
            self.lock();
            defer self.unlock();
            self.lobby_seq +%= 1;
            return self.lobby_seq;
        }

        /// `context.bytesFor(user_id)` picks what each lobby subscriber gets, if anything.
        pub fn sendToLobby(self: *Self, context: anytype) void {
            self.lock();
            defer self.unlock();
            const deadline_ms = self.deadline();
            for (self.entries) |maybe| {
                const entry = maybe orelse continue;
                if (!entry.lobby_subscribed) continue;
                const bytes = context.bytesFor(entry.user_id) orelse continue;
                send(entry.socket, bytes, deadline_ms);
            }
        }

        pub fn sendToUser(self: *Self, user_id: api.UserId, bytes: []const u8) void {
            self.lock();
            defer self.unlock();
            const deadline_ms = self.deadline();
            for (self.entries) |maybe| {
                const entry = maybe orelse continue;
                if (entry.user_id == user_id) send(entry.socket, bytes, deadline_ms);
            }
        }

        /// Under the lock like the others, so writes to one socket never wait on each other.
        pub fn sendToSocket(self: *Self, socket: Socket, bytes: []const u8) void {
            self.lock();
            defer self.unlock();
            send(socket, bytes, self.deadline());
        }

        /// A socket that cannot be written to is closed; its `closed` event removes it.
        fn send(socket: Socket, bytes: []const u8, deadline_ms: i64) void {
            socket.send(bytes, deadline_ms) catch |err| {
                std.log.scoped(.notify).debug("send failed, closing: {t}", .{err});
                socket.close();
            };
        }

        fn deadline(self: *Self) i64 {
            return std.Io.Clock.awake.now(self.io).toMilliseconds() + send_ms_max;
        }

        fn socketsOf(self: *const Self, user_id: api.UserId) u32 {
            var count: u32 = 0;
            for (self.entries) |maybe| {
                const entry = maybe orelse continue;
                if (entry.user_id == user_id) count += 1;
            }
            return count;
        }

        fn lock(self: *Self) void {
            self.mutex.lockUncancelable(self.io);
        }

        fn unlock(self: *Self) void {
            self.mutex.unlock(self.io);
        }
    };
}

const one: sessions.Hash = @splat(1);

const FakeSocket = struct {
    record: *Record,

    const Record = struct { sent: u32 = 0, closed: bool = false, broken: bool = false };

    fn send(socket: FakeSocket, _: []const u8, _: i64) !void {
        if (socket.record.broken) return error.BrokenPipe;
        socket.record.sent += 1;
    }

    fn close(socket: FakeSocket) void {
        socket.record.closed = true;
    }

    fn eql(a: FakeSocket, b: FakeSocket) bool {
        return a.record == b.record;
    }
};

const FakePresence = struct {
    back_count: u32 = 0,
    gone_count: u32 = 0,

    fn back(presence: *FakePresence, _: api.UserId) void {
        presence.back_count += 1;
    }

    fn gone(presence: *FakePresence, _: api.UserId) void {
        presence.gone_count += 1;
    }
};

const Everyone = struct {
    fn bytesFor(_: Everyone, _: api.UserId) ?[]const u8 {
        return "hello";
    }
};

test "users are counted once and go offline with their last socket" {
    var registry: Registry(FakeSocket, 3, 2) = .{ .io = std.testing.io };
    var presence: FakePresence = .{};
    var records: [4]FakeSocket.Record = @splat(.{});
    try std.testing.expect(try registry.add(.{ .record = &records[0] }, 1, one, &presence));
    try std.testing.expect(!try registry.add(.{ .record = &records[1] }, 1, one, &presence));
    try std.testing.expect(try registry.add(.{ .record = &records[2] }, 2, one, &presence));
    const full = registry.add(.{ .record = &records[3] }, 3, one, &presence);
    try std.testing.expectError(error.Full, full);
    try std.testing.expectEqual(@as(u32, 3), presence.back_count);
    try std.testing.expectEqual(@as(u32, 2), registry.onlineCount());
    try std.testing.expect(!registry.remove(.{ .record = &records[0] }, &presence).?.last);
    try std.testing.expectEqual(@as(u32, 0), presence.gone_count);
    try std.testing.expect(registry.remove(.{ .record = &records[1] }, &presence).?.last);
    try std.testing.expectEqual(@as(u32, 1), presence.gone_count);
    try std.testing.expectEqual(null, registry.remove(.{ .record = &records[3] }, &presence));
}

test "one user may hold only so many sockets" {
    var registry: Registry(FakeSocket, 4, 2) = .{ .io = std.testing.io };
    var presence: FakePresence = .{};
    var records: [4]FakeSocket.Record = @splat(.{});
    _ = try registry.add(.{ .record = &records[0] }, 1, one, &presence);
    _ = try registry.add(.{ .record = &records[1] }, 1, one, &presence);
    const refused = registry.add(.{ .record = &records[2] }, 1, one, &presence);
    try std.testing.expectError(error.TooManyForUser, refused);
    try std.testing.expect(try registry.add(.{ .record = &records[3] }, 2, one, &presence));
}

test "the lobby reaches subscribers only; a failed send closes the socket" {
    var registry: Registry(FakeSocket, 3, 1) = .{ .io = std.testing.io };
    var presence: FakePresence = .{};
    var records: [3]FakeSocket.Record = .{ .{}, .{ .broken = true }, .{} };
    for (&records, 1..) |*record, user_id| {
        _ = try registry.add(.{ .record = record }, @intCast(user_id), one, &presence);
    }
    _ = registry.subscribeLobby(.{ .record = &records[0] });
    _ = registry.subscribeLobby(.{ .record = &records[1] });
    registry.sendToLobby(Everyone{});
    try std.testing.expectEqual(@as(u32, 1), records[0].sent);
    try std.testing.expectEqual(@as(u32, 0), records[2].sent);
    try std.testing.expect(records[1].closed);
    registry.sendToUser(3, "start");
    try std.testing.expectEqual(@as(u32, 1), records[2].sent);
    registry.sendToSocket(.{ .record = &records[2] }, "snapshot");
    try std.testing.expectEqual(@as(u32, 2), records[2].sent);
}

test "a socket past its message rate is refused until the window passes" {
    var registry: Registry(FakeSocket, 2, 2) = .{ .io = std.testing.io };
    var presence: FakePresence = .{};
    var records: [2]FakeSocket.Record = @splat(.{});
    _ = try registry.add(.{ .record = &records[0] }, 1, one, &presence);
    const socket: FakeSocket = .{ .record = &records[0] };
    for (0..messages_per_window_max) |_| try std.testing.expect(registry.admit(socket, 5000));
    try std.testing.expect(!registry.admit(socket, 5999));
    try std.testing.expect(!registry.admit(.{ .record = &records[1] }, 5000));
    try std.testing.expect(registry.admit(socket, 5000 + message_window_ms));
    try std.testing.expect(registry.isOnline(1));
    try std.testing.expect(!registry.isOnline(2));
}

test "markBackIfOnline calls back only for a user with a socket" {
    var registry: Registry(FakeSocket, 2, 2) = .{ .io = std.testing.io };
    var presence: FakePresence = .{};
    var records: [1]FakeSocket.Record = @splat(.{});
    registry.markBackIfOnline(1, &presence);
    try std.testing.expectEqual(@as(u32, 0), presence.back_count);
    _ = try registry.add(.{ .record = &records[0] }, 1, one, &presence);
    registry.markBackIfOnline(1, &presence);
    try std.testing.expectEqual(@as(u32, 2), presence.back_count);
    registry.markBackIfOnline(2, &presence);
    try std.testing.expectEqual(@as(u32, 2), presence.back_count);
}

test "closing a user closes only their sockets and stops lobby sends to them" {
    var registry: Registry(FakeSocket, 3, 2) = .{ .io = std.testing.io };
    var presence: FakePresence = .{};
    var records: [3]FakeSocket.Record = @splat(.{});
    for (&records, [_]api.UserId{ 1, 1, 2 }) |*record, user_id| {
        _ = try registry.add(.{ .record = record }, user_id, one, &presence);
        _ = registry.subscribeLobby(.{ .record = record });
    }
    registry.closeUser(1);
    try std.testing.expect(records[0].closed and records[1].closed and !records[2].closed);
    registry.sendToLobby(Everyone{});
    try std.testing.expectEqual(@as(u32, 0), records[0].sent);
    try std.testing.expectEqual(@as(u32, 1), records[2].sent);
}

test "closing a session leaves the user's other sockets open" {
    var registry: Registry(FakeSocket, 2, 2) = .{ .io = std.testing.io };
    var presence: FakePresence = .{};
    var records: [2]FakeSocket.Record = @splat(.{});
    const other: sessions.Hash = @splat(2);
    _ = try registry.add(.{ .record = &records[0] }, 1, one, &presence);
    _ = try registry.add(.{ .record = &records[1] }, 1, other, &presence);
    registry.closeSession(&one);
    try std.testing.expect(records[0].closed);
    try std.testing.expect(!records[1].closed);
}
