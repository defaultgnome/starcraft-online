//! Requests through the routes to the account handlers: status codes, bodies and limits.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const http = @import("../http.zig");
const account = @import("account.zig");
const users = @import("../store/users.zig");
const rate_limit = @import("rate_limit.zig");

const mira: api.RegisterRequest = .{
    .username = "Mira",
    .email = "mira@example.com",
    .password = "correct horse",
};
const window_s = 15 * 60;

fn registerAs(app: *App, request: api.RegisterRequest, address: []const u8) !u16 {
    var fake = http.Fake.init(.POST, "/api/auth/register");
    defer fake.deinit();
    fake.json(request);
    fake.from(address);
    return (try fake.send(app, 100)).status;
}

fn loginAs(
    app: *App,
    login: []const u8,
    secret: []const u8,
    address: []const u8,
    now_s: u32,
) !u16 {
    var fake = http.Fake.init(.POST, "/api/auth/login");
    defer fake.deinit();
    fake.json(api.LoginRequest{ .login = login, .password = secret });
    fake.from(address);
    return (try fake.send(app, now_s)).status;
}

test "register signs the new account in" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    var fake = http.Fake.init(.POST, "/api/auth/register");
    defer fake.deinit();
    fake.json(mira);
    fake.from("10.0.0.1");
    const reply = try fake.send(app, 100);
    try std.testing.expectEqual(201, reply.status);
    try std.testing.expect(reply.setCookie(App.session_cookie) != null);
    const me = try reply.json(api.Me, fake.arena());
    try std.testing.expectEqualStrings("Mira", me.username);
}

test "a taken email or username is a 409 naming its field" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    try std.testing.expectEqual(201, try registerAs(app, mira, "10.0.0.1"));

    var other_name = mira;
    other_name.username = "Other";
    var by_email = http.Fake.init(.POST, "/api/auth/register");
    defer by_email.deinit();
    by_email.json(other_name);
    by_email.from("10.0.0.2");
    const email_reply = try by_email.send(app, 100);
    try std.testing.expectEqual(409, email_reply.status);
    const email_failure = try email_reply.json(api.Failure, by_email.arena());
    try std.testing.expectEqualStrings("email", email_failure.field.?);

    var other_email = mira;
    other_email.email = "other@example.com";
    var by_name = http.Fake.init(.POST, "/api/auth/register");
    defer by_name.deinit();
    by_name.json(other_email);
    by_name.from("10.0.0.3");
    const name_reply = try by_name.send(app, 100);
    try std.testing.expectEqual(409, name_reply.status);
    const name_failure = try name_reply.json(api.Failure, by_name.arena());
    try std.testing.expectEqualStrings("username", name_failure.field.?);
}

test "register refuses the deleted account's name, a form body and no body" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    var reserved = mira;
    reserved.username = users.deleted_username;
    try std.testing.expectEqual(400, try registerAs(app, reserved, "10.0.0.1"));

    var form = http.Fake.init(.POST, "/api/auth/register");
    defer form.deinit();
    form.body("application/x-www-form-urlencoded", "username=Mira");
    try std.testing.expectEqual(400, (try form.send(app, 100)).status);

    var empty = http.Fake.init(.POST, "/api/auth/register");
    defer empty.deinit();
    empty.inner.header("content-type", "application/json");
    try std.testing.expectEqual(400, (try empty.send(app, 100)).status);
}

test "an address that used up its registrations gets a 429; another does not" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    // Spent directly: each real registration costs a password hash.
    while (app.rate_limit.allow(.register, "10.0.0.9", 100)) {}
    try std.testing.expectEqual(429, try registerAs(app, mira, "10.0.0.9"));
    try std.testing.expectEqual(201, try registerAs(app, mira, "10.0.0.10"));
}

test "a wrong password is a 401; an address that failed too often is locked, not the owner" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    try std.testing.expectEqual(201, try registerAs(app, mira, "10.0.0.1"));
    try std.testing.expectEqual(401, try loginAs(app, "Mira", "wrong password", "10.0.0.5", 100));
    try std.testing.expectEqual(401, try loginAs(app, "nobody", "wrong password", "10.0.0.5", 100));
    for (0..8) |_| try std.testing.expect(app.rate_limit.allow(.login, "10.0.0.5", 100));
    // Even the right password: guessing from this address gains nothing.
    try std.testing.expectEqual(429, try loginAs(app, "Mira", "correct horse", "10.0.0.5", 100));
    const owner = try loginAs(app, "mira@example.com", "correct horse", "10.0.0.6", 100);
    try std.testing.expectEqual(200, owner);
}

test "wrong guesses cannot pass the address limit, even with the right password last" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    try std.testing.expectEqual(201, try registerAs(app, mira, "10.0.0.1"));
    var refused: usize = 0;
    for (0..25) |_| {
        const status = try loginAs(app, "Mira", "wrong password", "10.0.0.9", 100);
        if (status == 429) refused += 1 else try std.testing.expectEqual(401, status);
    }
    try std.testing.expectEqual(15, refused);
    try std.testing.expectEqual(429, try loginAs(app, "Mira", "correct horse", "10.0.0.9", 100));
}

test "a name that failed from many addresses is held out for one window only" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    try std.testing.expectEqual(201, try registerAs(app, mira, "10.0.0.1"));
    for (0..50) |_| try std.testing.expect(app.rate_limit.allow(.login_name, "Mira", 100));
    try std.testing.expectEqual(429, try loginAs(app, "Mira", "correct horse", "10.0.0.7", 101));
    const later = 100 + window_s;
    try std.testing.expectEqual(200, try loginAs(app, "Mira", "correct horse", "10.0.0.7", later));
}

test "good sign-ins use up no attempts" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    try std.testing.expectEqual(201, try registerAs(app, mira, "10.0.0.1"));
    for (0..3) |_| {
        const status = try loginAs(app, "Mira", "correct horse", "10.0.0.8", 100);
        try std.testing.expectEqual(200, status);
    }
    try std.testing.expectEqual(10, remaining(app, .login, "10.0.0.8"));
    try std.testing.expectEqual(50, remaining(app, .login_name, "Mira"));
}

test "a failure of ours does not use up attempts, a wrong password does" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    // A stored hash that is no PHC string: checking it fails with an error, not a mismatch.
    const broken: users.NewUser = .{
        .username = "Broken",
        .email = "b@example.com",
        .password_hash = "not a hash",
    };
    _ = try users.insert(&app.store, broken, 0);
    const outcome = loginAs(app, "Broken", "whatever", "10.0.0.20", 100);
    try std.testing.expect(if (outcome) |status| status >= 500 else |_| true);
    try std.testing.expectEqual(10, remaining(app, .login, "10.0.0.20"));
    try std.testing.expectEqual(50, remaining(app, .login_name, "Broken"));
    try std.testing.expectEqual(401, try loginAs(app, "nobody", "wrong", "10.0.0.21", 100));
    try std.testing.expectEqual(9, remaining(app, .login, "10.0.0.21"));
}

test "a name over its cap gives the address's attempt back" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    try std.testing.expectEqual(201, try registerAs(app, mira, "10.0.0.1"));
    for (0..50) |_| try std.testing.expect(app.rate_limit.allow(.login_name, "Mira", 100));
    try std.testing.expectEqual(429, try loginAs(app, "Mira", "x", "10.0.0.22", 100));
    try std.testing.expectEqual(10, remaining(app, .login, "10.0.0.22"));
}

/// How many more attempts the key has, found by spending them: use it last in a test.
fn remaining(app: *App, kind: rate_limit.Kind, name: []const u8) usize {
    var count: usize = 0;
    while (app.rate_limit.allow(kind, name, 100)) count += 1;
    return count;
}

test "logout ends the session: the cookie no longer signs in" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    const id = try users.insert(&app.store, .{ .username = "Mira", .email = "m@b.co" }, 0);
    const token = (try app.auth.createSession(id, null, 100)).?;

    var signed = http.Fake.init(.GET, "/api/me");
    defer signed.deinit();
    signed.signedIn(&token);
    try std.testing.expectEqual(200, (try signed.send(app, 101)).status);

    var out = http.Fake.init(.POST, "/api/auth/logout");
    defer out.deinit();
    out.json(.{});
    out.signedIn(&token);
    try std.testing.expectEqual(204, (try out.send(app, 102)).status);

    var after = http.Fake.init(.GET, "/api/me");
    defer after.deinit();
    after.signedIn(&token);
    try std.testing.expectEqual(401, (try after.send(app, 103)).status);
}

test "a profile update with an icon that does not exist is a 400" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    const id = try users.insert(&app.store, .{ .username = "Mira", .email = "m@b.co" }, 0);
    const token = (try app.auth.createSession(id, null, 100)).?;
    var fake = http.Fake.init(.PUT, "/api/me");
    defer fake.deinit();
    fake.signedIn(&token);
    fake.json(api.MeUpdate{
        .username = "Mira",
        .icon_id = account.icon_id_count,
        .settings = .{},
    });
    try std.testing.expectEqual(400, (try fake.send(app, 101)).status);
}

test "a profile update with a setting removed since still saves" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    const id = try users.insert(&app.store, .{ .username = "Mira", .email = "m@b.co" }, 0);
    const token = (try app.auth.createSession(id, null, 100)).?;
    var fake = http.Fake.init(.PUT, "/api/me");
    defer fake.deinit();
    fake.signedIn(&token);
    fake.body("application/json",
        \\{"username":"Mira","icon_id":0,"settings":{"controls":{"grid":"KeyH","zones":"KeyZ"}}}
    );
    const reply = try fake.send(app, 101);
    try std.testing.expectEqual(200, reply.status);
    const me = try reply.json(api.Me, fake.arena());
    try std.testing.expectEqualStrings("KeyH", me.settings.controls.grid);
}
