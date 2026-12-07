//! Army lists. Another user's list answers 404: it is never revealed.

const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const lists = @import("../store/lists.zig");
const rules = @import("validate.zig");

const not_found_message = "No such list.";

pub fn all(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    try ex.ok(try lists.allOwned(&app.store, ex.arena, user_id));
}

pub fn create(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const input = try checkedInput(ex);
    const list = lists.insert(&app.store, ex.arena, user_id, input, ex.now_s) catch |err|
        switch (err) {
            error.TooManyLists => return ex.fail(
                .conflict,
                "You have 50 lists. Delete one first.",
                null,
            ),
            else => return err,
        };
    try ex.created(list);
}

pub fn update(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const id = try ex.paramId("id");
    const input = try checkedInput(ex);
    const list = try lists.update(&app.store, ex.arena, user_id, id, input, ex.now_s) orelse
        return ex.fail(.not_found, not_found_message, null);
    try ex.ok(list);
}

pub fn delete(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const id = try ex.paramId("id");
    if (!try lists.delete(&app.store, user_id, id)) {
        return ex.fail(.not_found, not_found_message, null);
    }
    ex.noContent();
}

pub fn validate(app: *App, ex: *Exchange) anyerror!void {
    const user_id = try app.requireUser(ex);
    const id = try ex.paramId("id");
    const list = try lists.findOwned(&app.store, ex.arena, user_id, id) orelse
        return ex.fail(.not_found, not_found_message, null);
    try ex.ok(rules.legality(list));
}

fn checkedInput(ex: *Exchange) !api.ListInput {
    const input = try ex.body(api.ListInput);
    if (rules.check(input)) |problem| {
        return ex.fail(.invalid_input, problem.message, problem.field);
    }
    return input;
}
