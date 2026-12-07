//! The open sockets, as the rest of the server holds them.

const std = @import("std");
const http = @import("../http.zig");
const registry = @import("registry.zig");

const Notifier = @This();

/// Hard cap on open sockets: one more is closed.
const sockets_max = 1024;
/// Hard cap on open sockets per user (tabs and devices): one more is closed.
const sockets_per_user_max = 8;

sockets: registry.Registry(http.Socket, sockets_max, sockets_per_user_max),

pub fn init(io: std.Io) Notifier {
    return .{ .sockets = .{ .io = io } };
}

pub fn deinit(notifier: *Notifier) void {
    notifier.* = undefined;
}

test {
    _ = registry;
}
