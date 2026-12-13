//! Requests through the routes to the table handlers: seats, readiness and starting a game.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Room = @import("../rooms/Room.zig");
const Client = @import("../client_test.zig");
const lists = @import("../store/lists.zig");
const games = @import("../store/games.zig");
const engine = @import("engine");
const rules = @import("../lists/validate.zig");
const expectEqual = std.testing.expectEqual;

/// Standard, the only scale a shipped map fits.
const phalanx: api.ListInput = .{
    .name = "Daelaam Phalanx",
    .faction = .protoss,
    .limits = .{ .scale = .standard },
    .mission_cards = &.{ .supply_drop, .frontlines },
    .deployment_cards = &.{ .typhoon, .gauntlet },
    .faction_card = .khalai,
    .tactical_cards = &.{ .gateway, .nexus },
    .units = &.{
        .{ .profile = .zealot, .models = 3 },
        .{ .profile = .stalker, .models = 2 },
    },
};

const raiders: api.ListInput = .{
    .name = "Raider Vanguard",
    .faction = .terran,
    .limits = .{ .scale = .skirmish },
    .mission_cards = &.{ .supply_drop_skirmish, .frontlines_skirmish },
    .deployment_cards = &.{ .frontier, .power_lines },
    .faction_card = .raynors_raiders,
    .tactical_cards = &.{ .barracks, .academy },
    .units = &.{
        .{ .profile = .jim_raynor, .models = 1 },
        .{ .profile = .raynors_raider, .models = 6 },
        .{ .profile = .marauder, .models = 2 },
    },
};

const table_request: api.TableCreate = .{ .name = "Ashfall", .settings = .{
    .limits = .{ .scale = .standard },
    .clock_minutes = null,
    .ranked = false,
    .map = .hollowmere_divide,
    .private = false,
} };

/// A host and a guest at one table, each with a list; nobody has chosen a list yet.
const Fixture = struct {
    app: *App,
    arena: std.heap.ArenaAllocator,
    host: Client,
    guest: Client,
    host_list: api.ListId,
    guest_list: api.ListId,
    table_path: []const u8,

    fn init(fixture: *Fixture) !void {
        fixture.app = try App.createForTest();
        errdefer fixture.app.destroyForTest();
        fixture.arena = .init(std.testing.allocator);
        errdefer fixture.arena.deinit();
        const arena = fixture.arena.allocator();
        fixture.host = try .signUp(fixture.app, arena, "Mira");
        fixture.guest = try .signUp(fixture.app, arena, "Vex");
        fixture.host_list = try fixture.saveList(fixture.host.user_id);
        fixture.guest_list = try fixture.saveList(fixture.guest.user_id);
        const created = try fixture.host.post("/api/tables", table_request);
        try expectEqual(201, created.status);
        const table = try created.json(api.Table, arena);
        fixture.table_path = try std.fmt.allocPrint(arena, "/api/tables/{d}", .{table.id});
        const join_path = try std.fmt.allocPrint(arena, "{s}/join", .{fixture.table_path});
        const joined = try fixture.guest.post(join_path, api.TableJoin{ .invite_code = null });
        try expectEqual(200, joined.status);
    }

    fn deinit(fixture: *Fixture) void {
        fixture.arena.deinit();
        fixture.app.destroyForTest();
    }

    fn saveList(fixture: *Fixture, user_id: api.UserId) !api.ListId {
        const arena = fixture.arena.allocator();
        const store = &fixture.app.store;
        const saved = try lists.insert(store, arena, user_id, phalanx, 0, rules.minerals);
        return saved.id;
    }

    fn path(fixture: *Fixture, leaf: []const u8) ![]const u8 {
        const arena = fixture.arena.allocator();
        return std.fmt.allocPrint(arena, "{s}/{s}", .{ fixture.table_path, leaf });
    }

    /// The player chooses `list_id`, then says ready.
    fn seat(fixture: *Fixture, client: *Client, list_id: ?api.ListId, ready: bool) !Client.Answer {
        const seat_path = try fixture.path("seat");
        return client.put(seat_path, api.SeatUpdate{ .list_id = list_id, .ready = ready });
    }

    fn bothReady(fixture: *Fixture) !void {
        for ([_]*Client{ &fixture.host, &fixture.guest }, [_]api.ListId{
            fixture.host_list,
            fixture.guest_list,
        }) |client, list_id| {
            try expectEqual(200, (try fixture.seat(client, list_id, false)).status);
            try expectEqual(200, (try fixture.seat(client, list_id, true)).status);
        }
    }

    fn start(fixture: *Fixture, client: *Client) !Client.Answer {
        return client.post(try fixture.path("start"), .{});
    }
};

test "starting before both players are ready is a 409" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    try expectEqual(200, (try fixture.seat(&fixture.host, fixture.host_list, false)).status);
    try expectEqual(200, (try fixture.seat(&fixture.host, fixture.host_list, true)).status);
    const answer = try fixture.start(&fixture.host);
    try expectEqual(409, answer.status);
    try std.testing.expectEqualStrings(
        "Both players must be ready.",
        try answer.message(fixture.arena.allocator()),
    );
}

test "only the host starts, and only a player at the table" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    try fixture.bothReady();
    try expectEqual(403, (try fixture.start(&fixture.guest)).status);
    var stranger = try Client.signUp(fixture.app, fixture.arena.allocator(), "Ari");
    try expectEqual(403, (try fixture.start(&stranger)).status);
    var nobody = Client.anonymous(fixture.app, fixture.arena.allocator());
    try expectEqual(401, (try fixture.start(&nobody)).status);
}

test "the host starts a ready table once; the game is live, so it does not export" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    try fixture.bothReady();
    const started = try fixture.start(&fixture.host);
    try expectEqual(200, started.status);
    const game = try started.json(api.TableStarted, fixture.arena.allocator());
    // The table is gone once its game exists.
    try expectEqual(404, (try fixture.start(&fixture.host)).status);
    const export_path = try std.fmt.allocPrint(
        fixture.arena.allocator(),
        "/api/games/{d}/export.json",
        .{game.game_id},
    );
    try expectEqual(404, (try fixture.host.get(export_path)).status);
}

test "a started table is a live game with its Setup" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    try fixture.bothReady();
    const started = try fixture.start(&fixture.host);
    try expectEqual(200, started.status);
    const game = try started.json(api.TableStarted, arena);
    const stored = (try games.loadForRoom(&fixture.app.store, arena, game.game_id)).?;
    try expectEqual(api.GameStatus.live, stored.status);
    const setup = try std.json.parseFromSliceLeaky(
        engine.Setup,
        arena,
        stored.setup_json.?,
        .{},
    );
    try std.testing.expect(setup.cards == .draft);
}

test "a Closed Lists table starts a game with a closed roster" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    var closed = table_request;
    closed.settings.closed_lists = true;
    try expectEqual(200, (try fixture.host.put(fixture.table_path, closed)).status);
    try fixture.bothReady();
    const started = try fixture.start(&fixture.host);
    try expectEqual(200, started.status);
    const game = try started.json(api.TableStarted, arena);
    const stored = (try games.loadForRoom(&fixture.app.store, arena, game.game_id)).?;
    const json = stored.setup_json.?;
    try std.testing.expect(std.mem.indexOf(u8, json, "\"roster\":\"closed\"") != null);
}

test "lists whose cards do not fit the map do not start, and no game is made" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    var skirmish = table_request;
    skirmish.settings.limits = .{ .scale = .skirmish };
    try expectEqual(200, (try fixture.host.put(fixture.table_path, skirmish)).status);
    const store = &fixture.app.store;
    for ([_]api.UserId{ fixture.host.user_id, fixture.guest.user_id }, [_]*api.ListId{
        &fixture.host_list,
        &fixture.guest_list,
    }) |user_id, list_id| {
        const saved = try lists.insert(store, arena, user_id, raiders, 0, rules.minerals);
        list_id.* = saved.id;
    }
    try fixture.bothReady();
    const answer = try fixture.start(&fixture.host);
    try expectEqual(409, answer.status);
    try std.testing.expectEqualStrings(
        "The chosen map does not fit these lists' Deployment Cards.",
        try answer.message(arena),
    );
    try expectEqual(null, try games.loadForRoom(store, arena, 1));
}

test "a third player cannot sit, and a seat needs a list that exists and is yours" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    var third = try Client.signUp(fixture.app, arena, "Ari");
    const join_path = try fixture.path("join");
    const full = try third.post(join_path, api.TableJoin{ .invite_code = null });
    try expectEqual(409, full.status);
    try expectEqual(404, (try fixture.seat(&fixture.host, 9999, false)).status);
    // Another player's list is not found for this one.
    try expectEqual(404, (try fixture.seat(&fixture.host, fixture.guest_list, false)).status);
    try expectEqual(403, (try fixture.seat(&third, null, false)).status);
}

test "a list over the table's custom limits is a 409" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    var small = table_request;
    small.settings.limits = .{ .custom = .{ .minerals_max = 1, .gas_max = 0 } };
    const update_path = fixture.table_path;
    try expectEqual(200, (try fixture.host.put(update_path, small)).status);
    const answer = try fixture.seat(&fixture.host, fixture.host_list, false);
    try expectEqual(409, answer.status);
    try std.testing.expect((try answer.message(arena)).len > 0);
}

test "a stored list that no longer plays is a 409 at the seat" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    try fixture.app.store.db.exec(
        \\INSERT INTO lists (user_id, name, faction, scale, payload_json, created_at, updated_at)
        \\VALUES (1, 'Old', 'terran', 'skirmish',
        \\  '{"name":"Old","faction":"terran","scale":"skirmish",
        \\  "units":[{"profile":"removed_unit","models":2}]}', 0, 5)
    );
    const all = try lists.allOwned(
        &fixture.app.store,
        fixture.arena.allocator(),
        fixture.host.user_id,
        rules.minerals,
    );
    var unplayable: api.ListId = 0;
    for (all) |list| {
        if (!list.playable) unplayable = list.id;
    }
    try std.testing.expect(unplayable != 0);
    try expectEqual(409, (try fixture.seat(&fixture.host, unplayable, false)).status);
}

test "editing a chosen list un-readies its seat, so the start is a 409" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    try fixture.bothReady();
    var edited = phalanx;
    edited.name = "Daelaam Phalanx II";
    const list_path = try std.fmt.allocPrint(arena, "/api/lists/{d}", .{fixture.guest_list});
    try expectEqual(200, (try fixture.guest.put(list_path, edited)).status);
    try expectEqual(409, (try fixture.start(&fixture.host)).status);
    // Ready again, with the list as it is now: the game starts.
    try expectEqual(200, (try fixture.seat(&fixture.guest, fixture.guest_list, true)).status);
    try expectEqual(200, (try fixture.start(&fixture.host)).status);
}

/// The fixture's table, started, then saved by the guest.
fn savedGame(fixture: *Fixture) !api.GameId {
    const arena = fixture.arena.allocator();
    try fixture.bothReady();
    const started = try (try fixture.start(&fixture.host)).json(api.TableStarted, arena);
    const room = try Room.load(std.testing.allocator, &fixture.app.store, started.game_id, 100);
    defer room.destroy();
    try expectEqual(null, try room.save(101, fixture.guest.user_id, .{
        .action = .propose,
        .offer = 0,
    }));
    return started.game_id;
}

fn resumePath(fixture: *Fixture, game_id: api.GameId) ![]const u8 {
    const arena = fixture.arena.allocator();
    return std.fmt.allocPrint(arena, "/api/games/{d}/resume", .{game_id});
}

test "a saved game opens an unranked table that anyone may join, and starts as its child" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    const parent_id = try savedGame(&fixture);
    var stranger = try Client.signUp(fixture.app, arena, "Ari");
    const path = try resumePath(&fixture, parent_id);
    try expectEqual(403, (try stranger.post(path, .{})).status);
    // The guest of the saved game hosts, and keeps their side.
    const opened = try fixture.guest.post(path, .{});
    try expectEqual(201, opened.status);
    const table = try opened.json(api.Table, arena);
    try expectEqual(parent_id, table.resumed.?.game_id);
    try expectEqual(1, table.resumed.?.host_side);
    try expectEqual(false, table.settings.ranked);

    fixture.table_path = try std.fmt.allocPrint(arena, "/api/tables/{d}", .{table.id});
    const join_path = try fixture.path("join");
    const joined = try stranger.post(join_path, api.TableJoin{ .invite_code = null });
    try expectEqual(200, joined.status);
    var ranked = table.settings;
    ranked.ranked = true;
    const changed: api.TableCreate = .{ .name = table.name, .settings = ranked };
    try expectEqual(409, (try fixture.guest.put(fixture.table_path, changed)).status);
    // The lists are the saved game's.
    try expectEqual(409, (try fixture.seat(&fixture.guest, fixture.guest_list, false)).status);
    try expectEqual(200, (try fixture.seat(&stranger, null, true)).status);
    try expectEqual(200, (try fixture.seat(&fixture.guest, null, true)).status);
    const started = try fixture.start(&fixture.guest);
    try expectEqual(200, started.status);
    const child = try started.json(api.TableStarted, arena);
    const stored = (try games.loadForRoom(&fixture.app.store, arena, child.game_id)).?;
    try expectEqual(api.GameStatus.live, stored.status);
    try expectEqual([2]api.UserId{ stranger.user_id, fixture.guest.user_id }, stored.players);
}

test "only a saved game is resumed" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    try fixture.bothReady();
    const started = try (try fixture.start(&fixture.host)).json(api.TableStarted, arena);
    const path = try resumePath(&fixture, started.game_id);
    try expectEqual(409, (try fixture.host.post(path, .{})).status);
    try expectEqual(404, (try fixture.host.post(try resumePath(&fixture, 99), .{})).status);
}

test "a private saved game resumes as a private table" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    const parent_id = try savedGame(&fixture);
    try fixture.app.store.db.exec(
        \\UPDATE games SET settings_json =
        \\  replace(settings_json, '"private":false', '"private":true')
    );
    const opened = try fixture.guest.post(try resumePath(&fixture, parent_id), .{});
    const table = try opened.json(api.Table, arena);
    try expectEqual(true, table.settings.private);
}

test "a start that fails leaves the table to be fixed and started" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.deinit();
    try fixture.bothReady();
    // Behind the lobby's back, so both seats stay ready.
    const store = &fixture.app.store;
    try std.testing.expect(try lists.delete(store, fixture.guest.user_id, fixture.guest_list));
    const refused = try fixture.start(&fixture.host);
    try expectEqual(409, refused.status);
    try std.testing.expectEqualStrings(
        "A chosen list was deleted. Choose another one.",
        try refused.message(fixture.arena.allocator()),
    );
    fixture.guest_list = try fixture.saveList(fixture.guest.user_id);
    try expectEqual(200, (try fixture.seat(&fixture.guest, fixture.guest_list, false)).status);
    try expectEqual(200, (try fixture.seat(&fixture.guest, fixture.guest_list, true)).status);
    try expectEqual(200, (try fixture.start(&fixture.host)).status);
}
