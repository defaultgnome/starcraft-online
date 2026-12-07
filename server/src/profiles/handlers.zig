//! Profiles, history and the leaderboard: public reads.

const std = @import("std");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const history_store = @import("../store/history.zig");
const users = @import("../store/users.zig");

const page_len_default = 20;
const no_user_message = "No such user.";
const limit_message = std.fmt.comptimePrint("limit is 1 to {d}.", .{history_store.page_len_max});

pub fn profile(app: *App, ex: *Exchange) anyerror!void {
    const id = try ex.paramId("id");
    const found = try history_store.profile(&app.store, ex.arena, id) orelse
        return ex.fail(.not_found, no_user_message, null);
    try ex.ok(found);
}

pub fn history(app: *App, ex: *Exchange) anyerror!void {
    const id = try ex.paramId("id");
    const before = try queryNumber(ex, "before");
    const limit = try queryNumber(ex, "limit") orelse page_len_default;
    if (limit < 1 or limit > history_store.page_len_max) {
        return ex.fail(.invalid_input, limit_message, "limit");
    }
    // An unknown user has no history to page through: say so.
    if (try users.findById(&app.store, ex.arena, id) == null) {
        return ex.fail(.not_found, no_user_message, null);
    }
    try ex.ok(try history_store.page(&app.store, ex.arena, id, before, limit));
}

pub fn leaderboard(app: *App, ex: *Exchange) anyerror!void {
    try ex.ok(try history_store.leaderboard(&app.store, ex.arena));
}

fn queryNumber(ex: *Exchange, name: []const u8) !?u32 {
    const text = ex.query(name) orelse return null;
    return std.fmt.parseInt(u32, text, 10) catch
        ex.fail(.invalid_input, "Expected a number.", name);
}
