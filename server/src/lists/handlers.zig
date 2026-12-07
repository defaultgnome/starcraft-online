//! Army lists. Owned by task S4.

const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;

pub fn all(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn create(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn update(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn delete(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}

pub fn validate(_: *App, ex: *Exchange) anyerror!void {
    return ex.fail(.unavailable, "Not built yet", null);
}
