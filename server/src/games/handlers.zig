//! Reads of a game.

const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const games = @import("../store/games.zig");

/// A game the caller may not see is reported as missing.
pub fn exportJson(app: *App, ex: *Exchange) anyerror!void {
    const id = try ex.paramId("id");
    const viewer = if (try app.optionalUser(ex)) |session| session.user_id else null;
    const found = try games.exportFor(&app.store, ex.arena, id, viewer) orelse
        return ex.fail(.not_found, "Not found.", null);
    try ex.ok(found);
}
