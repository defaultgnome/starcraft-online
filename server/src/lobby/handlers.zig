//! `/api/tables`. Owned by task S5.

const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;

pub fn all(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn create(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn get(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn update(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn join(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn leave(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn seat(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn start(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}
