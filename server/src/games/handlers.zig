//! Reads of a game.

const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const access = @import("access.zig");
const replays = @import("replay.zig");
const rate_limit = @import("../auth/rate_limit.zig");

const too_long_message = "This game is too long to export or replay.";

/// Read from the database, not the room.
pub fn info(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const id = try ex.paramId("id");
    const found = try access.info(&app.store, ex.arena, id, user_id) orelse
        return ex.fail(.not_found, "Not found.", null);
    try ex.ok(found);
}

pub fn active(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const found: api.ActiveGame = .{ .game_id = try access.activeGameOf(&app.store, user_id) };
    try ex.ok(found);
}

/// A game that is not finished is reported as missing.
pub fn exportJson(app: *App, ex: *Exchange) anyerror!void {
    if (!app.rate_limit.allow(.game_export, ex.clientAddress(), ex.now_s)) {
        return ex.fail(.rate_limited, rate_limit.refusal, null);
    }
    const id = try ex.paramId("id");
    const found = access.exportFinished(&app.store, ex.arena, id) catch |err| switch (err) {
        error.ExportTooLarge => return ex.fail(.unavailable, too_long_message, null),
        else => return err,
    } orelse return ex.fail(.not_found, "Not found.", null);
    try ex.ok(found);
}

/// Signed in, like `info`: the screen needs the players' names from it anyway. It reads what an
/// export reads, so it spends the same allowance per address.
pub fn replay(app: *App, ex: *Exchange) anyerror!void {
    if (!app.rate_limit.allow(.game_export, ex.clientAddress(), ex.now_s)) {
        return ex.fail(.rate_limited, rate_limit.refusal, null);
    }
    _ = try app.requireUser(ex);
    const id = try ex.paramId("id");
    const found = replays.replayOf(&app.store, ex.arena, id) catch |err| switch (err) {
        error.ExportTooLarge => return ex.fail(.unavailable, too_long_message, null),
        error.Corrupt => return ex.fail(.unavailable, "This game can't be replayed.", null),
        else => return err,
    } orelse return ex.fail(.not_found, "Not found.", null);
    try ex.ok(found);
}
