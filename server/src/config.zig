//! The server's settings, read once from the environment at startup.

const std = @import("std");
const Environ = std.process.Environ;

pub const Config = struct {
    port: u16,
    database_path: []const u8,
    static_dir: []const u8,
    /// The origin the browser sees: used for links, redirects and the WebSocket Origin check.
    public_url: []const u8,
    cookie_secure: bool,
    /// A developer's machine: emailed links are also written to the log, since no mail leaves.
    dev_mode: bool,
    /// Null turns Discord sign-in off.
    discord: ?Discord,

    pub const Discord = struct { client_id: []const u8, client_secret: []const u8 };
    pub const Error = error{ BadPort, BadPublicUrl, BadCookieSecure, BadDev, BadDiscord };

    /// Strings borrow `environ`.
    pub fn fromEnv(environ: *const Environ.Map) Error!Config {
        const public_url = environ.get("SC_PUBLIC_URL") orelse "http://localhost:5173";
        if (!isOrigin(public_url)) return error.BadPublicUrl;
        return .{
            .port = try parsePort(environ.get("SC_PORT") orelse "8080"),
            .database_path = environ.get("SC_DB") orelse "dev.db",
            .static_dir = environ.get("SC_STATIC_DIR") orelse "web/dist",
            .public_url = public_url,
            .cookie_secure = try parseCookieSecure(environ.get("SC_COOKIE_SECURE"), public_url),
            .dev_mode = try parseFlag(environ.get("SC_DEV"), isLocalhost(public_url), error.BadDev),
            .discord = try parseDiscord(
                environ.get("SC_DISCORD_CLIENT_ID"),
                environ.get("SC_DISCORD_CLIENT_SECRET"),
            ),
        };
    }

    pub fn describe(failure: Error) []const u8 {
        return switch (failure) {
            error.BadPort => "SC_PORT must be a number from 1 to 65535",
            error.BadPublicUrl => "SC_PUBLIC_URL must be like https://host[:port], no path",
            error.BadCookieSecure => "SC_COOKIE_SECURE must be 0 or 1",
            error.BadDev => "SC_DEV must be 0 or 1",
            error.BadDiscord => "set both SC_DISCORD_CLIENT_ID and SC_DISCORD_CLIENT_SECRET",
        };
    }
};

fn parsePort(text: []const u8) Config.Error!u16 {
    const port = std.fmt.parseInt(u16, text, 10) catch return error.BadPort;
    if (port == 0) return error.BadPort;
    return port;
}

/// A browser's `Origin` header has this shape, so the two compare byte for byte.
fn isOrigin(url: []const u8) bool {
    const host = if (std.mem.startsWith(u8, url, "http://"))
        url["http://".len..]
    else if (std.mem.startsWith(u8, url, "https://"))
        url["https://".len..]
    else
        return false;
    return host.len > 0 and std.mem.findScalar(u8, host, '/') == null;
}

fn parseCookieSecure(text: ?[]const u8, public_url: []const u8) Config.Error!bool {
    const value = text orelse return std.mem.startsWith(u8, public_url, "https://");
    if (std.mem.eql(u8, value, "0")) return false;
    if (std.mem.eql(u8, value, "1")) return true;
    return error.BadCookieSecure;
}

/// A dev machine is one the browser reaches over plain http.
fn isLocalhost(public_url: []const u8) bool {
    return std.mem.startsWith(u8, public_url, "http://");
}

fn parseFlag(text: ?[]const u8, default: bool, failure: Config.Error) Config.Error!bool {
    const value = text orelse return default;
    if (std.mem.eql(u8, value, "0")) return false;
    if (std.mem.eql(u8, value, "1")) return true;
    return failure;
}

fn parseDiscord(client_id: ?[]const u8, secret: ?[]const u8) Config.Error!?Config.Discord {
    if (client_id == null and secret == null) return null;
    return .{
        .client_id = client_id orelse return error.BadDiscord,
        .client_secret = secret orelse return error.BadDiscord,
    };
}

test "an empty environment gives the dev defaults" {
    var environ = Environ.Map.init(std.testing.allocator);
    defer environ.deinit();
    const config = try Config.fromEnv(&environ);
    try std.testing.expectEqual(@as(u16, 8080), config.port);
    try std.testing.expectEqualStrings("http://localhost:5173", config.public_url);
    try std.testing.expect(!config.cookie_secure);
    try std.testing.expectEqual(null, config.discord);
}

test "an https public url makes cookies secure unless overridden" {
    var environ = Environ.Map.init(std.testing.allocator);
    defer environ.deinit();
    try environ.put("SC_PUBLIC_URL", "https://play.example");
    try std.testing.expect((try Config.fromEnv(&environ)).cookie_secure);
    try environ.put("SC_COOKIE_SECURE", "0");
    try std.testing.expect(!(try Config.fromEnv(&environ)).cookie_secure);
}

test "dev mode follows the public url unless set" {
    var environ = Environ.Map.init(std.testing.allocator);
    defer environ.deinit();
    try std.testing.expect((try Config.fromEnv(&environ)).dev_mode);
    try environ.put("SC_PUBLIC_URL", "https://play.example");
    try std.testing.expect(!(try Config.fromEnv(&environ)).dev_mode);
    try environ.put("SC_DEV", "1");
    try std.testing.expect((try Config.fromEnv(&environ)).dev_mode);
    try environ.put("SC_DEV", "yes");
    try std.testing.expectError(error.BadDev, Config.fromEnv(&environ));
}

test "bad values are refused" {
    const cases = [_]struct { name: []const u8, value: []const u8, failure: Config.Error }{
        .{ .name = "SC_PORT", .value = "0", .failure = error.BadPort },
        .{ .name = "SC_PORT", .value = "http", .failure = error.BadPort },
        .{ .name = "SC_PUBLIC_URL", .value = "https://a/", .failure = error.BadPublicUrl },
        .{ .name = "SC_PUBLIC_URL", .value = "play.example", .failure = error.BadPublicUrl },
        .{ .name = "SC_COOKIE_SECURE", .value = "yes", .failure = error.BadCookieSecure },
        .{ .name = "SC_DISCORD_CLIENT_ID", .value = "1", .failure = error.BadDiscord },
    };
    for (cases) |case| {
        var environ = Environ.Map.init(std.testing.allocator);
        defer environ.deinit();
        try environ.put(case.name, case.value);
        try std.testing.expectError(case.failure, Config.fromEnv(&environ));
    }
}
