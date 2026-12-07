//! Outgoing email.

const std = @import("std");
const log = std.log.scoped(.email);

// ponytail: log only (the playtest reads links from the server log); a Resend call when the VM
// ships.
pub fn sendEmail(to: []const u8, subject: []const u8, link: []const u8) void {
    log.info("email to={s} subject={s} link={s}", .{ to, subject, link });
}
