//! Sessions: who a cookie token belongs to. Owned by task S2; refuses every token until then.

const std = @import("std");
const api = @import("api");
const Store = @import("../store/Store.zig");

const Auth = @This();

io: std.Io,
store: *Store,

pub fn init(io: std.Io, store: *Store) Auth {
    return .{ .io = io, .store = store };
}

pub fn deinit(auth: *Auth) void {
    auth.* = undefined;
}

pub fn verify(auth: *Auth, token: []const u8, now_s: u32) !?api.UserId {
    _ = .{ auth, token, now_s };
    return null;
}
