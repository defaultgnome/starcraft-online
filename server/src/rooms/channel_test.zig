//! The game channel against sockets that only record, and an in-memory store.

const std = @import("std");
const api = @import("api");
const envelope = @import("envelope");
const registry = @import("../notify/registry.zig");
const channel = @import("channel.zig");
const games = @import("../games/access.zig");
const users = @import("../store/users.zig");
const RoomHost = @import("RoomHost.zig");
const Fixture = @import("room_test.zig").Fixture;
const Allocator = std.mem.Allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const FakeSocket = struct {
    record: *Record,

    const Record = struct {
        arena: Allocator,
        sent: std.ArrayList([]const u8) = .empty,
        closed: bool = false,

        /// The latest message.
        fn last(record: *const Record) !envelope.ServerEnvelope {
            return std.json.parseFromSliceLeaky(
                envelope.ServerEnvelope,
                record.arena,
                record.sent.items[record.sent.items.len - 1],
                .{},
            );
        }
    };

    pub fn send(socket: FakeSocket, bytes: []const u8, _: i64) !void {
        const record = socket.record;
        try record.sent.append(record.arena, try record.arena.dupe(u8, bytes));
    }

    pub fn close(socket: FakeSocket) void {
        socket.record.closed = true;
    }

    pub fn eql(a: FakeSocket, b: FakeSocket) bool {
        return a.record == b.record;
    }
};

const Server = struct {
    io: std.Io,
    gpa: Allocator,
    sockets: registry.Registry(FakeSocket, 4, 4),
    rooms: RoomHost,
};

const Presence = struct {
    pub fn back(_: Presence, _: api.UserId) void {}
};

/// The two players and a spectator, each with one socket.
const Table = struct {
    game: Fixture,
    server: Server,
    records: [3]FakeSocket.Record,

    fn init(table: *Table, clock_minutes: ?u32) !void {
        try table.game.init(clock_minutes);
        table.server = .{
            .io = std.testing.io,
            .gpa = std.testing.allocator,
            .sockets = .{ .io = std.testing.io },
            .rooms = .init(std.testing.io, std.testing.allocator, &table.game.store),
        };
        const arena = table.game.arena.allocator();
        for (&table.records, 0..) |*record, index| {
            record.* = .{ .arena = arena };
            const user_id: api.UserId = @intCast(index + 1);
            const session = @as([32]u8, @splat(0));
            _ = try table.server.sockets.add(.{ .record = record }, user_id, session, Presence{});
        }
    }

    fn deinit(table: *Table) void {
        table.server.rooms.deinit();
        table.game.deinit();
    }

    fn socket(table: *Table, index: usize) FakeSocket {
        return .{ .record = &table.records[index] };
    }

    fn subscribeAll(table: *Table) !void {
        const arena = table.game.arena.allocator();
        for (0..table.records.len) |index| {
            try channel.subscribe(&table.server, arena, table.socket(index), 1, 9, 100_000);
        }
    }
};

test "a subscribe gets the view; a command reaches all, with the ack for its sender" {
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.subscribeAll();
    for (&table.records) |*record| {
        const first = try record.last();
        try expectEqual(@as(u32, 0), first.seq);
        try expect(first.message == .view);
    }
    const sent = table.game.replay.commands[0];
    const sender: usize = sent.player;
    const asking = table.socket(sender);
    try channel.command(&table.server, arena, asking, 1, 77, sent.command, 101_000);
    const room = table.server.rooms.locate(1).?;
    for (&table.records, 0..) |*record, index| {
        const got = try record.last();
        try expectEqual(@as(u32, 1), got.seq);
        const events = got.message.events;
        try expectEqual(if (index == sender) @as(?u32, 77) else null, events.ack);
        const seat: ?u8 = if (index < 2) @intCast(index) else null;
        try std.testing.expectEqualStrings(try room.hashFor(arena, seat), events.hash);
    }
}

test "a refusal goes to the sender alone, at seq 0" {
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.subscribeAll();
    try channel.command(&table.server, arena, table.socket(2), 1, 5, .concede, 101_000);
    const got = try table.records[2].last();
    try expectEqual(@as(u32, 0), got.seq);
    try expectEqual(.not_seated, got.message.reject.reason.room);
    try expectEqual(@as(usize, 1), table.records[0].sent.items.len);
}

test "a clock that runs out is announced; both play on; a finished room leaves memory" {
    var table: Table = undefined;
    try table.init(1);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.subscribeAll();
    channel.tick(&table.server, arena, 160_000);
    const flagged = try table.records[2].last();
    try expectEqual(.time, flagged.message.room.room.result.?.reason);
    for (0..2) |index| {
        try channel.agree(&table.server, arena, table.socket(index), 1, .play_on, 161_000);
    }
    try expect((try table.records[2].last()).message.room.room.untimed);
    // Watched, however long it idles.
    channel.tick(&table.server, arena, 100_000_000);
    try expect(table.server.rooms.locate(1) != null);
    // Idle, but still watched.
    channel.tick(&table.server, arena, 200_000_000);
    try expect(table.server.rooms.locate(1) != null);
    for (0..3) |index| table.server.sockets.unsubscribe("game:1", table.socket(index));
    channel.tick(&table.server, arena, 200_000_000);
    try expectEqual(null, table.server.rooms.locate(1));
}

test "a game that does not exist has no room" {
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    const missing = channel.subscribe(&table.server, arena, table.socket(0), 9, 0, 100_000);
    try std.testing.expectError(error.GameNotFound, missing);
}

test "rooms are a soft limit: a watched game stays, an unwatched one makes way" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var table: Table = undefined;
    try table.init(60);
    defer table.deinit();
    const rooms = &table.server.rooms;
    // Games 2 to one past the limit, like game 1.
    for (2..RoomHost.rooms_max + 2) |id| try table.game.copyGame(@intCast(id));
    // Channels for these are not needed: only the rooms are counted.
    var channels: Channels = .{};
    for (1..RoomHost.rooms_max + 1) |id| try rooms.ensure(&channels, @intCast(id), 100);
    const one_more = RoomHost.rooms_max + 1;
    channels.watched = true;
    try expect(!rooms.hasSpace(&channels));
    try std.testing.expectError(error.RoomsFull, rooms.ensure(&channels, one_more, 102));
    channels.watched = false;
    try expect(rooms.hasSpace(&channels));
    try rooms.ensure(&channels, one_more, 102);
    try expect(rooms.locate(one_more) != null);
}

test "an unwatched untimed game leaves memory when idle, and comes back from its log" {
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.subscribeAll();
    const sent = table.game.replay.commands[0];
    const asking = table.socket(sent.player);
    try channel.command(&table.server, arena, asking, 1, 1, sent.command, 101_000);
    const hash = try table.server.rooms.locate(1).?.hashFor(arena, 0);
    const before = try arena.dupe(u8, hash);
    for (0..3) |index| table.server.sockets.unsubscribe("game:1", table.socket(index));
    channel.tick(&table.server, arena, (101 + 30 * 60) * 1000);
    try expect(table.server.rooms.locate(1) != null);
    channel.tick(&table.server, arena, (102 + 30 * 60) * 1000);
    try expectEqual(null, table.server.rooms.locate(1));
    try channel.subscribe(&table.server, arena, asking, 1, 0, 9_000_000);
    const rebuilt = try table.server.rooms.locate(1).?.hashFor(arena, 0);
    try std.testing.expectEqualStrings(before, rebuilt);
}

test "an unwatched running clock leaves memory when idle, and flags when it comes back" {
    var table: Table = undefined;
    try table.init(60);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.server.rooms.ensure(&table.server.sockets, 1, 100);
    channel.tick(&table.server, arena, (100 + 30 * 60) * 1000);
    try expect(table.server.rooms.locate(1) != null);
    channel.tick(&table.server, arena, (101 + 30 * 60) * 1000);
    try expectEqual(null, table.server.rooms.locate(1));
    try table.server.rooms.ensure(&table.server.sockets, 1, 3700);
    try expectEqual(.time, table.server.rooms.locate(1).?.status(3_700_000).result.?.reason);
}

test "unwatched untimed games make way when every room is taken" {
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const rooms = &table.server.rooms;
    for (2..RoomHost.rooms_max + 2) |id| try table.game.copyGame(@intCast(id));
    var channels: Channels = .{};
    for (1..RoomHost.rooms_max + 1) |id| try rooms.ensure(&channels, @intCast(id), 100);
    try expect(rooms.hasSpace(&channels));
    try rooms.ensure(&channels, RoomHost.rooms_max + 1, 101);
    try expect(rooms.locate(RoomHost.rooms_max + 1) != null);
}

test "a saved room the store has closed is dropped; one still saved stays" {
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.subscribeAll();
    const save: channel.Agreement = .{ .save = .{ .action = .propose, .offer = 0 } };
    try channel.agree(&table.server, arena, table.socket(0), 1, save, 101_000);
    // Somebody else's account going leaves it be.
    try channel.deleteAccount(&table.server, arena, 99, 101);
    try expect(table.server.rooms.locate(1) != null);
    try channel.deleteAccount(&table.server, arena, 1, 102);
    try expectEqual(null, table.server.rooms.locate(1));
    for (&table.records) |*record| try expect(record.closed);
    try table.server.rooms.ensure(&table.server.sockets, 1, 103);
    const status = table.server.rooms.locate(1).?.status(103_000);
    try expect(status.closed);
    try expect(!status.saved);
}

test "a live room is dropped when its account is deleted" {
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.subscribeAll();
    try channel.deleteAccount(&table.server, arena, 1, 102);
    try expectEqual(null, table.server.rooms.locate(1));
}

test "a room closed for an account's deletion takes no command; the stored result stays" {
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.subscribeAll();
    var buffer: [RoomHost.rooms_max]api.GameId = undefined;
    try expectEqual(@as(usize, 1), channel.closeRooms(&table.server, arena, 1, &buffer).len);
    // The window between the store's commit and the drop.
    try users.deleteAccount(&table.game.store, 1, 102);
    try channel.command(&table.server, arena, table.socket(1), 1, 5, .concede, 103_000);
    try expectEqual(.result_recorded, (try table.records[1].last()).message.reject.reason.room);
    const stored = (try games.loadForRoom(&table.game.store, arena, 1)).?;
    try expectEqual(.finished, stored.status);
    try expectEqual(@as(?u8, 1), stored.winner);
}

test "deleting an account records a loss on time that ran out while unloaded" {
    var table: Table = undefined;
    try table.init(60);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    // Nobody loaded the room; the clock ran out long ago. User 1 deletes, user 2 flagged or not.
    try channel.deleteAccount(&table.server, arena, 1, 9000);
    const stored = (try games.loadForRoom(&table.game.store, arena, 1)).?;
    try expectEqual(.finished, stored.status);
    try table.server.rooms.ensure(&table.server.sockets, 1, 9001);
    try expectEqual(.time, table.server.rooms.locate(1).?.status(9_001_000).result.?.reason);
}

test "a failed account deletion concedes nothing and leaves the room live" {
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.subscribeAll();
    try table.game.store.db.exec(
        "CREATE TRIGGER stuck BEFORE UPDATE ON users BEGIN SELECT RAISE(ABORT, 'stuck'); END",
    );
    const failed = channel.deleteAccount(&table.server, arena, 1, 102);
    try std.testing.expect(std.meta.isError(failed));
    try expectEqual(null, table.server.rooms.locate(1));
    try table.server.rooms.ensure(&table.server.sockets, 1, 103);
    try expect(!table.server.rooms.locate(1).?.status(103_000).closed);
    const stored = (try games.loadForRoom(&table.game.store, arena, 1)).?;
    try expect(stored.status != .finished);
}

test "a logged room entry that cannot be announced drops the room" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var table: Table = undefined;
    try table.init(1);
    defer table.deinit();
    try table.subscribeAll();
    channel.tick(&table.server, std.testing.failing_allocator, 160_000);
    try expectEqual(null, table.server.rooms.locate(1));
    for (&table.records) |*record| try expect(record.closed);
    try table.server.rooms.ensure(&table.server.sockets, 1, 161);
    const socket = table.socket(0);
    const failing = std.testing.failing_allocator;
    try channel.agree(&table.server, failing, socket, 1, .play_on, 161_000);
    try expectEqual(null, table.server.rooms.locate(1));
}

const Channels = struct {
    watched: bool = false,

    pub fn hasSubscribers(channels: *Channels, _: []const u8) bool {
        return channels.watched;
    }
    pub fn closeChannelIfEmpty(channels: *Channels, _: []const u8) bool {
        return !channels.watched;
    }
    pub fn openChannel(_: *Channels, _: []const u8) !void {}
    pub fn closeChannel(_: *Channels, _: []const u8) void {}
};

test "a room that lost a write is dropped, and everyone watching it is disconnected" {
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    var table: Table = undefined;
    try table.init(null);
    defer table.deinit();
    const arena = table.game.arena.allocator();
    try table.subscribeAll();
    try table.game.store.db.exec(
        \\INSERT INTO game_commands (game_id, seq, user_id, ts, command_json, events_json)
        \\VALUES (1, 1, NULL, 100, '"clock_pause"', '[]')
    );
    try channel.command(&table.server, arena, table.socket(0), 1, 5, .concede, 101_000);
    try expectEqual(.unavailable, (try table.records[0].last()).message.reject.reason.room);
    for (&table.records) |*record| try expect(record.closed);
    try expectEqual(null, table.server.rooms.locate(1));
}
