//! Guest accounts (ADR-0030): a `users` row with a generated name and no way to sign in again,
//! deleted when its session ends.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Exchange = @import("../http.zig").Exchange;
const account_handlers = @import("account_handlers.zig");
const rate_limit = @import("rate_limit.zig");
const sign_out = @import("sign_out.zig");
const rooms = @import("../rooms/channel.zig");
const users = @import("../store/users.zig");
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.guest);

/// The numbers in guest names: six digits.
const number_first = 100_000;
const number_count = 900_000;
/// Soft limit, names tried for one new guest.
const name_tries_max = 8;
/// Soft limit, expired guests ended per new guest; the rest go with the next one.
const sweep_batch_max = 16;
/// How long a new guest is safe from the sweep while its session is being written.
const sweep_grace_s = 60;

var names_exhausted_reported: std.atomic.Value(bool) = .init(false);
var sweep_full_reported: std.atomic.Value(bool) = .init(false);

/// `POST /api/auth/guest`: a new guest, signed in.
pub fn create(app: *App, ex: *Exchange) anyerror!void {
    if (try app.optionalUser(ex) != null) return ex.fail(.conflict, "Sign out first.", null);
    if (!app.rate_limit.allow(.guest, ex.clientAddress(), ex.now_s)) {
        return ex.fail(.rate_limited, rate_limit.refusal, null);
    }
    // Cleaning up old guests must not keep a new one out.
    sweep(app, ex.arena, &app.sockets, ex.now_s) catch |err| {
        log.warn("guest cleanup failed: {t}", .{err});
    };
    const user_id = try insertNamed(app, ex.now_s, number_count) orelse
        return ex.fail(.unavailable, "No guest name is free. Try again.", null);
    try startSession(app, ex, user_id);
    try ex.created(try account_handlers.readMe(app, ex, user_id));
}

/// The one way a guest goes (sign out, or expiry): as account deletion does.
pub fn end(app: *App, arena: Allocator, user_id: api.UserId, now_s: u32) !void {
    // First, so each opponent in a loaded game sees the concede.
    rooms.concedeUser(app, arena, user_id, @as(i64, now_s) * std.time.ms_per_s);
    try users.deleteAccount(&app.store, user_id, now_s);
    rooms.dropClosed(app, arena, user_id);
    sign_out.everywhere(app, arena, user_id);
}

/// `online.isOnline` names the guests with an open socket: they are still here.
fn sweep(app: *App, arena: Allocator, online: anytype, now_s: u32) !void {
    var buffer: [sweep_batch_max]api.UserId = undefined;
    const expired = try users.expiredGuests(&app.store, now_s, sweep_grace_s, &buffer);
    if (expired.len == buffer.len and !sweep_full_reported.swap(true, .monotonic)) {
        log.info("guest cleanup reached its batch of {d}", .{sweep_batch_max});
    }
    for (expired) |user_id| {
        if (online.isOnline(user_id)) continue;
        // One guest that cannot be ended must not keep the others.
        end(app, arena, user_id, now_s) catch |err| {
            log.warn("guest {d} not ended: {t}", .{ user_id, err });
        };
    }
}

/// Null when every name tried was taken. `numbers` is how many names there are to pick from.
fn insertNamed(app: *App, now_s: u32, numbers: u32) !?api.UserId {
    std.debug.assert(numbers >= 1);
    std.debug.assert(numbers <= number_count);
    for (0..name_tries_max) |_| {
        var random: [4]u8 = undefined;
        try app.io.randomSecure(&random);
        const number = number_first + std.mem.readInt(u32, &random, .little) % numbers;
        var buffer: [16]u8 = undefined;
        // "Guest " and six digits fit.
        const name = std.fmt.bufPrint(&buffer, "Guest {d}", .{number}) catch unreachable;
        const new: users.NewUser = .{ .username = name, .guest = true };
        return users.insert(&app.store, new, now_s) catch |err| switch (err) {
            error.Constraint => continue,
            else => return err,
        };
    }
    if (!names_exhausted_reported.swap(true, .monotonic)) {
        log.warn("no free guest name after {d} tries", .{name_tries_max});
    }
    return null;
}

/// A browser-session cookie: closing the browser ends the guest.
fn startSession(app: *App, ex: *Exchange, user_id: api.UserId) !void {
    // Null only for a deleted account or a replaced password, and this one is new.
    const token = try app.auth.createSession(user_id, null, ex.now_s) orelse
        return error.UserNotFound;
    try ex.setCookie(App.session_cookie, try ex.arena.dupe(u8, &token), null);
}

test "a guest is refused a name once the tries run out" {
    const app = try App.createForTest();
    defer app.destroyForTest();
    try std.testing.expect(try insertNamed(app, 0, 1) != null);
    // Quiet: the limit's warning is expected here.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try std.testing.expectEqual(null, try insertNamed(app, 0, 1));
}

const Online = struct {
    id: api.UserId,

    fn isOnline(online: Online, user_id: api.UserId) bool {
        return online.id == user_id;
    }
};

fn insertForTest(app: *App, name: []const u8) !api.UserId {
    return users.insert(&app.store, .{ .username = name, .guest = true }, 0);
}

fn deletedForTest(app: *App, arena: Allocator, user_id: api.UserId) !bool {
    return (try users.findById(&app.store, arena, user_id)).?.deleted_at_s != null;
}

test "the sweep leaves a guest with an open socket" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const app = try App.createForTest();
    defer app.destroyForTest();
    const online = try insertForTest(app, "Guest 1");
    const gone = try insertForTest(app, "Guest 2");
    try sweep(app, arena.allocator(), Online{ .id = online }, 1000);
    try std.testing.expect(!try deletedForTest(app, arena.allocator(), online));
    try std.testing.expect(try deletedForTest(app, arena.allocator(), gone));
}

test "a guest that cannot be ended does not stop the sweep" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const app = try App.createForTest();
    defer app.destroyForTest();
    var ids: [8]api.UserId = undefined;
    for (&ids, 0..) |*id, index| {
        var buffer: [16]u8 = undefined;
        id.* = try insertForTest(app, try std.fmt.bufPrint(&buffer, "Guest {d}", .{index}));
    }
    // Every other one is stuck, so some stuck one comes before a free one in any likely order.
    const trigger = try app.store.db.prepare(
        "CREATE TRIGGER stuck BEFORE UPDATE ON users " ++
            "WHEN old.username IN ('Guest 0', 'Guest 2', 'Guest 4', 'Guest 6') " ++
            "BEGIN SELECT RAISE(ABORT, 'stuck'); END",
    );
    defer trigger.deinit();
    try std.testing.expect(!try trigger.step());
    // Quiet: the failures' warnings are expected here.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try sweep(app, arena.allocator(), Online{ .id = 0 }, 1000);
    for (ids, 0..) |id, index| {
        const deleted = try deletedForTest(app, arena.allocator(), id);
        try std.testing.expectEqual(index % 2 == 1, deleted);
    }
}
