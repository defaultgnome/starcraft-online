//! Profiles, history and the leaderboard. Owned by task S4.

const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;

pub fn profile(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn history(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn leaderboard(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}
