//! A signed-in browser for handler tests: it sends requests through the routes (`http.Fake`) and
//! keeps each answer, so a test reads status and body after the request is gone.

const std = @import("std");
const api = @import("api");
const App = @import("App.zig");
const Auth = @import("auth/Auth.zig");
const http = @import("http.zig");
const users = @import("store/users.zig");
const Allocator = std.mem.Allocator;

const Client = @This();

/// What a request got back; memory from the client's arena.
pub const Answer = struct {
    status: u16,
    body: []const u8,

    pub fn json(answer: Answer, comptime T: type, arena: Allocator) !T {
        return std.json.parseFromSliceLeaky(T, arena, answer.body, .{
            .ignore_unknown_fields = true,
        });
    }

    /// The message of a `Failure` body.
    pub fn message(answer: Answer, arena: Allocator) ![]const u8 {
        return (try answer.json(api.Failure, arena)).message;
    }
};

app: *App,
arena: Allocator,
user_id: api.UserId,
/// Null: not signed in.
token: ?Auth.Token,
address: []const u8 = "10.1.1.1",
now_s: u32 = 100,

/// A new account, signed in. Inserted directly, so it costs no password hash.
pub fn signUp(app: *App, arena: Allocator, username: []const u8) !Client {
    const email = try std.fmt.allocPrint(arena, "{s}@example.com", .{username});
    const id = try users.insert(&app.store, .{ .username = username, .email = email }, 0);
    const token = (try app.auth.createSession(id, null, 0)).?;
    return .{ .app = app, .arena = arena, .user_id = id, .token = token };
}

/// A new guest, signed in through the route.
pub fn guest(app: *App, arena: Allocator) !Client {
    var fake = http.Fake.init(.POST, "/api/auth/guest");
    defer fake.deinit();
    fake.json(.{});
    fake.from("10.9.9.9");
    var client = anonymous(app, arena);
    const reply = try fake.send(app, client.now_s);
    if (reply.status != 201) return error.GuestRefused;
    const cookie = reply.setCookie(App.session_cookie) orelse return error.NoCookie;
    client.token = cookie[0..@typeInfo(Auth.Token).array.len].*;
    client.user_id = (try reply.json(api.Me, fake.arena())).id;
    return client;
}

pub fn anonymous(app: *App, arena: Allocator) Client {
    return .{ .app = app, .arena = arena, .user_id = 0, .token = null };
}

/// `body` is sent as JSON unless the method is GET.
pub fn send(client: *Client, method: http.Method, path: []const u8, body: anytype) !Answer {
    var fake = http.Fake.init(method, path);
    defer fake.deinit();
    if (method != .GET) fake.json(body);
    if (client.token) |*token| fake.signedIn(token);
    fake.from(client.address);
    const reply = try fake.send(client.app, client.now_s);
    return .{ .status = reply.status, .body = try client.arena.dupe(u8, reply.body) };
}

pub fn get(client: *Client, path: []const u8) !Answer {
    return client.send(.GET, path, .{});
}

pub fn post(client: *Client, path: []const u8, body: anytype) !Answer {
    return client.send(.POST, path, body);
}

pub fn put(client: *Client, path: []const u8, body: anytype) !Answer {
    return client.send(.PUT, path, body);
}
