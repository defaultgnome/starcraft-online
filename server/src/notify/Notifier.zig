//! The registry of open sockets. Owned by task S5.

const std = @import("std");

const Notifier = @This();

io: std.Io,

pub fn init(io: std.Io) Notifier {
    return .{ .io = io };
}

pub fn deinit(notifier: *Notifier) void {
    notifier.* = undefined;
}
