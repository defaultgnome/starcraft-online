//! Discord and email links. Owned by task S3.

const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;

pub fn unlinkDiscord(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn verifyEmail(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn requestReset(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn confirmReset(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn discordStart(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn discordCallback(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

/// Emails a verification link to a new address. A no-op until S3.
pub fn sendVerification(
    app: *App,
    ex: *Exchange,
    user_id: api.UserId,
    email: []const u8,
) !void {
    _ = .{ app, ex, user_id, email };
}
