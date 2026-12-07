//! The in-memory limiter for sign-in attempts. Owned by task S2.

const std = @import("std");

pub const RateLimiter = struct {
    io: std.Io,

    pub fn init(io: std.Io) RateLimiter {
        return .{ .io = io };
    }

    pub fn deinit(limiter: *RateLimiter) void {
        limiter.* = undefined;
    }
};
