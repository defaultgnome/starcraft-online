//! Outgoing email, and the single-use links it carries.

const std = @import("std");
const api = @import("api");
const App = @import("../App.zig");
const Auth = @import("Auth.zig");
const email_tokens = @import("../store/email_tokens.zig");
const log = std.log.scoped(.email);

pub const bad_link = "This link is invalid or has expired.";

// ponytail: log only (the playtest reads links from the server log); a Resend call when the VM
// ships.
pub fn sendEmail(to: []const u8, subject: []const u8, link: []const u8) void {
    log.info("email to={s} subject={s} link={s}", .{ to, subject, link });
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
