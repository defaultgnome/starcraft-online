//! `/api/tables`: sign-in, lookups in the store, one lobby call, then tell the sockets.

const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const Lobby = @import("Lobby.zig");
const invite = @import("invite.zig");
const hub = @import("../notify/hub.zig");
const users = @import("../store/users.zig");
const lists = @import("../store/lists.zig");
const games = @import("../store/games.zig");

pub fn all(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    try hub.prune(app, ex.arena, ex.now_s);
    try ex.ok(try app.lobby.listVisible(ex.arena, user_id));
}

pub fn create(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const request = try ex.body(api.TableCreate);
    const host = try users.publicUser(&app.store, ex.arena, user_id);
    var random: [invite.random_len]u8 = undefined;
    try app.io.randomSecure(&random);
    const change = app.lobby.create(ex.arena, host, request, random, ex.now_s) catch |err|
        return refuse(ex, err);
    hub.publish(app, ex.arena, change);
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
    const change = app.lobby.update(ex.arena, table_id, user_id, request) catch |err|
        return refuse(ex, err);
    try answer(app, ex, change);
}

pub fn join(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    const request = try ex.body(api.TableJoin);
    const user = try users.publicUser(&app.store, ex.arena, user_id);
    const change = app.lobby.join(ex.arena, table_id, user, request.invite_code) catch |err|
        return refuse(ex, err);
    try answer(app, ex, change);
}

pub fn leave(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    const change = app.lobby.leave(ex.arena, table_id, user_id) catch |err|
        return refuse(ex, err);
    hub.publish(app, ex.arena, change);
    ex.noContent();
}

pub fn seat(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    const request = try ex.body(api.SeatUpdate);
    var summary: ?api.ListSummary = null;
    if (request.list_id) |list_id| {
        const list = try lists.findOwned(&app.store, ex.arena, user_id, list_id) orelse
            return ex.fail(.not_found, "That list no longer exists.", "list_id");
        summary = .{
            .id = list.id,
            .name = list.name,
            .faction = list.faction,
            .scale = list.scale,
            .minerals = list.minerals,
        };
    }
    const lobby = &app.lobby;
    const change = lobby.setSeat(ex.arena, table_id, user_id, summary, request.ready) catch |err|
        return refuse(ex, err);
    try answer(app, ex, change);
}

pub fn start(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const table_id = try ex.paramId("id");
    const starting = app.lobby.beginStart(table_id, user_id) catch |err| return refuse(ex, err);
    const game_id = createGame(app, ex, starting) catch |err| {
        app.lobby.abortStart(table_id);
        // The deleted player's seat is pruned like any absent player's.
        if (err != error.PlayerDeleted) return err;
        return ex.fail(.conflict, "A player's account was deleted.", null);
    };
    hub.publish(app, ex.arena, app.lobby.finishStart(table_id));
    const started: api.TableStarted = .{ .table_id = table_id, .game_id = game_id };
    for (starting.players) |player| hub.tableStarted(app, ex.arena, player.user_id, started);
    try ex.ok(started);
}

/// The lists are read again: the game keeps them as they are now.
fn createGame(app: *App, ex: *Exchange, starting: Lobby.Starting) !api.GameId {
    var players: [2]games.Player = undefined;
    for (&players, starting.players) |*player, seated| {
        const found = try lists.findOwned(&app.store, ex.arena, seated.user_id, seated.list_id);
        const list = found orelse
            return ex.fail(.conflict, "A chosen list was deleted. Choose another one.", null);
        player.* = .{ .user_id = seated.user_id, .list = list };
    }
    var game_seed: [32]u8 = undefined;
    try app.io.randomSecure(&game_seed);
    return games.createFromTable(&app.store, ex.arena, .{
        .settings = starting.settings,
        .players = players,
        .seed = game_seed,
    }, ex.now_s);
}

/// For callers who are still seated: the invite code in the table is theirs to see.
fn answer(app: *App, ex: *Exchange, change: Lobby.Change) !void {
    hub.publish(app, ex.arena, change);
    try ex.ok(change.table.?);
}

/// The `Failure` for a lobby refusal; any other error passes through.
fn refuse(ex: *Exchange, err: anyerror) anyerror {
    return switch (err) {
        error.LobbyFull => ex.fail(.conflict, "The lobby is full.", null),
        error.AlreadySeated => ex.fail(.conflict, "Leave your current table first.", null),
        error.TableNotFound => ex.fail(.not_found, "That table is gone.", null),
        error.TableFull => ex.fail(.conflict, "That table is full.", null),
        error.NotHost => ex.fail(.forbidden, "Only the host can do that.", null),
        error.NotSeated => ex.fail(.forbidden, "You are not at this table.", null),
        error.Started => ex.fail(.conflict, "The game is already starting.", null),
        error.WrongCode => ex.fail(.forbidden, "Wrong invite code.", "invite_code"),
        error.ListMissing => ex.fail(.invalid_input, "Choose a list first.", "list_id"),
        error.NotReady => ex.fail(.conflict, "Both players must be ready.", null),
        error.NameInvalid => ex.fail(.invalid_input, "Use a name of 1 to 40 characters.", "name"),
        error.MineralsInvalid => ex.fail(
            .invalid_input,
            "Set a Minerals limit from 1 to 100000.",
            "minerals_limit",
        ),
        error.ClockInvalid => ex.fail(
            .invalid_input,
            "Set a clock from 1 to 600 minutes, or none.",
            "clock_minutes",
        ),
        else => err,
    };
}
