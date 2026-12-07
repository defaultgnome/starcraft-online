//! The Discord OAuth calls: where to send the browser, and who a returned code belongs to.

const std = @import("std");
const Config = @import("../config.zig").Config;
const Allocator = std.mem.Allocator;

const authorize_url = "https://discord.com/oauth2/authorize";
const token_url = "https://discord.com/api/oauth2/token";
const user_url = "https://discord.com/api/users/@me";
/// Soft limit, bytes: a longer answer from Discord fails the sign-in.
const answer_len_max = 16 * 1024;
/// Soft limits, bytes: what we take from the browser and from Discord.
const code_len_max = 512;
const id_len_max = 32;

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
// ponytail: std's client has no timeout, so a hung Discord holds a request thread; add one if
// it ever happens.
pub fn identify(
    arena: Allocator,
    io: std.Io,
    config: Config.Discord,
    redirect_uri: []const u8,
    code: []const u8,
) !Identity {
    if (code.len > code_len_max) return error.DiscordRefused;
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
