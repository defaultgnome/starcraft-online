//! Outgoing email, and the single-use links it carries.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Auth = @import("Auth.zig");
const email_tokens = @import("../store/email_tokens.zig");
const log = std.log.scoped(.email);

pub const bad_link = "This link is invalid or has expired.";

/// Nothing is sent yet. In dev mode the link is logged so a developer can follow it; anywhere
/// else a link is a credential and stays out of the log.
pub fn sendEmail(app: *App, to: []const u8, subject: []const u8, link: []const u8) void {
    var buffer: [log_line_max]u8 = undefined;
    log.info("{s}", .{logLine(&buffer, app.config.dev_mode, to, subject, link)});
}

const log_line_max = 512;

fn logLine(
    buffer: []u8,
    dev_mode: bool,
    to: []const u8,
    subject: []const u8,
    link: []const u8,
) []const u8 {
    const shown = if (dev_mode) link else "(hidden)";
    // A line that does not fit is cut, never an error: it is only a log.
    const format = "email to={s} subject={s} link={s}";
    return std.fmt.bufPrint(buffer, format, .{ to, subject, shown }) catch buffer;
}

test "a link is logged in dev mode only" {
    var buffer: [log_line_max]u8 = undefined;
    const link = "http://x/verify?token=secret";
    const dev = logLine(&buffer, true, "a@b.co", "Hi", link);
    try std.testing.expect(std.mem.find(u8, dev, "token=secret") != null);
    const live = logLine(&buffer, false, "a@b.co", "Hi", link);
    try std.testing.expect(std.mem.find(u8, live, "secret") == null);
}

/// A new single-use token, stored hashed, as the link to email.
pub fn issueLink(
    app: *App,
    arena: std.mem.Allocator,
    kind: email_tokens.Kind,
    user_id: api.UserId,
    email: []const u8,
    now_s: u32,
) ![]const u8 {
    const token = try Auth.newToken(app.io);
    const hash = Auth.tokenHash(&token).?;
    const new: email_tokens.NewToken = .{ .user_id = user_id, .kind = kind, .email = email };
    try email_tokens.create(&app.store, &hash, new, now_s);
    const origin = app.config.public_url;
    return std.fmt.allocPrint(arena, "{s}/{t}?token={s}", .{ origin, kind, &token });
}

/// The token a link carries, for tests.
pub fn tokenOf(link: []const u8) []const u8 {
    return link[std.mem.findScalarLast(u8, link, '=').? + 1 ..];
}
