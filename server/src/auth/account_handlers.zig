//! Register, sign in and out, and the signed-in account. Owned by task S2.

const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;

pub fn register(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn login(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn logout(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn me(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn updateMe(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn deleteMe(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn changePassword(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}
