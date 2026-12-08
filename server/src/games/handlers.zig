//! Reads of a game.

const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const games = @import("../store/games.zig");
const rate_limit = @import("../auth/rate_limit.zig");

const too_long_message = "This game is too long to export.";

/// A game that is not finished is reported as missing.
pub fn exportJson(app: *App, ex: *Exchange) anyerror!void {
    if (!app.rate_limit.allow(.game_export, ex.clientAddress(), ex.now_s)) {
        return ex.fail(.rate_limited, rate_limit.refusal, null);
    }
    const id = try ex.paramId("id");
    const found = games.exportFinished(&app.store, ex.arena, id) catch |err| switch (err) {
        error.ExportTooLarge => return ex.fail(.unavailable, too_long_message, null),
        else => return err,
    } orelse return ex.fail(.not_found, "Not found.", null);
    try ex.ok(found);
}
