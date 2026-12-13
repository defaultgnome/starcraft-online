//! Army lists. Another user's list answers 404: it is never revealed.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const owned = @import("owned.zig");
const rules = @import("validate.zig");
const channel = @import("../lobby/channel.zig");

const not_found_message = "No such list.";
const too_many_lists = std.fmt.comptimePrint(
    "You have {d} lists. Delete one first.",
    .{owned.count_max},
);

pub fn all(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    try ex.ok(try owned.all(&app.store, ex.arena, user_id));
}

pub fn create(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const input = try checkedInput(ex);
    const list = owned.insert(&app.store, ex.arena, user_id, input, ex.now_s) catch |err|
        switch (err) {
            error.TooManyLists => return ex.fail(.conflict, too_many_lists, null),
            else => return err,
        };
    try ex.created(list);
}

pub fn update(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const id = try ex.paramId("id");
    const input = try checkedInput(ex);
    const store = &app.store;
    const list = try owned.update(store, ex.arena, user_id, id, input, ex.now_s) orelse
        return ex.fail(.not_found, not_found_message, null);
    // Read back, as `createGame` reads it, so the fingerprints agree.
    const stored = try owned.find(store, ex.arena, user_id, id) orelse
        return ex.fail(.not_found, not_found_message, null);
    const print = try owned.fingerprint(ex.arena, stored);
    // The list is unseated when it no longer fits its table (R-011).
    const fits = if (app.lobby.settingsOf(user_id)) |table|
        try rules.fitsTable(ex.arena, stored, table.limits, table.map)
    else
        true;
    channel.listChanged(app, ex.arena, user_id, id, owned.summary(list), print, fits);
    try ex.ok(list);
}

pub fn delete(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const id = try ex.paramId("id");
    if (!try owned.delete(&app.store, user_id, id)) {
        return ex.fail(.not_found, not_found_message, null);
    }
    channel.listChanged(app, ex.arena, user_id, id, null, 0, true);
    ex.noContent();
}

pub fn validate(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const id = try ex.paramId("id");
    const list = try owned.find(&app.store, ex.arena, user_id, id) orelse
        return ex.fail(.not_found, not_found_message, null);
    try ex.ok(try rules.legality(ex.arena, list));
}

fn checkedInput(ex: *Exchange) !api.ListInput {
    const input = try ex.body(api.ListInput);
    if (rules.check(input)) |problem| {
        return ex.fail(.invalid_input, problem.message, problem.field);
    }
    return input;
}
