//! The Discord OAuth calls: where to send the browser, and who a returned code belongs to.

const std = @import("std");
const Config = @import("../config.zig").Config;
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.discord);

const authorize_url = "https://discord.com/oauth2/authorize";
const token_url = "https://discord.com/api/oauth2/token";
const user_url = "https://discord.com/api/users/@me";
/// Soft limit, bytes: a longer answer from Discord fails the sign-in.
const answer_len_max = 16 * 1024;
/// Soft limits, bytes: what we take from the browser and from Discord.
const code_len_max = 512;
const id_len_max = 32;
/// Soft limit: sign-ins talking to Discord at once; one more is refused, not queued, so a
/// stalled Discord cannot hold every request thread.
const concurrent_max = 4;
/// Soft limit, seconds: both calls of one sign-in.
const timeout_s = 10;

/// How many sign-ins talk to Discord now. One per server (`App.discord_gate`).
pub const Gate = struct {
    in_flight: std.atomic.Value(u32) = .init(0),
    limit_reported: std.atomic.Value(bool) = .init(false),

    fn acquire(gate: *Gate) bool {
        if (gate.in_flight.fetchAdd(1, .monotonic) < concurrent_max) return true;
        gate.release();
        if (!gate.limit_reported.swap(true, .monotonic)) {
            log.warn("{d} Discord sign-ins at once: refusing more", .{concurrent_max});
        }
        return false;
    }

    fn release(gate: *Gate) void {
        _ = gate.in_flight.fetchSub(1, .monotonic);
    }
};

pub const Identity = struct { id: []const u8, username: []const u8 };

pub fn authorizeUrl(
    arena: Allocator,
    client_id: []const u8,
    redirect_uri: []const u8,
    state: []const u8,
) ![]const u8 {
    const query = try encodeForm(arena, &.{
        .{ "response_type", "code" },
        .{ "client_id", client_id },
        .{ "scope", "identify" },
        .{ "state", state },
        .{ "redirect_uri", redirect_uri },
    });
    return std.mem.concat(arena, u8, &.{ authorize_url, "?", query });
}

/// Exchanges the code for a token, and the token for the user. The only network calls.
pub fn identify(
    gate: *Gate,
    arena: Allocator,
    io: std.Io,
    config: Config.Discord,
    redirect_uri: []const u8,
    code: []const u8,
) !Identity {
    if (code.len > code_len_max) return error.DiscordRefused;
    if (!gate.acquire()) return error.DiscordBusy;
    defer gate.release();
    const limit: std.Io.Duration = .fromSeconds(timeout_s);
    return within(io, limit, exchange, .{ arena, io, config, redirect_uri, code });
}

/// `function`'s result, or `error.Timeout` after canceling it.
fn within(
    io: std.Io,
    limit: std.Io.Duration,
    function: anytype,
    args: std.meta.ArgsTuple(@TypeOf(function)),
) @typeInfo(@TypeOf(function)).@"fn".return_type.? {
    const Result = @typeInfo(@TypeOf(function)).@"fn".return_type.?;
    const Race = union(enum) { done: Result, expired: std.Io.Cancelable!void };
    var buffer: [2]Race = undefined;
    var race: std.Io.Select(Race) = .init(io, &buffer);
    // The loser is canceled; what it allocated is in the caller's arena.
    defer race.cancelDiscard();
    try race.concurrent(.done, function, args);
    try race.concurrent(.expired, std.Io.sleep, .{ io, limit, .awake });
    return switch (try race.await()) {
        .done => |result| result,
        .expired => error.Timeout,
    };
}

fn exchange(
    arena: Allocator,
    io: std.Io,
    config: Config.Discord,
    redirect_uri: []const u8,
    code: []const u8,
) anyerror!Identity {
    var client: std.http.Client = .{ .allocator = arena, .io = io };
    defer client.deinit();
    const form = try encodeForm(arena, &.{
        .{ "grant_type", "authorization_code" },
        .{ "code", code },
        .{ "redirect_uri", redirect_uri },
        .{ "client_id", config.client_id },
        .{ "client_secret", config.client_secret },
    });
    const granted = try send(arena, &client, .{
        .location = .{ .url = token_url },
        .payload = form,
        .headers = .{ .content_type = .{ .override = "application/x-www-form-urlencoded" } },
    });
    const bearer = try bearerOf(arena, granted);
    const user = try send(arena, &client, .{
        .location = .{ .url = user_url },
        .headers = .{ .authorization = .{ .override = bearer } },
    });
    return parseIdentity(arena, user);
}

fn send(
    arena: Allocator,
    client: *std.http.Client,
    options: std.http.Client.FetchOptions,
) ![]const u8 {
    var writer: std.Io.Writer = .fixed(try arena.alloc(u8, answer_len_max));
    var bounded = options;
    bounded.response_writer = &writer;
    bounded.redirect_behavior = .unhandled;
    const result = try client.fetch(bounded);
    if (result.status != .ok) return error.DiscordRefused;
    return writer.buffered();
}

fn bearerOf(arena: Allocator, answer: []const u8) ![]const u8 {
    const Grant = struct { access_token: []const u8 };
    const grant = try std.json.parseFromSliceLeaky(Grant, arena, answer, .{
        .ignore_unknown_fields = true,
    });
    // It goes into a header.
    for (grant.access_token) |char| {
        if (!std.ascii.isPrint(char)) return error.DiscordRefused;
    }
    return std.mem.concat(arena, u8, &.{ "Bearer ", grant.access_token });
}

fn parseIdentity(arena: Allocator, answer: []const u8) !Identity {
    const identity = try std.json.parseFromSliceLeaky(Identity, arena, answer, .{
        .ignore_unknown_fields = true,
    });
    if (identity.id.len == 0) return error.DiscordRefused;
    if (identity.id.len > id_len_max) return error.DiscordRefused;
    return identity;
}

fn encodeForm(arena: Allocator, pairs: []const [2][]const u8) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    for (pairs, 0..) |pair, index| {
        if (index > 0) try out.writer.writeByte('&');
        try out.writer.print("{s}=", .{pair[0]});
        for (pair[1]) |char| {
            if (std.ascii.isAlphanumeric(char) or std.mem.findScalar(u8, "-._~", char) != null) {
                try out.writer.writeByte(char);
            } else try out.writer.print("%{X:0>2}", .{char});
        }
    }
    return out.written();
}

test "the authorize URL encodes its values" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const url = try authorizeUrl(arena.allocator(), "42", "http://h:1/cb", "a&b");
    try std.testing.expectEqualStrings(authorize_url ++ "?response_type=code&client_id=42" ++
        "&scope=identify&state=a%26b&redirect_uri=http%3A%2F%2Fh%3A1%2Fcb", url);
}

test "Discord's answers are checked" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const user = try parseIdentity(a, "{\"id\":\"7\",\"username\":\"mira\",\"avatar\":null}");
    try std.testing.expectEqualStrings("7", user.id);
    const nameless = "{\"id\":\"\",\"username\":\"x\"}";
    try std.testing.expectError(error.DiscordRefused, parseIdentity(a, nameless));
    const bearer = try bearerOf(a, "{\"access_token\":\"abc\",\"expires_in\":1}");
    try std.testing.expectEqualStrings("Bearer abc", bearer);
    const injected = "{\"access_token\":\"a\\r\\nb\"}";
    try std.testing.expectError(error.DiscordRefused, bearerOf(a, injected));
}

fn answerAfter(io: std.Io, delay: std.Io.Duration) anyerror!u8 {
    try std.Io.sleep(io, delay, .awake);
    return 7;
}

test "a call that stalls is canceled" {
    const io = std.testing.io;
    const quick = within(io, .fromSeconds(60), answerAfter, .{ io, .zero });
    try std.testing.expectEqual(@as(u8, 7), try quick);
    const stalled = within(io, .fromMilliseconds(1), answerAfter, .{ io, .fromSeconds(60) });
    try std.testing.expectError(error.Timeout, stalled);
}

test "one sign-in over the limit is refused" {
    // Quiet: the limit's warning is expected here.
    var gate: Gate = .{ .limit_reported = .init(true) };
    for (0..concurrent_max) |_| try std.testing.expect(gate.acquire());
    try std.testing.expect(!gate.acquire());
    for (0..concurrent_max) |_| gate.release();
    try std.testing.expect(gate.acquire());
    gate.release();
}
