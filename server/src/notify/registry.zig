//! The registry of open sockets. Sending happens under its lock, so a socket cannot be freed
//! while it is written to: `remove` waits.

const std = @import("std");
const api = @import("api");

/// Generic over the socket so tests need no network.
// ponytail: one lock around blocking writes, so one stalled client delays the rest until its
// write fails; a queue per socket if that is seen.
pub fn Registry(comptime Socket: type, comptime capacity: u32) type {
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
            lobby_subscribed: bool = false,
        };

        pub const Removed = struct {
            user_id: api.UserId,
            /// The user has no other socket: they are offline.
            last: bool,
        };

        /// True when this brought the user online.
        pub fn add(self: *Self, socket: Socket, user_id: api.UserId) error{Full}!bool {
            self.lock();
            defer self.unlock();
            const first = !self.isOnline(user_id);
            for (&self.entries) |*entry| {
                if (entry.* != null) continue;
                entry.* = .{ .socket = socket, .user_id = user_id };
                return first;
            }
            return error.Full;
        }

        /// Null for a socket that was never added.
        pub fn remove(self: *Self, socket: Socket) ?Removed {
            self.lock();
            defer self.unlock();
            for (&self.entries) |*entry| {
                const present = entry.* orelse continue;
                if (!present.socket.eql(socket)) continue;
                entry.* = null;
                return .{ .user_id = present.user_id, .last = !self.isOnline(present.user_id) };
            }
            return null;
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
            for (self.entries) |maybe| {
                const entry = maybe orelse continue;
                if (!entry.lobby_subscribed) continue;
                if (context.bytesFor(entry.user_id)) |bytes| send(entry.socket, bytes);
            }
        }

        pub fn sendToUser(self: *Self, user_id: api.UserId, bytes: []const u8) void {
            self.lock();
            defer self.unlock();
            for (self.entries) |maybe| {
                const entry = maybe orelse continue;
                if (entry.user_id == user_id) send(entry.socket, bytes);
            }
        }

        /// A socket that cannot be written to is closed; its `closed` event removes it.
        fn send(socket: Socket, bytes: []const u8) void {
            socket.send(bytes) catch |err| {
                std.log.scoped(.notify).debug("send failed, closing: {t}", .{err});
                socket.close();
            };
        }

        fn isOnline(self: *const Self, user_id: api.UserId) bool {
            for (self.entries) |maybe| {
                const entry = maybe orelse continue;
                if (entry.user_id == user_id) return true;
            }
            return false;
        }

        fn lock(self: *Self) void {
            self.mutex.lockUncancelable(self.io);
        }

        fn unlock(self: *Self) void {
            self.mutex.unlock(self.io);
        }
    };
}

const FakeSocket = struct {
    record: *Record,

    const Record = struct { sent: u32 = 0, closed: bool = false, broken: bool = false };

    fn send(socket: FakeSocket, _: []const u8) !void {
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

const Everyone = struct {
    fn bytesFor(_: Everyone, _: api.UserId) ?[]const u8 {
        return "hello";
    }
};

test "users are counted once and go offline with their last socket" {
    var registry: Registry(FakeSocket, 3) = .{ .io = std.testing.io };
    var records: [4]FakeSocket.Record = @splat(.{});
    try std.testing.expect(try registry.add(.{ .record = &records[0] }, 1));
    try std.testing.expect(!try registry.add(.{ .record = &records[1] }, 1));
    try std.testing.expect(try registry.add(.{ .record = &records[2] }, 2));
    try std.testing.expectError(error.Full, registry.add(.{ .record = &records[3] }, 3));
    try std.testing.expectEqual(@as(u32, 2), registry.onlineCount());
    try std.testing.expect(!registry.remove(.{ .record = &records[0] }).?.last);
    try std.testing.expect(registry.remove(.{ .record = &records[1] }).?.last);
    try std.testing.expectEqual(null, registry.remove(.{ .record = &records[3] }));
}

test "the lobby reaches subscribers only; a failed send closes the socket" {
    var registry: Registry(FakeSocket, 3) = .{ .io = std.testing.io };
    var records: [3]FakeSocket.Record = .{ .{}, .{ .broken = true }, .{} };
    for (&records, 1..) |*record, user_id| {
        _ = try registry.add(.{ .record = record }, @intCast(user_id));
    }
    _ = registry.subscribeLobby(.{ .record = &records[0] });
    _ = registry.subscribeLobby(.{ .record = &records[1] });
    registry.sendToLobby(Everyone{});
    try std.testing.expectEqual(@as(u32, 1), records[0].sent);
    try std.testing.expectEqual(@as(u32, 0), records[2].sent);
    try std.testing.expect(records[1].closed);
    registry.sendToUser(3, "start");
    try std.testing.expectEqual(@as(u32, 1), records[2].sent);
}
