//! Army lists. Another user's list answers 404: it is never revealed.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const lists = @import("../store/lists.zig");
const rules = @import("validate.zig");
const channel = @import("../lobby/channel.zig");

const not_found_message = "No such list.";
const too_many_lists = std.fmt.comptimePrint(
    "You have {d} lists. Delete one first.",
    .{lists.lists_per_user_max},
);

pub fn all(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    try ex.ok(try lists.allOwned(&app.store, ex.arena, user_id, rules.minerals));
}

pub fn create(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const input = try checkedInput(ex);
    const store = &app.store;
    const cost = rules.minerals;
    const list = lists.insert(store, ex.arena, user_id, input, ex.now_s, cost) catch |err|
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
    const cost = rules.minerals;
    const list = try lists.update(store, ex.arena, user_id, id, input, ex.now_s, cost) orelse
        return ex.fail(.not_found, not_found_message, null);
    // Read back, as `createGame` reads it, so the fingerprints agree.
    const stored = try lists.findOwned(store, ex.arena, user_id, id, cost) orelse
        return ex.fail(.not_found, not_found_message, null);
    const print = try lists.fingerprint(ex.arena, stored);
    channel.listChanged(app, ex.arena, user_id, id, lists.summary(list), print);
    try ex.ok(list);
}

pub fn delete(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const id = try ex.paramId("id");
    if (!try lists.delete(&app.store, user_id, id)) {
        return ex.fail(.not_found, not_found_message, null);
    }
    channel.listChanged(app, ex.arena, user_id, id, null, 0);
    ex.noContent();
}

pub fn validate(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const id = try ex.paramId("id");
    const list = try lists.findOwned(&app.store, ex.arena, user_id, id, rules.minerals) orelse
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
