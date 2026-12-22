//! `server seed`: development users, lists and finished games.

const std = @import("std");
const api = @import("api");
const engine = @import("engine");
const App = @import("App.zig");
const password = @import("auth/password.zig");
const Store = @import("store/Store.zig");
const users = @import("store/users.zig");
const lists = @import("store/lists.zig");
const games = @import("store/games.zig");
const history = @import("store/history.zig");
const validate = @import("lists/validate.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.seed);

const dev_password = "password";
const day_s = 24 * 60 * 60;

const Player = struct { username: []const u8, email: []const u8 };

const players = [_]Player{
    .{ .username = "Commander Mira", .email = "mira@example.com" },
    .{ .username = "Vex Halloran", .email = "vex@example.com" },
    .{ .username = "Ari Tamsin", .email = "ari@example.com" },
};

const skirmish_missions: []const api.MissionCardId = &.{
    .supply_drop_skirmish,
    .frontlines_skirmish,
};
const skirmish_deployments: []const api.DeploymentCardId = &.{ .frontier, .power_lines };

/// One per faction, in `players` order: each player brings their own to the seeded games.
const army_lists = [_]api.ListInput{
    .{
        .name = "Raider Vanguard",
        .faction = .terran,
        .limits = .{ .scale = .skirmish },
        .mission_cards = skirmish_missions,
        .deployment_cards = skirmish_deployments,
        .faction_card = .raynors_raiders,
        .tactical_cards = &.{ .barracks, .academy },
        .units = &.{
            .{ .profile = .jim_raynor, .models = 1 },
            .{ .profile = .raynors_raider, .models = 6 },
            .{ .profile = .marauder, .models = 2 },
        },
    },
    .{
        .name = "Hungering Swarm",
        .faction = .zerg,
        .limits = .{ .scale = .skirmish },
        .mission_cards = skirmish_missions,
        .deployment_cards = skirmish_deployments,
        .faction_card = .zerg_swarm,
        .tactical_cards = &.{ .spawning_pool, .roach_warren },
        .creep_card = .accelerating_creep,
        .units = &.{
            .{ .profile = .zergling, .models = 12, .upgrades = &.{.adrenal_glands} },
            .{ .profile = .roach, .models = 3 },
            .{ .profile = .queen, .models = 1 },
        },
    },
    .{
        .name = "Daelaam Phalanx",
        .faction = .protoss,
        .limits = .{ .scale = .standard },
        .mission_cards = &.{ .supply_drop, .frontlines },
        .deployment_cards = &.{ .typhoon, .gauntlet },
        .faction_card = .daelaam,
        .tactical_cards = &.{ .gateway, .nexus },
        .units = &.{
            .{ .profile = .artanis, .models = 1 },
            .{ .profile = .zealot, .models = 3 },
            .{ .profile = .stalker, .models = 2 },
        },
    },
};

/// Oldest first. Seats index into `players`; a null winner is a draw.
const Match = struct { seats: [2]u2, winner: ?u1, vp: [2]u32 };

const matches = [_]Match{
    .{ .seats = .{ 0, 1 }, .winner = 0, .vp = .{ 9, 6 } },
    .{ .seats = .{ 1, 2 }, .winner = 1, .vp = .{ 4, 8 } },
    .{ .seats = .{ 2, 0 }, .winner = 1, .vp = .{ 5, 10 } },
    .{ .seats = .{ 0, 1 }, .winner = 1, .vp = .{ 7, 9 } },
    .{ .seats = .{ 1, 2 }, .winner = null, .vp = .{ 6, 6 } },
    .{ .seats = .{ 0, 2 }, .winner = 0, .vp = .{ 11, 3 } },
    .{ .seats = .{ 2, 1 }, .winner = 0, .vp = .{ 8, 7 } },
    .{ .seats = .{ 1, 0 }, .winner = 1, .vp = .{ 5, 9 } },
    .{ .seats = .{ 2, 0 }, .winner = 0, .vp = .{ 10, 8 } },
    .{ .seats = .{ 0, 1 }, .winner = 0, .vp = .{ 12, 5 } },
};

pub fn run(app: *App) !void {
    var arena = std.heap.ArenaAllocator.init(app.gpa);
    defer arena.deinit();
    const now_s: u32 = @intCast(std.Io.Clock.real.now(app.io).toSeconds());
    fill(&app.store, &app.hasher, arena.allocator(), app.io, now_s) catch |err| {
        if (err == error.DatabaseNotEmpty) log.warn("the database already has users", .{});
        return err;
    };
    log.info("seeded {d} users; the password is \"{s}\"", .{ players.len, dev_password });
}

/// Refuses a database that already has users.
fn fill(store: *Store, hasher: *password.Hasher, arena: Allocator, io: std.Io, now_s: u32) !void {
    if (try users.hasUsers(store)) return error.DatabaseNotEmpty;
    const joined_at_s: u32 = now_s - @as(u32, matches.len + 1) * day_s;
    var ids: [players.len]api.UserId = undefined;
    for (players, &ids) |player, *id| {
        id.* = try users.insert(store, .{
            .username = player.username,
            .email = player.email,
            .password_hash = try hasher.hash(arena, dev_password),
        }, joined_at_s);
        for (army_lists) |list| {
            std.debug.assert(validate.check(list) == null);
            const saved = try lists.insert(store, arena, id.*, list, now_s, validate.minerals);
            std.debug.assert(saved.id > 0);
        }
    }
    for (matches, 0..) |match, index| {
        const days_ago: u32 = @intCast(matches.len - index);
        try games.insertFinished(store, try finishedGame(arena, io, match, ids, now_s -
            days_ago * day_s));
    }
}

fn finishedGame(
    arena: Allocator,
    io: std.Io,
    match: Match,
    ids: [players.len]api.UserId,
    ended_at_s: u32,
) !games.FinishedGame {
    const limits = army_lists[match.seats[0]].limits;
    const settings: api.TableSettings = .{
        .limits = limits,
        .clock_minutes = null,
        .ranked = true,
        .map = if (limits.scale == .skirmish) .default_skirmish else .hollowmere_divide,
        .private = false,
    };
    var game: games.FinishedGame = .{
        .settings_json = try std.json.Stringify.valueAlloc(arena, settings, .{}),
        .rules_version = engine.RulesVersion.current.label(),
        .seed = undefined,
        .ranked = settings.ranked,
        .created_at_s = ended_at_s - 60 * 60,
        .ended_at_s = ended_at_s,
        .players = undefined,
    };
    try io.randomSecure(&game.seed);
    for (&game.players, match.seats, match.vp, 0..) |*player, who, vp, seat| {
        const result: api.GameResult = if (match.winner) |winner|
            if (winner == seat) .win else .loss
        else
            .draw;
        const list = army_lists[who];
        const snapshot = try std.json.Stringify.valueAlloc(arena, list, .{});
        player.* = .{
            .user_id = ids[who],
            .faction = list.faction,
            .vp = vp,
            .result = result,
            .list_snapshot_json = snapshot,
        };
    }
    return game;
}

test "a seeded database has users, lists, games and refuses a second seed" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var store = try Store.open(std.testing.io, ":memory:");
    defer store.close();
    var hasher: password.Hasher = .init(std.testing.io);
    try fill(&store, &hasher, arena, std.testing.io, 2_000_000_000);

    const board = try history.leaderboard(&store, arena);
    try std.testing.expectEqual(@as(usize, players.len), board.len);
    const id = board[0].user.id;
    try std.testing.expectEqualStrings("Commander Mira", board[0].user.username);
    const saved = try lists.allOwned(&store, arena, id, validate.minerals);
    try std.testing.expectEqual(army_lists.len, saved.len);
    for (std.enums.values(api.Faction)) |faction| {
        for (saved) |list| {
            if (list.faction == faction) break;
        } else return error.FactionNotSeeded;
    }
    const page = try history.page(&store, arena, id, null, history.page_len_max);
    try std.testing.expect(page.entries.len > 0);
    try std.testing.expectError(
        error.DatabaseNotEmpty,
        fill(&store, &hasher, arena, std.testing.io, 2_000_000_000),
    );
}
