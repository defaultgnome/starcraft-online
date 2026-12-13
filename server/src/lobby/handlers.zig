//! `/api/tables`: sign-in, lookups in the store, one lobby call, then tell the sockets.

const std = @import("std");
const api = @import("api");
const engine = @import("engine");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const Lobby = @import("Lobby.zig");
const invite = @import("invite.zig");
const slot = @import("slot.zig");
const rules = @import("../lists/validate.zig");
const channel = @import("channel.zig");
const profiles = @import("../profiles/access.zig");
const owned = @import("../lists/owned.zig");
const access = @import("../games/access.zig");
const game_setup = @import("../rooms/setup.zig");

const log = std.log.scoped(.tables);

const name_message = std.fmt.comptimePrint(
    "Use a name of 1 to {d} bytes.",
    .{slot.name_bytes_max},
);
const minerals_message = std.fmt.comptimePrint(
    "Set a Minerals limit from 1 to {d}.",
    .{rules.minerals_limit_max},
);
const gas_message = std.fmt.comptimePrint(
    "Set a Vespene Gas limit from 0 to {d}.",
    .{rules.gas_limit_max},
);
const map_fit_message = "The chosen map does not fit these lists' Deployment Cards.";
const list_mismatch_message = "A chosen list does not fit this table's limits or map.";
const locked_message = "Match settings are locked while a player is ready.";
const list_changed_message = "A chosen list was edited while the game started. Confirm again.";
const resume_fixed_message = "A resumed game keeps its lists, limits and map, and is unranked.";
const resume_gone_message = "That saved game cannot be resumed any more.";
const reserved_message = "Only the saved game's other player can take this seat.";
const clock_message = std.fmt.comptimePrint(
    "Set a clock from 1 to {d} minutes, or none.",
    .{Lobby.clock_minutes_max},
);

pub fn all(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    try channel.prune(app, ex.arena, ex.now_s);
    try ex.ok(try app.lobby.listVisible(ex.arena, user_id));
}

pub fn create(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const request = try ex.body(api.TableCreate);
    const host = try profiles.publicUser(&app.store, ex.arena, user_id);
    var random: [invite.random_len]u8 = undefined;
    try app.io.randomSecure(&random);
    const online = app.sockets.isOnline(user_id);
    const change = channel.applied(app, ex.arena, .{ .create = .{
        .host = host,
        .request = request,
        .random = random,
        .now_s = ex.now_s,
        .host_online = online,
    } }) catch |err| return refuse(ex, err);
    // A socket may have opened since `online` was read: the seat starts away, so say so.
    const presence: channel.Presence = .{ .lobby = &app.lobby, .now_s = ex.now_s };
    app.sockets.markBackIfOnline(user_id, presence);
    try ex.created(change.table.?);
}

/// `POST /api/games/:id/resume`: a table that goes on from a saved game, hosted by one of its
/// players, who keeps their side.
pub fn resumeGame(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const game_id = try ex.paramId("id");
    const saved = access.resumable(&app.store, ex.arena, game_id, user_id) catch |err|
        return refuseResume(ex, err);
    var random: [invite.random_len]u8 = undefined;
    try app.io.randomSecure(&random);
    const host = try profiles.publicUser(&app.store, ex.arena, user_id);
    const change = channel.applied(app, ex.arena, .{ .create = .{
        .host = host,
        .request = .{
            .name = try std.fmt.allocPrint(ex.arena, "Resumed game {d}", .{game_id}),
            .settings = saved.settings,
        },
        .resumed = .{
            .game_id = game_id,
            .host_side = saved.host_side,
            .opponent_id = saved.opponent_id,
            .factions = saved.factions,
        },
        .random = random,
        .now_s = ex.now_s,
        .host_online = app.sockets.isOnline(user_id),
    } }) catch |err| return refuse(ex, err);
    const presence: channel.Presence = .{ .lobby = &app.lobby, .now_s = ex.now_s };
    app.sockets.markBackIfOnline(user_id, presence);
    try ex.created(change.table.?);
}

pub fn get(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    const table = try app.lobby.get(ex.arena, table_id, user_id) orelse
        return refuse(ex, error.TableNotFound);
    try ex.ok(table);
}

pub fn update(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    const request = try ex.body(api.TableCreate);
    const verdicts = try seatedVerdicts(app, ex, table_id, user_id, request.settings);
    const change = channel.applied(app, ex.arena, .{ .update = .{
        .table_id = table_id,
        .user_id = user_id,
        .request = request,
        .verdicts = verdicts,
    } }) catch |err| return refuse(ex, err);
    try ex.ok(change.table.?);
}

/// Whether each seated list fits the new limits and map (R-011), when either changes; the lobby
/// unseats the ones that do not. Empty for a table that is gone, for the lobby to refuse.
fn seatedVerdicts(
    app: *App,
    ex: *Exchange,
    table_id: api.TableId,
    user_id: api.UserId,
    settings: api.TableSettings,
) ![]const Lobby.Verdict {
    const table = try app.lobby.get(ex.arena, table_id, user_id) orelse return &.{};
    const old = table.settings;
    if (std.meta.eql(old.limits, settings.limits) and old.map == settings.map) return &.{};
    var verdicts: std.ArrayList(Lobby.Verdict) = .empty;
    for (table.seats) |maybe| {
        const taken = maybe orelse continue;
        const summary = taken.list orelse continue;
        // A list deleted since is for the game start to refuse.
        const found = try owned.find(&app.store, ex.arena, taken.user.id, summary.id);
        const list = found orelse continue;
        const fits = try rules.fitsTable(ex.arena, list, settings.limits, settings.map);
        try verdicts.append(ex.arena, .{
            .user_id = taken.user.id,
            .list_id = summary.id,
            .fits = fits,
        });
    }
    return verdicts.items;
}

pub fn join(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    const request = try ex.body(api.TableJoin);
    const user = try profiles.publicUser(&app.store, ex.arena, user_id);
    const online = app.sockets.isOnline(user_id);
    const change = channel.applied(app, ex.arena, .{ .join = .{
        .table_id = table_id,
        .user = user,
        .code = request.invite_code,
        .now_s = ex.now_s,
        .user_online = online,
    } }) catch |err| return refuse(ex, err);
    const presence: channel.Presence = .{ .lobby = &app.lobby, .now_s = ex.now_s };
    app.sockets.markBackIfOnline(user_id, presence);
    try ex.ok(change.table.?);
}

pub fn leave(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    _ = channel.applied(app, ex.arena, .{ .leave = .{
        .table_id = table_id,
        .user_id = user_id,
    } }) catch |err| return refuse(ex, err);
    ex.noContent();
}

const unplayable_message = "That list no longer works with the current rules. Edit or replace it.";

pub fn seat(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    const request = try ex.body(api.SeatUpdate);
    var summary: ?api.ListSummary = null;
    var print: u64 = 0;
    if (request.list_id) |list_id| {
        const list = try owned.find(&app.store, ex.arena, user_id, list_id) orelse
            return ex.fail(.not_found, "That list no longer exists.", "list_id");
        if (!list.playable) return ex.fail(.conflict, unplayable_message, "list_id");
        try checkFits(app, ex, table_id, user_id, list);
        summary = owned.summary(list);
        print = try owned.fingerprint(ex.arena, list);
    }
    const change = channel.applied(app, ex.arena, .{ .set_seat = .{
        .table_id = table_id,
        .user_id = user_id,
        .list = summary,
        .fingerprint = print,
        .ready = request.ready,
    } }) catch |err| return refuse(ex, err);
    try ex.ok(change.table.?);
}

/// The whole list is legal at the table's limits. A user not seated, or a table that is gone, is
/// for the lobby to refuse.
fn checkFits(
    app: *App,
    ex: *Exchange,
    table_id: api.TableId,
    user_id: api.UserId,
    list: api.ArmyList,
) !void {
    // Returns silently when the table is gone or the user is not seated: `setSeat` refuses next
    // with the right failure (TableNotFound, NotSeated).
    const table = try app.lobby.get(ex.arena, table_id, user_id) orelse return;
    const seated = for (table.seats) |maybe| {
        if (maybe) |taken| if (taken.user.id == user_id) break true;
    } else false;
    if (!seated) return;
    if (!try rules.fitsTable(ex.arena, list, table.settings.limits, table.settings.map)) {
        return refuse(ex, error.ListMismatch);
    }
}

pub fn start(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    const starting = app.lobby.beginStart(table_id, user_id) catch |err| return refuse(ex, err);
    const made = if (starting.resumed) |resumed|
        resumeStart(app, ex, starting, resumed)
    else
        createGame(app, ex, starting);
    const game_id = made catch |err| {
        app.lobby.abortStart(table_id);
        // The deleted player's seat is pruned like any absent player's.
        if (err != error.PlayerDeleted) return err;
        return ex.fail(.conflict, "A player's account was deleted.", null);
    };
    _ = try channel.applied(app, ex.arena, .{ .finish_start = .{
        .table_id = table_id,
        .game_id = game_id,
        .now_s = ex.now_s,
    } });
    const started: api.TableStarted = .{ .table_id = table_id, .game_id = game_id };
    const players = [2]api.UserId{ starting.players[0].user_id, starting.players[1].user_id };
    channel.tableStarted(app, ex.arena, started, players);
    try ex.ok(started);
}

/// The lists are read again: the game keeps them as they are now.
fn createGame(app: *App, ex: *Exchange, starting: Lobby.Starting) !api.GameId {
    var players: [2]access.Player = undefined;
    for (&players, starting.players) |*player, seated| {
        const found = try owned.find(&app.store, ex.arena, seated.user_id, seated.list_id.?);
        const list = found orelse
            return ex.fail(.conflict, "A chosen list was deleted. Choose another one.", null);
        // Any edit since the table froze: the opponent agreed to the list they saw.
        if (try owned.fingerprint(ex.arena, list) != seated.fingerprint) {
            return ex.fail(.conflict, list_changed_message, null);
        }
        if (!list.playable) return ex.fail(.conflict, unplayable_message, null);
        // The table may have been changed since the seat was taken.
        if (!try rules.fitsTable(ex.arena, list, starting.settings.limits, starting.settings.map)) {
            return ex.fail(.conflict, list_mismatch_message, null);
        }
        player.* = .{ .user_id = seated.user_id, .list = list };
    }
    try checkRoomSpace(app, ex);
    var game_seed: [32]u8 = undefined;
    try app.io.randomSecure(&game_seed);
    const setup = try buildSetup(ex, players, starting.settings, &game_seed);
    const game_id = try access.createFromTable(&app.store, ex.arena, .{
        .settings = starting.settings,
        .players = players,
        .seed = game_seed,
        .setup_json = try std.json.Stringify.valueAlloc(ex.arena, setup, .{}),
    }, ex.now_s);
    openRoom(app, ex, game_id);
    return game_id;
}

/// The saved game's child: the table's players take its sides.
fn resumeStart(
    app: *App,
    ex: *Exchange,
    starting: Lobby.Starting,
    resumed: api.TableResume,
) !api.GameId {
    try checkRoomSpace(app, ex);
    var players: [2]api.UserId = undefined;
    players[resumed.host_side] = starting.players[0].user_id;
    players[1 - resumed.host_side] = starting.players[1].user_id;
    const game_id = access.createResumed(&app.store, ex.arena, .{
        .parent_id = resumed.game_id,
        .settings = starting.settings,
        .players = players,
    }, ex.now_s) catch |err| switch (err) {
        error.NotSaved => return ex.fail(.conflict, resume_gone_message, null),
        error.LineageTooLong => {
            const message = "That game has been saved and resumed too many times.";
            return ex.fail(.conflict, message, null);
        },
        else => return err,
    };
    openRoom(app, ex, game_id);
    return game_id;
}

fn checkRoomSpace(app: *App, ex: *Exchange) !void {
    if (!app.rooms.hasSpace(&app.sockets)) {
        return ex.fail(.unavailable, "The server has too many games running.", null);
    }
}

/// So the room is there, its clock counting from now, before the players arrive. The first
/// subscribe loads it if this fails.
fn openRoom(app: *App, ex: *Exchange, game_id: api.GameId) void {
    app.rooms.ensure(&app.sockets, game_id, ex.now_s) catch |err| {
        log.warn("game {d}: its room did not open: {t}", .{ game_id, err });
    };
}

/// Before any row: a Setup the engine refuses never becomes a game.
fn buildSetup(
    ex: *Exchange,
    players: [2]access.Player,
    settings: api.TableSettings,
    seed: []const u8,
) !engine.Setup {
    const armies = [2]api.ArmyList{ players[0].list, players[1].list };
    const engine_seed = try game_setup.engineSeed(seed);
    return game_setup.build(
        ex.arena,
        armies,
        settings.limits,
        settings.map,
        if (settings.closed_lists) .closed else .open,
        engine_seed,
    ) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.MapDoesNotFit => ex.fail(.conflict, map_fit_message, null),
        else => {
            log.warn("a table's lists cannot start: {t}", .{err});
            return ex.fail(.conflict, "These lists cannot start a game.", null);
        },
    };
}

/// The `Failure` for a game that may not be resumed; any other error passes through.
fn refuseResume(ex: *Exchange, err: anyerror) anyerror {
    return switch (err) {
        error.GameMissing => ex.fail(.not_found, "That game does not exist.", null),
        error.NotAPlayer => ex.fail(.forbidden, "Only a player of that game can resume it.", null),
        error.NotSaved => ex.fail(.conflict, "Only a saved game can be resumed.", null),
        error.ResumeGone => ex.fail(.conflict, resume_gone_message, null),
        else => err,
    };
}

/// The `Failure` for a lobby refusal; any other error passes through.
fn refuse(ex: *Exchange, err: anyerror) anyerror {
    return switch (err) {
        error.LobbyFull => ex.fail(.conflict, "The lobby is full.", null),
        error.AlreadySeated => ex.fail(.conflict, "Leave your current table first.", null),
        error.TableNotFound => ex.fail(.not_found, "That table is gone.", null),
        error.TableFull => ex.fail(.conflict, "That table is full.", null),
        error.SeatReserved => ex.fail(.forbidden, reserved_message, null),
        error.NotHost => ex.fail(.forbidden, "Only the host can do that.", null),
        error.NotSeated => ex.fail(.forbidden, "You are not at this table.", null),
        error.Started => ex.fail(.conflict, "The game is already starting.", null),
        error.WrongCode => ex.fail(.forbidden, "Wrong invite code.", "invite_code"),
        error.ListMissing => ex.fail(.invalid_input, "Choose a list first.", "list_id"),
        error.NotReady => ex.fail(.conflict, "Both players must be ready.", null),
        error.ListMismatch => ex.fail(.conflict, list_mismatch_message, null),
        error.SettingsLocked => ex.fail(.conflict, locked_message, "settings"),
        error.ResumeFixed => ex.fail(.conflict, resume_fixed_message, null),
        error.NameInvalid => ex.fail(.invalid_input, name_message, "name"),
        error.MineralsInvalid => ex.fail(.invalid_input, minerals_message, "limits"),
        error.GasInvalid => ex.fail(.invalid_input, gas_message, "limits"),
        error.ClockInvalid => ex.fail(
            .invalid_input,
            clock_message,
            "clock_minutes",
        ),
        else => err,
    };
}
