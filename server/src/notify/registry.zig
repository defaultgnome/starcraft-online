//! The registry of open sockets and the channels they subscribe to.
//!
//! A channel is a named, ordered stream: `publish` gives each message the next `seq` of its
//! channel, and `subscribe` catches a socket up under the same lock, so nothing published falls
//! between the catch-up and the live messages.
//!
//! Lock order: channel mutex, then registry mutex, then lobby mutex. Nothing takes a channel
//! mutex while holding the registry or lobby lock. `Presence` (registry, then lobby) is the one
//! place the last two are held together. The registry mutex covers table edits and bookkeeping
//! only: it is never held across `Socket.send`. A send pins its entry instead
//! (`sends_in_flight`), and `remove` waits for the pins, so a socket is not freed while it is
//! written to.
//!
//! A slow socket therefore delays only publishes on channels it is subscribed to, by at most
//! `send_ms_max`, after which it is cut off. A step passed to `publish`, and `catchUp`, run under
//! the channel lock: they must not take another channel lock or publish.

const std = @import("std");
const assert = std.debug.assert;
const api = @import("api");
const http = @import("../http.zig");
const Auth = @import("../auth/Auth.zig");
const Name = @import("channel_name.zig").Name;
const Allocator = std.mem.Allocator;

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
/// Soft limit, channels one socket follows: the lobby, one game, its chat, and a spare. One more
/// is refused.
pub const subscriptions_per_socket_max = 4;

/// The server's open sockets.
pub const Sockets = Registry(http.Socket, sockets_max, sockets_per_user_max);

/// Generic over the socket so tests need no network. `Socket.send(bytes, deadline_ms)` must not
/// block past the deadline.
///
/// Soft limit, open channels: `capacity`, one per open game plus the lobby.
pub fn Registry(comptime Socket: type, comptime capacity: u32, comptime per_user_max: u32) type {
    return struct {
        io: std.Io,
        mutex: std.Io.Mutex = .init,
        entries: [capacity]?Entry = @splat(null),
        channels: [capacity]Channel = @splat(.{}),
        /// Signalled when an entry's `sends_in_flight` drops to 0.
        drained: std.Io.Condition = .init,

        const Self = @This();
        const Entry = struct {
            socket: Socket,
            user_id: api.UserId,
            /// The session that opened it: signing that one out closes it.
            session: Auth.Hash,
            /// A guest's messages keep its session (`hub`).
            guest: bool = false,
            /// Slots of `channels`: `closeChannel` clears them, so none outlives its channel.
            subscriptions: [subscriptions_per_socket_max]?u16 = @splat(null),
            /// Publishes and catch-ups writing to the socket now; `remove` waits for them.
            sends_in_flight: u32 = 0,
            /// `remove` is waiting: nothing new is sent to it.
            closing: bool = false,
            window_start_ms: i64 = 0,
            window_count: u32 = 0,

            fn isSubscribed(entry: *const Entry, slot: u16) bool {
                for (entry.subscriptions) |maybe| {
                    if (maybe == slot) return true;
                }
                return false;
            }

            /// False when all `subscriptions_per_socket_max` places are taken.
            fn subscribe(entry: *Entry, slot: u16) bool {
                if (entry.isSubscribed(slot)) return true;
                for (&entry.subscriptions) |*maybe| {
                    if (maybe.* != null) continue;
                    maybe.* = slot;
                    return true;
                }
                return false;
            }

            fn unsubscribe(entry: *Entry, slot: u16) void {
                for (&entry.subscriptions) |*maybe| {
                    if (maybe.* == slot) maybe.* = null;
                }
            }
        };

        /// `mutex` guards `seq`; `name` is written under this mutex and the registry's.
        const Channel = struct {
            name: ?Name = null,
            seq: u32 = 0,
            mutex: std.Io.Mutex = .init,
        };

        /// One message for one subscriber, in the publisher's arena.
        const Target = struct { socket: Socket, bytes: []const u8, index: u32 };

        pub const Removed = struct {
            user_id: api.UserId,
            /// The user has no other socket: they are offline.
            last: bool,
        };

        pub const OpenError = error{ Invalid, TooManyChannels };
        pub const SubscribeError = error{ UnknownChannel, TooManySubscriptions };

        /// Opens `name` (opening an open channel changes nothing). A new channel counts from
        /// seq 1. Soft limit: the caller reports `TooManyChannels` once.
        pub fn openChannel(self: *Self, text: []const u8) OpenError!void {
            const name = Name.init(text) catch return error.Invalid;
            self.lock();
            defer self.unlock();
            if (self.findChannel(&name) != null) return;
            for (&self.channels) |*channel| {
                if (channel.name != null) continue;
                // Not the mutex: a closer may still hold it, and others wait on it.
                channel.name = name;
                channel.seq = 0;
                return;
            }
            return error.TooManyChannels;
        }

        /// Drops every subscription to `name`. Waits for a publish on it that is running.
        pub fn closeChannel(self: *Self, text: []const u8) void {
            const name = Name.init(text) catch return;
            const slot = self.lockChannel(&name) catch return;
            const channel = &self.channels[slot];
            defer channel.mutex.unlock(self.io);
            self.lock();
            defer self.unlock();
            for (&self.entries) |*maybe| {
                const entry = if (maybe.*) |*entry| entry else continue;
                entry.unsubscribe(slot);
            }
            channel.name = null;
            channel.seq = 0;
        }

        /// `closeChannel`, unless a socket follows `name`. True when no channel is left.
        pub fn closeChannelIfEmpty(self: *Self, text: []const u8) bool {
            const name = Name.init(text) catch return true;
            const slot = self.lockChannel(&name) catch return true;
            const channel = &self.channels[slot];
            defer channel.mutex.unlock(self.io);
            self.lock();
            defer self.unlock();
            if (self.isFollowed(slot)) return false;
            channel.name = null;
            channel.seq = 0;
            return true;
        }

        pub fn hasSubscribers(self: *Self, text: []const u8) bool {
            const name = Name.init(text) catch return false;
            self.lock();
            defer self.unlock();
            const slot = self.findChannel(&name) orelse return false;
            return self.isFollowed(slot);
        }

        /// Ends the sockets that follow `name`, so their tabs reconnect and subscribe again.
        pub fn closeSubscribers(self: *Self, text: []const u8) void {
            const name = Name.init(text) catch return;
            const slot = self.lockChannel(&name) catch return;
            defer self.channels[slot].mutex.unlock(self.io);
            self.closeMatching(struct {
                slot: u16,
                fn matches(match: @This(), entry: *const Entry) bool {
                    return entry.isSubscribed(match.slot);
                }
            }{ .slot = slot });
        }

        /// Needs the registry lock.
        fn isFollowed(self: *Self, slot: u16) bool {
            for (&self.entries) |*maybe| {
                const entry = if (maybe.*) |*entry| entry else continue;
                if (entry.isSubscribed(slot)) return true;
            }
            return false;
        }

        /// Follows `name` and sends the socket what `source.catchUp(arena, user_id, last_seq,
        /// seq)` returns, `seq` being that of the channel's last message. Both happen under the
        /// channel lock. An unknown socket, or one being removed, is ignored.
        pub fn subscribe(
            self: *Self,
            text: []const u8,
            socket: Socket,
            last_seq: u32,
            arena: Allocator,
            source: anytype,
        ) !void {
            const name = Name.init(text) catch return error.UnknownChannel;
            const slot = try self.lockChannel(&name);
            const channel = &self.channels[slot];
            defer channel.mutex.unlock(self.io);
            const pinned = try self.follow(slot, socket) orelse return;
            defer self.unpin(&.{pinned.index});
            const bytes = source.catchUp(arena, pinned.user_id, last_seq, channel.seq) catch |err| {
                // Not following what it was never told: the caller decides about the socket.
                self.unsubscribe(text, socket);
                return err;
            };
            send(socket, bytes, self.deadline());
        }

        pub fn unsubscribe(self: *Self, text: []const u8, socket: Socket) void {
            const name = Name.init(text) catch return;
            self.lock();
            defer self.unlock();
            const slot = self.findChannel(&name) orelse return;
            const index = self.find(socket) orelse return;
            self.entries[index].?.unsubscribe(slot);
        }

        /// Sends to one socket outside any channel (a notice). Only from that socket's own
        /// reader, which `remove` has not yet cleared, so it is not freed meanwhile.
        pub fn sendTo(self: *Self, socket: Socket, bytes: []const u8) void {
            send(socket, bytes, self.deadline());
        }

        /// Gives the next `seq` of `name` to what `step.run(arena, seq)` returns, and sends it to
        /// the subscribers `fanout.bytesFor(user_id)` picks. A step that returns null or an
        /// error consumes no seq. The step runs under the channel lock, so the state change it
        /// makes and its seq are ordered the same way. A send that fails closes its socket.
        pub fn publish(self: *Self, text: []const u8, arena: Allocator, step: anytype) !void {
            const name = Name.init(text) catch return error.UnknownChannel;
            const slot = try self.lockChannel(&name);
            const channel = &self.channels[slot];
            defer channel.mutex.unlock(self.io);
            // Hard limit: 2^32 messages on one channel; a server restart is far sooner.
            assert(channel.seq < std.math.maxInt(u32));
            const fanout = try step.run(arena, channel.seq + 1) orelse return;
            channel.seq += 1;
            const targets = try self.pinSubscribers(slot, arena, fanout);
            const deadline_ms = self.deadline();
            for (targets) |target| send(target.socket, target.bytes, deadline_ms);
            self.unpinTargets(targets);
        }

        /// True when this brought the user online. `presence.back(user_id)` runs under the
        /// lock, so it cannot cross a `remove` of the same user's last socket.
        pub fn add(
            self: *Self,
            socket: Socket,
            user_id: api.UserId,
            session: Auth.Hash,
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

        /// Null for a socket that was never added. Waits for the sends to it that are running
        /// (each ends by its deadline), so the caller may free the socket after. Then
        /// `presence.gone(user_id)` runs under the lock when this was the user's last socket.
        pub fn remove(self: *Self, socket: Socket, presence: anytype) ?Removed {
            self.lock();
            defer self.unlock();
            const index = self.find(socket) orelse return null;
            const entry = &self.entries[index].?;
            if (entry.closing) return null;
            entry.closing = true;
            entry.subscriptions = @splat(null);
            while (entry.sends_in_flight > 0) self.drained.waitUncancelable(self.io, &self.mutex);
            // Only this call empties the entry, so it is still there.
            const user_id = entry.user_id;
            self.entries[index] = null;
            const last = self.socketsOf(user_id) == 0;
            if (last) presence.gone(user_id);
            return .{ .user_id = user_id, .last = last };
        }

        /// False when `socket` has sent more than `messages_per_window_max` in the current
        /// window (or is unknown): the caller closes it.
        pub fn admit(self: *Self, socket: Socket, now_ms: i64) bool {
            self.lock();
            defer self.unlock();
            const entry = &self.entries[self.find(socket) orelse return false].?;
            if (now_ms - entry.window_start_ms >= message_window_ms) {
                entry.window_start_ms = now_ms;
                entry.window_count = 0;
            }
            entry.window_count += 1;
            return entry.window_count <= messages_per_window_max;
        }

        /// Whose socket it is; null for an unknown one.
        pub fn userOf(self: *Self, socket: Socket) ?api.UserId {
            self.lock();
            defer self.unlock();
            const index = self.find(socket) orelse return null;
            return self.entries[index].?.user_id;
        }

        /// The session a socket was opened with; null for an unknown one.
        pub fn sessionOf(self: *Self, socket: Socket) ?Auth.Hash {
            self.lock();
            defer self.unlock();
            const index = self.find(socket) orelse return null;
            return self.entries[index].?.session;
        }

        pub fn markGuest(self: *Self, socket: Socket) void {
            self.lock();
            defer self.unlock();
            const index = self.find(socket) orelse return;
            self.entries[index].?.guest = true;
        }

        /// `sessionOf`, for a guest's socket only.
        pub fn guestSessionOf(self: *Self, socket: Socket) ?Auth.Hash {
            self.lock();
            defer self.unlock();
            const index = self.find(socket) orelse return null;
            const entry = &self.entries[index].?;
            return if (entry.guest) entry.session else null;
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

        /// Ends the user's sockets; each `closed` event then removes its entry.
        pub fn closeUser(self: *Self, user_id: api.UserId) void {
            self.closeMatching(struct {
                user_id: api.UserId,
                fn matches(match: @This(), entry: *const Entry) bool {
                    return entry.user_id == match.user_id;
                }
            }{ .user_id = user_id });
        }

        /// Like `closeUser`, for the sockets of one session only.
        pub fn closeSession(self: *Self, session: *const Auth.Hash) void {
            self.closeMatching(struct {
                session: *const Auth.Hash,
                fn matches(match: @This(), entry: *const Entry) bool {
                    return std.mem.eql(u8, &entry.session, match.session);
                }
            }{ .session = session });
        }

        /// `close` waits for the socket's connection lock, which a publisher mid-send holds, so
        /// it is not called under the registry lock: the matching entries are pinned, and
        /// closed after the unlock.
        fn closeMatching(self: *Self, match: anytype) void {
            var targets: [capacity]Target = undefined;
            var count: u32 = 0;
            {
                self.lock();
                defer self.unlock();
                for (&self.entries, 0..) |*maybe, index| {
                    const entry = if (maybe.*) |*entry| entry else continue;
                    if (!match.matches(entry)) continue;
                    targets[count] = .{
                        .socket = entry.socket,
                        .bytes = &.{},
                        .index = @intCast(index),
                    };
                    count += 1;
                    entry.sends_in_flight += 1;
                }
            }
            for (targets[0..count]) |target| target.socket.close();
            self.unpinTargets(targets[0..count]);
        }

        /// Distinct users with at least one socket.
        pub fn onlineCount(self: *Self) u32 {
            self.lock();
            defer self.unlock();
            var count: u32 = 0;
            for (&self.entries, 0..) |*maybe, index| {
                const entry = if (maybe.*) |*entry| entry else continue;
                const counted = for (self.entries[0..index]) |*earlier| {
                    const other = if (earlier.*) |*other| other else continue;
                    if (other.user_id == entry.user_id) break true;
                } else false;
                if (!counted) count += 1;
            }
            return count;
        }

        const Followed = struct { index: u32, user_id: api.UserId };

        /// Registry lock: adds `name` to the socket's subscriptions and pins its entry. Null for
        /// an unknown or closing socket.
        fn follow(self: *Self, slot: u16, socket: Socket) !?Followed {
            self.lock();
            defer self.unlock();
            const index = self.find(socket) orelse return null;
            const entry = &self.entries[index].?;
            if (entry.closing) return null;
            if (!entry.subscribe(slot)) return error.TooManySubscriptions;
            entry.sends_in_flight += 1;
            return .{ .index = index, .user_id = entry.user_id };
        }

        /// Registry lock: pins and lists the subscribers `fanout` has something for.
        fn pinSubscribers(
            self: *Self,
            slot: u16,
            arena: Allocator,
            fanout: anytype,
        ) ![]const Target {
            self.lock();
            defer self.unlock();
            var targets: std.ArrayList(Target) = .empty;
            for (&self.entries, 0..) |*maybe, index| {
                const entry = if (maybe.*) |*entry| entry else continue;
                if (entry.closing or !entry.isSubscribed(slot)) continue;
                const bytes = fanout.bytesFor(entry.user_id) orelse continue;
                targets.append(arena, .{
                    .socket = entry.socket,
                    .bytes = bytes,
                    .index = @intCast(index),
                }) catch |err| {
                    self.unpinLocked(targets.items);
                    return err;
                };
                entry.sends_in_flight += 1;
            }
            return targets.items;
        }

        fn unpinTargets(self: *Self, targets: []const Target) void {
            self.lock();
            defer self.unlock();
            self.unpinLocked(targets);
        }

        fn unpin(self: *Self, indexes: []const u32) void {
            self.lock();
            defer self.unlock();
            for (indexes) |index| self.unpinOne(index);
        }

        fn unpinLocked(self: *Self, targets: []const Target) void {
            for (targets) |target| self.unpinOne(target.index);
        }

        fn unpinOne(self: *Self, index: u32) void {
            const entry = &self.entries[index].?;
            assert(entry.sends_in_flight > 0);
            entry.sends_in_flight -= 1;
            if (entry.sends_in_flight == 0) self.drained.broadcast(self.io);
        }

        /// Locks the channel named `name`. The registry lock is taken and released first: the
        /// order is channel, then registry.
        fn lockChannel(self: *Self, name: *const Name) error{UnknownChannel}!u16 {
            self.lock();
            const found = self.findChannel(name);
            self.unlock();
            const slot = found orelse return error.UnknownChannel;
            const channel = &self.channels[slot];
            channel.mutex.lockUncancelable(self.io);
            // Closed (and maybe reopened as another) while this waited.
            const held = if (channel.name) |*held| held else null;
            if (held != null and held.?.eql(name)) return slot;
            channel.mutex.unlock(self.io);
            return error.UnknownChannel;
        }

        /// Needs the registry lock, or the channel's.
        fn findChannel(self: *Self, name: *const Name) ?u16 {
            for (&self.channels, 0..) |*channel, slot| {
                const held = if (channel.name) |*held| held else continue;
                if (held.eql(name)) return @intCast(slot);
            }
            return null;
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

        fn find(self: *Self, socket: Socket) ?u32 {
            for (&self.entries, 0..) |*maybe, index| {
                const entry = if (maybe.*) |*entry| entry else continue;
                if (entry.socket.eql(socket)) return @intCast(index);
            }
            return null;
        }

        fn socketsOf(self: *Self, user_id: api.UserId) u32 {
            var count: u32 = 0;
            for (&self.entries) |*maybe| {
                const entry = if (maybe.*) |*entry| entry else continue;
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

const one: Auth.Hash = @splat(1);

const FakeSocket = struct {
    record: *Record,

    const Record = struct {
        mutex: std.Io.Mutex = .init,
        sent: u32 = 0,
        closed: bool = false,
        broken: bool = false,
        /// The text of each message, when it is a number: a `seq`.
        seqs: [1100]u32 = undefined,
        /// `send` waits for it, when set.
        gate: ?*std.Io.Event = null,
        entered: std.atomic.Value(bool) = .init(false),
    };

    fn send(socket: FakeSocket, bytes: []const u8, _: i64) !void {
        const record = socket.record;
        const io = std.testing.io;
        if (record.gate) |gate| {
            record.entered.store(true, .release);
            gate.waitUncancelable(io);
        }
        record.mutex.lockUncancelable(io);
        defer record.mutex.unlock(io);
        if (record.broken) return error.BrokenPipe;
        if (record.sent < record.seqs.len) {
            record.seqs[record.sent] = std.fmt.parseInt(u32, bytes, 10) catch 0;
        }
        record.sent += 1;
    }

    fn close(socket: FakeSocket) void {
        const io = std.testing.io;
        socket.record.mutex.lockUncancelable(io);
        defer socket.record.mutex.unlock(io);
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

/// Publishes its own seq as text to everyone, or nothing, or fails.
const Step = struct {
    mode: enum { count, skip, fail } = .count,

    const Fanout = struct {
        bytes: []const u8,

        fn bytesFor(fanout: Fanout, _: api.UserId) ?[]const u8 {
            return fanout.bytes;
        }
    };

    fn run(step: Step, arena: Allocator, seq: u32) !?Fanout {
        return switch (step.mode) {
            .count => .{ .bytes = try std.fmt.allocPrint(arena, "{d}", .{seq}) },
            .skip => null,
            .fail => error.StepFailed,
        };
    }
};

/// Records what a subscribe asked for and answers "snapshot" (or the seq, as text).
const Source = struct {
    asked_last: *u32,
    asked_seq: *u32,

    fn catchUp(source: Source, arena: Allocator, _: api.UserId, last: u32, seq: u32) ![]const u8 {
        source.asked_last.* = last;
        source.asked_seq.* = seq;
        return std.fmt.allocPrint(arena, "{d}", .{seq});
    }
};

const Fixture = struct {
    registry: Registry(FakeSocket, 6, 6) = .{ .io = std.testing.io },
    presence: FakePresence = .{},
    records: [6]FakeSocket.Record = @splat(.{}),
    arena: std.heap.ArenaAllocator = .init(std.testing.allocator),
    asked_last: u32 = 0,
    asked_seq: u32 = 0,

    fn deinit(f: *Fixture) void {
        f.arena.deinit();
    }

    fn socket(f: *Fixture, index: usize) FakeSocket {
        return .{ .record = &f.records[index] };
    }

    /// Adds socket `index` as user `index + 1`.
    fn add(f: *Fixture, index: usize) !void {
        const user_id: api.UserId = @intCast(index + 1);
        _ = try f.registry.add(f.socket(index), user_id, one, &f.presence);
    }

    fn subscribe(f: *Fixture, name: []const u8, index: usize, last: u32) !void {
        const source: Source = .{ .asked_last = &f.asked_last, .asked_seq = &f.asked_seq };
        try f.registry.subscribe(name, f.socket(index), last, f.arena.allocator(), source);
    }

    fn publish(f: *Fixture, name: []const u8, step: Step) !void {
        try f.registry.publish(name, f.arena.allocator(), step);
    }
};

test "channels count seq independently; a step that returns null or fails consumes none" {
    var f: Fixture = .{};
    defer f.deinit();
    try f.add(0);
    try f.registry.openChannel("lobby");
    try f.registry.openChannel("game:1");
    try f.subscribe("lobby", 0, 0);
    try f.subscribe("game:1", 0, 0);
    // The catch-up message is the channel's seq, here 0 for both.
    try f.publish("lobby", .{});
    try f.publish("lobby", .{ .mode = .skip });
    try std.testing.expectError(error.StepFailed, f.publish("lobby", .{ .mode = .fail }));
    try f.publish("lobby", .{});
    try f.publish("game:1", .{});
    const seqs = f.records[0].seqs[0..f.records[0].sent];
    try std.testing.expectEqualSlices(u32, &.{ 0, 0, 1, 2, 1 }, seqs);
    try std.testing.expectError(error.UnknownChannel, f.publish("game:2", .{}));
}

test "subscribe catches one socket up at the channel's seq; later publishes reach it" {
    var f: Fixture = .{};
    defer f.deinit();
    try f.add(0);
    try f.add(1);
    try f.registry.openChannel("lobby");
    try f.publish("lobby", .{});
    try f.subscribe("lobby", 0, 7);
    try std.testing.expectEqual(@as(u32, 7), f.asked_last);
    try std.testing.expectEqual(@as(u32, 1), f.asked_seq);
    try std.testing.expectEqual(@as(u32, 0), f.records[1].sent);
    try f.publish("lobby", .{});
    try f.subscribe("lobby", 1, 0);
    try std.testing.expectEqual(@as(u32, 2), f.asked_seq);
    try f.publish("lobby", .{});
    try std.testing.expectEqualSlices(u32, &.{ 1, 2, 3 }, f.records[0].seqs[0..3]);
    try std.testing.expectEqualSlices(u32, &.{ 2, 3 }, f.records[1].seqs[0..2]);
    try std.testing.expectError(error.UnknownChannel, f.subscribe("game:9", 0, 0));
    try std.testing.expectError(error.UnknownChannel, f.subscribe("room:1", 0, 0));
}

test "a socket's session is known while it is registered" {
    const registry = try std.testing.allocator.create(Registry(FakeSocket, 2, 2));
    defer std.testing.allocator.destroy(registry);
    registry.* = .{ .io = std.testing.io };
    var record: FakeSocket.Record = .{};
    const socket: FakeSocket = .{ .record = &record };
    var presence: FakePresence = .{};
    try std.testing.expectEqual(null, registry.sessionOf(socket));
    _ = try registry.add(socket, 1, @splat(7), &presence);
    try std.testing.expectEqual(@as(Auth.Hash, @splat(7)), registry.sessionOf(socket).?);
}

test "only a socket marked as a guest's gives a guest session" {
    var fixture: Fixture = .{};
    defer fixture.deinit();
    const registry = &fixture.registry;
    try fixture.add(0);
    const socket = fixture.socket(0);
    try std.testing.expectEqual(null, registry.guestSessionOf(socket));
    registry.markGuest(socket);
    try std.testing.expectEqual(registry.sessionOf(socket).?, registry.guestSessionOf(socket).?);
}

test "a socket follows only so many channels" {
    var f: Fixture = .{};
    defer f.deinit();
    try f.add(0);
    const names = [_][]const u8{ "lobby", "game:1", "game:2", "chat:1", "chat:2" };
    for (names) |name| try f.registry.openChannel(name);
    for (names[0..subscriptions_per_socket_max]) |name| try f.subscribe(name, 0, 0);
    // Following one again is no new place.
    try f.subscribe("lobby", 0, 0);
    const refused = f.subscribe("chat:2", 0, 0);
    try std.testing.expectError(error.TooManySubscriptions, refused);
    f.registry.unsubscribe("game:1", f.socket(0));
    try f.subscribe("chat:2", 0, 0);
}

test "reopening a slot leaves its mutex to whoever holds it" {
    var registry: Registry(FakeSocket, 2, 2) = .{ .io = std.testing.io };
    const held = &registry.channels[0].mutex;
    held.lockUncancelable(std.testing.io);
    defer held.unlock(std.testing.io);
    try registry.openChannel("game:1");
    try std.testing.expect(!held.tryLock());
}

test "a followed channel is not closed as empty; closing its subscribers closes only them" {
    var registry: Registry(FakeSocket, 3, 3) = .{ .io = std.testing.io };
    var records: [2]FakeSocket.Record = @splat(.{});
    var presence: FakePresence = .{};
    const follower: FakeSocket = .{ .record = &records[0] };
    const other: FakeSocket = .{ .record = &records[1] };
    _ = try registry.add(follower, 1, one, &presence);
    _ = try registry.add(other, 2, one, &presence);
    try registry.openChannel("game:1");
    _ = try registry.follow(0, follower);
    registry.unpin(&.{0});
    try std.testing.expect(registry.hasSubscribers("game:1"));
    try std.testing.expect(!registry.closeChannelIfEmpty("game:1"));
    registry.closeSubscribers("game:1");
    try std.testing.expect(records[0].closed);
    try std.testing.expect(!records[1].closed);
    registry.unsubscribe("game:1", follower);
    try std.testing.expect(registry.closeChannelIfEmpty("game:1"));
    try std.testing.expect(!registry.hasSubscribers("game:1"));
}

test "channels are a soft limit" {
    var registry: Registry(FakeSocket, 4, 4) = .{ .io = std.testing.io };
    for (0..4) |index| {
        var buffer: [16]u8 = undefined;
        try registry.openChannel(try std.fmt.bufPrint(&buffer, "game:{d}", .{index}));
    }
    try registry.openChannel("game:0");
    try std.testing.expectError(error.TooManyChannels, registry.openChannel("game:9"));
    try std.testing.expectError(error.Invalid, registry.openChannel("nope"));
    registry.closeChannel("game:0");
    try registry.openChannel("game:9");
}

test "unsubscribe, remove and closeChannel stop delivery" {
    var f: Fixture = .{};
    defer f.deinit();
    for (0..3) |index| try f.add(index);
    try f.registry.openChannel("lobby");
    for (0..3) |index| try f.subscribe("lobby", index, 0);
    f.registry.unsubscribe("lobby", f.socket(0));
    try std.testing.expect(f.registry.remove(f.socket(1), &f.presence) != null);
    try f.publish("lobby", .{});
    try std.testing.expectEqual(@as(u32, 1), f.records[0].sent);
    try std.testing.expectEqual(@as(u32, 1), f.records[1].sent);
    try std.testing.expectEqual(@as(u32, 2), f.records[2].sent);
    f.registry.closeChannel("lobby");
    try std.testing.expectError(error.UnknownChannel, f.publish("lobby", .{}));
    try f.registry.openChannel("lobby");
    try f.publish("lobby", .{});
    try std.testing.expectEqual(@as(u32, 2), f.records[2].sent);
    // The counter restarted with the channel.
    try f.subscribe("lobby", 2, 0);
    try std.testing.expectEqual(@as(u32, 1), f.asked_seq);
}

test "a failed send closes the socket" {
    var f: Fixture = .{};
    defer f.deinit();
    for (0..3) |index| try f.add(index);
    try f.registry.openChannel("lobby");
    for (0..2) |index| try f.subscribe("lobby", index, 0);
    f.records[1].broken = true;
    try f.publish("lobby", .{});
    try std.testing.expectEqual(@as(u32, 2), f.records[0].sent);
    try std.testing.expectEqual(@as(u32, 0), f.records[2].sent);
    try std.testing.expect(f.records[1].closed);
    try std.testing.expect(!f.records[0].closed);
}

const Publisher = struct {
    fn run(registry: anytype, count: u32) void {
        var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena.deinit();
        for (0..count) |_| {
            registry.publish("lobby", arena.allocator(), Step{}) catch @panic("publish failed");
        }
    }
};

test "two threads publishing on one channel are delivered in order, without gaps" {
    var f: Fixture = .{};
    defer f.deinit();
    try f.add(0);
    try f.registry.openChannel("lobby");
    try f.registry.subscribe("lobby", f.socket(0), 0, f.arena.allocator(), Source{
        .asked_last = &f.asked_last,
        .asked_seq = &f.asked_seq,
    });
    const each = 500;
    const threads = [2]std.Thread{
        try std.Thread.spawn(.{}, Publisher.run, .{ &f.registry, each }),
        try std.Thread.spawn(.{}, Publisher.run, .{ &f.registry, each }),
    };
    for (threads) |thread| thread.join();
    try std.testing.expectEqual(@as(u32, 2 * each + 1), f.records[0].sent);
    for (f.records[0].seqs[0 .. 2 * each + 1], 0..) |seq, index| {
        try std.testing.expectEqual(@as(u32, @intCast(index)), seq);
    }
}

const Remover = struct {
    fn run(f: *Fixture, index: usize, done: *std.atomic.Value(bool)) void {
        _ = f.registry.remove(f.socket(index), &f.presence);
        done.store(true, .release);
    }
};

test "a slow socket delays only its own channels; remove waits for its send" {
    var f: Fixture = .{};
    defer f.deinit();
    var gate: std.Io.Event = .unset;
    try f.add(0);
    try f.registry.openChannel("lobby");
    try f.registry.openChannel("game:1");
    try f.subscribe("lobby", 0, 0);
    f.records[0].gate = &gate;
    const publisher = try std.Thread.spawn(.{}, Publisher.run, .{ &f.registry, 1 });
    while (!f.records[0].entered.load(.acquire)) std.atomic.spinLoopHint();
    // The send to socket 0 is blocked: all of these still return.
    try f.add(1);
    try std.testing.expectEqual(@as(u32, 2), f.registry.onlineCount());
    try f.subscribe("game:1", 1, 0);
    try f.publish("game:1", .{});
    try std.testing.expectEqual(@as(u32, 2), f.records[1].sent);
    var removed: std.atomic.Value(bool) = .init(false);
    const remover = try std.Thread.spawn(.{}, Remover.run, .{ &f, 0, &removed });
    std.testing.io.sleep(.fromMilliseconds(30), .awake) catch {};
    try std.testing.expect(!removed.load(.acquire));
    gate.set(std.testing.io);
    publisher.join();
    remover.join();
    try std.testing.expect(removed.load(.acquire));
    try std.testing.expectEqual(@as(u32, 1), f.registry.onlineCount());
}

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

test "closing a user closes only their sockets" {
    var registry: Registry(FakeSocket, 3, 2) = .{ .io = std.testing.io };
    var presence: FakePresence = .{};
    var records: [3]FakeSocket.Record = @splat(.{});
    for (&records, [_]api.UserId{ 1, 1, 2 }) |*record, user_id| {
        _ = try registry.add(.{ .record = record }, user_id, one, &presence);
    }
    registry.closeUser(1);
    try std.testing.expect(records[0].closed and records[1].closed and !records[2].closed);
}

test "closing a session leaves the user's other sockets open" {
    var registry: Registry(FakeSocket, 2, 2) = .{ .io = std.testing.io };
    var presence: FakePresence = .{};
    var records: [2]FakeSocket.Record = @splat(.{});
    const other: Auth.Hash = @splat(2);
    _ = try registry.add(.{ .record = &records[0] }, 1, one, &presence);
    _ = try registry.add(.{ .record = &records[1] }, 1, other, &presence);
    registry.closeSession(&one);
    try std.testing.expect(records[0].closed);
    try std.testing.expect(!records[1].closed);
}

// The server holds `Sockets` inside `App`, and a test or a small thread may hold `App` on a stack
// (Windows: 1 MB). Subscriptions are slot numbers, not names, to stay under this budget.
const sockets_bytes_max = 256 * 1024;

test "the server's sockets fit their size budget" {
    try std.testing.expect(@sizeOf(Sockets) <= sockets_bytes_max);
}
