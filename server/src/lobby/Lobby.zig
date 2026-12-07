//! The open tables. Owned by task S5.

const std = @import("std");

const Lobby = @This();

io: std.Io,

pub fn init(io: std.Io) Lobby {
    return .{ .io = io };
}

pub fn deinit(lobby: *Lobby) void {
    lobby.* = undefined;
}
