//! Tests for `Lobby.zig`.

const std = @import("std");
const api = @import("api");
const Lobby = @import("Lobby.zig");
const rules = @import("../lists/validate.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectError = std.testing.expectError;

const code = "2345-6789";
const random: [8]u8 = .{ 0, 1, 2, 3, 4, 5, 6, 7 };

const Fixture = struct {
    lobby: Lobby,
    arena: std.heap.ArenaAllocator,

    fn init() Fixture {
        return .{ .lobby = .init(std.testing.io), .arena = .init(std.testing.allocator) };
    }

    fn deinit(f: *Fixture) void {
        f.arena.deinit();
    }

    fn create(f: *Fixture, host: api.UserId, private: bool) !Lobby.Change {
        const arena = f.arena.allocator();
        return f.lobby.create(arena, user(host), request(private), random, 100, true);
    }

    fn join(f: *Fixture, id: api.TableId, guest: api.UserId, given: ?[]const u8) !Lobby.Change {
        return f.lobby.join(f.arena.allocator(), id, user(guest), given, 100, true);
    }

    fn ready(f: *Fixture, id: api.TableId, who: api.UserId, list_id: api.ListId) !void {
        const arena = f.arena.allocator();
        _ = try f.lobby.setSeat(arena, id, who, summary(list_id), 0, false);
        _ = try f.lobby.setSeat(arena, id, who, summary(list_id), 0, true);
    }

    fn table(f: *Fixture, id: api.TableId, viewer: api.UserId) !?api.Table {
        return f.lobby.get(f.arena.allocator(), id, viewer);
    }
};

fn user(id: api.UserId) api.PublicUser {
    return .{ .id = id, .username = "Mira", .icon_id = 0, .deleted = false, .guest = false };
}

fn summary(id: api.ListId) api.ListSummary {
    return .{
        .id = id,
        .name = "Rush",
        .faction = .terran,
        .limits = .{ .scale = .skirmish },
        .minerals = 90,
    };
}

fn request(private: bool) api.TableCreate {
    return .{ .name = "Ashfall", .settings = .{
        .limits = .{ .scale = .skirmish },
        .clock_minutes = null,
        .ranked = false,
        .map = .hollowmere_divide,
        .private = private,
    } };
}

test "a table is ready once both players are, and starts for the host" {
    var f: Fixture = .init();
    defer f.deinit();
    const id = (try f.create(1, false)).table_id;
    _ = try f.join(id, 2, null);
    try f.ready(id, 1, 10);
    try expectError(error.NotReady, f.lobby.beginStart(id, 1));
    try f.ready(id, 2, 20);
    try expectEqual(.ready, (try f.table(id, 1)).?.status);
    try expectError(error.NotHost, f.lobby.beginStart(id, 2));
    const starting = try f.lobby.beginStart(id, 1);
    try expectEqual(@as(api.ListId, 20), starting.players[1].list_id);
    // Frozen while the game is written.
    try expectError(error.Started, f.lobby.leave(f.arena.allocator(), id, 2));
    f.lobby.abortStart(id);
    _ = try f.lobby.beginStart(id, 1);
    const change = f.lobby.finishStart(id, 77, 1000);
    try expectEqual(null, change.table);
    try expectEqual(null, try f.table(id, 1));
}

test "a started table is remembered for its two players for a while" {
    var f: Fixture = .init();
    defer f.deinit();
    const id = (try f.create(1, false)).table_id;
    _ = try f.join(id, 2, null);
    try f.ready(id, 1, 10);
    try f.ready(id, 2, 20);
    _ = try f.lobby.beginStart(id, 1);
    _ = f.lobby.finishStart(id, 77, 1000);
    const started = f.lobby.startedFor(2, 1000 + Lobby.start_kept_s).?;
    try expectEqual(@as(api.GameId, 77), started.game_id);
    try expectEqual(id, started.table_id);
    try expect(f.lobby.startedFor(1, 1000) != null);
    try expectEqual(null, f.lobby.startedFor(3, 1000));
    try expectEqual(null, f.lobby.startedFor(2, 1001 + Lobby.start_kept_s));
}

test "when the memory of starts is full the oldest is overwritten" {
    var f: Fixture = .init();
    defer f.deinit();
    for (0..Lobby.tables_max + 1) |index| {
        const host: api.UserId = @intCast(2 * index + 1);
        const guest = host + 1;
        const id = (try f.create(host, false)).table_id;
        _ = try f.join(id, guest, null);
        try f.ready(id, host, 10);
        try f.ready(id, guest, 20);
        _ = try f.lobby.beginStart(id, host);
        _ = f.lobby.finishStart(id, id, @intCast(100 + index));
    }
    try expectEqual(null, f.lobby.startedFor(1, 100));
    try expect(f.lobby.startedFor(3, 100) != null);
    try expect(f.lobby.startedFor(2 * Lobby.tables_max + 1, 100) != null);
}

test "changing the list or the settings takes back ready" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    try expectError(error.ListMissing, f.lobby.setSeat(arena, id, 1, null, 0, true));
    try f.ready(id, 1, 10);
    const changed = try f.lobby.setSeat(arena, id, 1, summary(11), 0, true);
    try expect(!changed.table.?.seats[0].?.ready);
    try f.ready(id, 1, 11);
    const updated = try f.lobby.update(arena, id, 1, request(false), &.{});
    try expect(!updated.table.?.seats[0].?.ready);
}

test "match settings are locked once either player is ready" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    _ = try f.join(id, 2, null);
    try f.ready(id, 2, 20);
    var changed = request(false);
    changed.settings.ranked = !changed.settings.ranked;
    try expectError(error.SettingsLocked, f.lobby.update(arena, id, 1, changed, &.{}));
    // The name and the privacy are not match settings.
    var renamed = request(true);
    renamed.name = "Renamed";
    _ = try f.lobby.update(arena, id, 1, renamed, &.{});
    // That update took back ready, so the settings are free again.
    _ = try f.lobby.update(arena, id, 1, changed, &.{});
}

test "joining the table you sit at answers with it and changes nothing" {
    var f: Fixture = .init();
    defer f.deinit();
    const id = (try f.create(1, true)).table_id;
    _ = try f.join(id, 2, code);
    try f.ready(id, 2, 20);
    const again = try f.join(id, 2, null);
    try expect(again.table.?.seats[1].?.ready);
    const host = try f.join(id, 1, null);
    try expectEqual(@as(api.UserId, 2), host.table.?.seats[1].?.user.id);
    const other = (try f.create(3, false)).table_id;
    try expectError(error.AlreadySeated, f.join(other, 2, null));
}

test "the refusals" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, true)).table_id;
    try expectError(error.AlreadySeated, f.create(1, false));
    try expectError(error.TableNotFound, f.join(99, 2, null));
    try expectError(error.WrongCode, f.join(id, 2, null));
    try expectError(error.WrongCode, f.join(id, 2, "AAAA-AAAA"));
    _ = try f.join(id, 2, code);
    try expectError(error.TableFull, f.join(id, 3, code));
    try expectError(error.NotHost, f.lobby.update(arena, id, 2, request(false), &.{}));
    try expectError(error.NotSeated, f.lobby.leave(arena, id, 3));
    try expectError(error.NotSeated, f.lobby.setSeat(arena, id, 3, null, 0, false));
    var bad = request(false);
    bad.name = "   ";
    try expectError(error.NameInvalid, f.lobby.update(arena, id, 1, bad, &.{}));
    bad = request(false);
    bad.settings.limits = .{ .custom = .{ .minerals_max = 0, .gas_max = 0 } };
    try expectError(error.MineralsInvalid, f.lobby.update(arena, id, 1, bad, &.{}));
    const over_minerals = rules.minerals_limit_max + 1;
    bad.settings.limits = .{ .custom = .{ .minerals_max = over_minerals, .gas_max = 0 } };
    try expectError(error.MineralsInvalid, f.lobby.update(arena, id, 1, bad, &.{}));
    const over_gas = rules.gas_limit_max + 1;
    bad.settings.limits = .{ .custom = .{ .minerals_max = 500, .gas_max = over_gas } };
    try expectError(error.GasInvalid, f.lobby.update(arena, id, 1, bad, &.{}));
    bad.settings.limits = .{ .custom = .{ .minerals_max = 500, .gas_max = 0 } };
    _ = try f.lobby.update(arena, id, 1, bad, &.{});
    bad = request(false);
    bad.settings.clock_minutes = Lobby.clock_minutes_max + 1;
    try expectError(error.ClockInvalid, f.lobby.update(arena, id, 1, bad, &.{}));
}

test "the lobby is full at its bound" {
    var f: Fixture = .init();
    defer f.deinit();
    for (1..Lobby.tables_max + 1) |host| _ = try f.create(@intCast(host), false);
    try expectError(error.LobbyFull, f.create(Lobby.tables_max + 1, false));
}

test "a private table and its code are only for its seated players" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const created = try f.create(1, true);
    try expectEqual(.seated, created.audienceOf(1));
    try expectEqual(.nothing, created.audienceOf(3));
    try expectEqual(@as(usize, 0), (try f.lobby.listVisible(arena, 3)).len);
    try expectEqual(null, try f.table(created.table_id, 3));
    const own = try f.lobby.listVisible(arena, 1);
    try std.testing.expectEqualStrings(code, own[0].invite_code.?);

    const opened = try f.lobby.update(arena, created.table_id, 1, request(false), &.{});
    try expectEqual(.public, opened.audienceOf(3));
    try expectEqual(null, (try f.table(created.table_id, 3)).?.invite_code);

    const hidden = try f.lobby.update(arena, created.table_id, 1, request(true), &.{});
    try expectEqual(.removed, hidden.audienceOf(3));
}

test "leaving frees the seat; the host leaving closes the table" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, true)).table_id;
    _ = try f.join(id, 2, code);
    const left = try f.lobby.leave(arena, id, 2);
    try expectEqual(.removed, left.audienceOf(2));
    try expectEqual(.seated, left.audienceOf(1));
    const closed = try f.lobby.leave(arena, id, 1);
    try expectEqual(null, closed.table);
    try expectEqual(.removed, closed.audienceOf(1));
    try expectEqual(.nothing, closed.audienceOf(2));
}

test "a player away too long is pruned, one who came back is not" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    _ = try f.join(id, 2, null);
    f.lobby.userGone(1, 100);
    f.lobby.userGone(2, 100);
    f.lobby.userBack(1);
    try expectEqual(null, try f.lobby.pruneOne(arena, 100 + Lobby.away_s_max));
    const change = (try f.lobby.pruneOne(arena, 101 + Lobby.away_s_max)).?;
    try expectEqual(null, change.table.?.seats[1]);
    try expectEqual(null, try f.lobby.pruneOne(arena, 1000));
}

test "a player who sits with no socket is pruned without ever connecting" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const created = try f.lobby.create(arena, user(1), request(false), random, 100, false);
    _ = try f.lobby.join(arena, created.table_id, user(2), null, 100, false);
    f.lobby.userBack(2);
    try expectEqual(null, try f.lobby.pruneOne(arena, 100 + Lobby.away_s_max));
    const change = (try f.lobby.pruneOne(arena, 101 + Lobby.away_s_max)).?;
    try expectEqual(null, change.table);
    try expectEqual(null, try f.lobby.pruneOne(arena, 1000));
}

test "an evicted player leaves their table, and an evicted host closes it" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    _ = try f.join(id, 2, null);
    try expect((try f.lobby.evict(arena, 2)).?.table.?.seats[1] == null);
    try expectEqual(null, try f.lobby.evict(arena, 2));
    try expect((try f.lobby.evict(arena, 1)).?.table == null);
    try expectEqual(null, try f.table(id, 1));
}

test "editing or deleting a chosen list takes back ready and updates the seat" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    _ = try f.join(id, 2, null);
    try f.ready(id, 1, 10);
    try f.ready(id, 2, 20);
    // A list not chosen at the table changes nothing.
    try expectEqual(null, try f.lobby.listChanged(arena, 1, 99, null, 0, true));
    var edited = summary(10);
    edited.name = "Rush two";
    const change = (try f.lobby.listChanged(arena, 1, 10, edited, 1, true)).?;
    try expectEqual(id, change.table_id);
    const seats = change.table.?.seats;
    try expect(!seats[0].?.ready);
    try expect(seats[1].?.ready);
    try expect(std.mem.eql(u8, "Rush two", seats[0].?.list.?.name));
    try expectError(error.NotReady, f.lobby.beginStart(id, 1));
    const deleted = (try f.lobby.listChanged(arena, 2, 20, null, 0, true)).?;
    try expectEqual(null, deleted.table.?.seats[1].?.list);
    try expect(!deleted.table.?.seats[1].?.ready);
}

test "a list that does not fit the table is refused" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    var big = summary(10);
    big.minerals = 1001;
    try expectError(error.ListMismatch, f.lobby.setSeat(arena, id, 1, big, 0, true));
    var other = summary(10);
    other.limits = .{ .scale = .standard };
    try expectError(error.ListMismatch, f.lobby.setSeat(arena, id, 1, other, 0, false));
    _ = try f.lobby.setSeat(arena, id, 1, summary(10), 0, true);
}

test "a Custom table takes lists within its Minerals; a Custom list fits no scale table" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    var custom_list = summary(10);
    custom_list.limits = .{ .custom = .{ .minerals_max = 500, .gas_max = 50 } };
    try expectError(error.ListMismatch, f.lobby.setSeat(arena, id, 1, custom_list, 0, false));
    var table = request(false);
    table.settings.limits = .{ .custom = .{ .minerals_max = 100, .gas_max = 10 } };
    _ = try f.lobby.update(arena, id, 1, table, &.{});
    _ = try f.lobby.setSeat(arena, id, 1, custom_list, 0, false);
    // 90 Minerals fit 100; 101 do not.
    var big = summary(11);
    big.minerals = 101;
    try expectError(error.ListMismatch, f.lobby.setSeat(arena, id, 1, big, 0, false));
}

test "an edit at a frozen table is kept, so an abort leaves the seat unready" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    _ = try f.join(id, 2, null);
    try f.ready(id, 1, 10);
    try f.ready(id, 2, 20);
    const starting = try f.lobby.beginStart(id, 1);
    try expectEqual(@as(u64, 0), starting.players[0].fingerprint);
    // Same scale, within the limit: only the fingerprint tells it from the frozen list.
    var edited = summary(10);
    edited.name = "Sneaky";
    _ = (try f.lobby.listChanged(arena, 1, 10, edited, 7, true)).?;
    f.lobby.abortStart(id);
    const table = (try f.table(id, 1)).?;
    try expect(!table.seats[0].?.ready);
    try expect(std.mem.eql(u8, "Sneaky", table.seats[0].?.list.?.name));
    try expectError(error.NotReady, f.lobby.beginStart(id, 1));
}

test "a settings change unseats a list that no longer fits; other changes leave seats alone" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    _ = try f.join(id, 2, null);
    _ = try f.lobby.setSeat(arena, id, 1, summary(10), 0, false);
    _ = try f.lobby.setSeat(arena, id, 2, summary(20), 0, false);
    const verdicts = [_]Lobby.Verdict{
        .{ .user_id = 1, .list_id = 10, .fits = false },
        .{ .user_id = 2, .list_id = 20, .fits = true },
    };
    // Limits and map unchanged: the verdicts are not read.
    var table = request(false);
    table.name = "Renamed";
    var change = try f.lobby.update(arena, id, 1, table, &verdicts);
    try expect(change.table.?.seats[0].?.list != null);
    try expect(change.table.?.seats[1].?.list != null);
    // Limits change: the list that does not fit goes, the one that fits stays.
    table.settings.limits = .{ .custom = .{ .minerals_max = 100, .gas_max = 10 } };
    change = try f.lobby.update(arena, id, 1, table, &verdicts);
    try expectEqual(null, change.table.?.seats[0].?.list);
    try expect(change.table.?.seats[1].?.list != null);
}

test "a settings change unseats a list with no verdict" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    _ = try f.lobby.setSeat(arena, id, 1, summary(10), 0, false);
    var table = request(false);
    table.settings.limits = .{ .custom = .{ .minerals_max = 100, .gas_max = 10 } };
    const change = try f.lobby.update(arena, id, 1, table, &.{});
    try expectEqual(null, change.table.?.seats[0].?.list);
}

test "an edited list that no longer fits the table is unseated" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const id = (try f.create(1, false)).table_id;
    _ = try f.lobby.setSeat(arena, id, 1, summary(10), 0, false);
    const change = (try f.lobby.listChanged(arena, 1, 10, summary(10), 1, false)).?;
    try expectEqual(null, change.table.?.seats[0].?.list);
}

test "a resumed Closed Lists table seats only the other player" {
    var f: Fixture = .init();
    defer f.deinit();
    const arena = f.arena.allocator();
    const resumed: api.TableResume = .{
        .game_id = 7,
        .host_side = 0,
        .opponent_id = 2,
        .factions = .{ .terran, .zerg },
    };
    var closed = request(false);
    closed.settings.closed_lists = true;
    const reserved = try f.lobby.createResumed(arena, user(1), closed, resumed, random, 100, true);
    try expectError(error.SeatReserved, f.join(reserved.table_id, 3, null));
    _ = try f.join(reserved.table_id, 2, null);
    const host = user(4);
    const open = try f.lobby.createResumed(arena, host, request(false), resumed, random, 100, true);
    _ = try f.join(open.table_id, 3, null);
}
