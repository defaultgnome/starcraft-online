//! The in-memory limiter for sign-in attempts: a fixed window per client address and per login
//! name. A restart forgets it.

const std = @import("std");
const log = std.log.scoped(.rate_limit);

/// Soft limit, attempts per key per window.
const attempts_max = 10;
const window_s = 15 * 60;
/// Soft limit, keys: a new key beyond it evicts the oldest window.
const entries_max = 4096;

pub const refusal = "Too many attempts. Try again in a few minutes.";

/// What a key names, so a username cannot spend an address's attempts.
pub const Kind = enum { address, login, register, password };

const Entry = struct { key: u64 = 0, started_s: u32 = 0, attempts: u8 = 0 };

pub const RateLimiter = struct {
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    entries: [entries_max]Entry = @splat(.{}),
    eviction_reported: bool = false,

    pub fn init(io: std.Io) RateLimiter {
        return .{ .io = io };
    }

    pub fn deinit(limiter: *RateLimiter) void {
        limiter.* = undefined;
    }

    /// Counts one attempt; false once the key has used up its window. Case is ignored.
    pub fn allow(limiter: *RateLimiter, kind: Kind, name: []const u8, now_s: u32) bool {
        const key = hashKey(kind, name);
        limiter.mutex.lockUncancelable(limiter.io);
        defer limiter.mutex.unlock(limiter.io);
        const entry = limiter.slot(key, now_s);
        if (entry.attempts >= attempts_max) return false;
        entry.attempts += 1;
        return true;
    }

    /// Whether the key may still try, without counting a try.
    pub fn permits(limiter: *RateLimiter, kind: Kind, name: []const u8, now_s: u32) bool {
        const key = hashKey(kind, name);
        limiter.mutex.lockUncancelable(limiter.io);
        defer limiter.mutex.unlock(limiter.io);
        for (&limiter.entries) |*entry| {
            if (entry.attempts == 0 or entry.key != key) continue;
            return now_s -| entry.started_s >= window_s or entry.attempts < attempts_max;
        }
        return true;
    }

    /// Counts one failed try. Tries that succeed are never recorded, so the owner of an address
    /// is not locked out by their own good sign-ins.
    pub fn recordFailure(limiter: *RateLimiter, kind: Kind, name: []const u8, now_s: u32) void {
        const key = hashKey(kind, name);
        limiter.mutex.lockUncancelable(limiter.io);
        defer limiter.mutex.unlock(limiter.io);
        const entry = limiter.slot(key, now_s);
        entry.attempts +|= 1;
    }

    /// One attempt against the client's address and, unless that one is used up, against `key`.
    pub fn allowFrom(
        limiter: *RateLimiter,
        address: []const u8,
        kind: Kind,
        key: []const u8,
        now_s: u32,
    ) bool {
        return limiter.allow(.address, address, now_s) and limiter.allow(kind, key, now_s);
    }

    /// Keyed on the id: a username can be changed to get a fresh window.
    pub fn allowPasswordChange(limiter: *RateLimiter, user_id: u32, now_s: u32) bool {
        var buffer: [10]u8 = undefined;
        // Ten digits hold any u32.
        const name = std.fmt.bufPrint(&buffer, "{d}", .{user_id}) catch unreachable;
        return limiter.allow(.password, name, now_s);
    }

    /// The key's live entry, or a fresh one in the stalest slot.
    fn slot(limiter: *RateLimiter, key: u64, now_s: u32) *Entry {
        var oldest = &limiter.entries[0];
        for (&limiter.entries) |*entry| {
            if (entry.attempts > 0 and entry.key == key) {
                if (now_s -| entry.started_s >= window_s) entry.* = fresh(key, now_s);
                return entry;
            }
            // Unused slots have `started_s` 0, so they go first.
            if (entry.started_s < oldest.started_s) oldest = entry;
        }
        const live = oldest.attempts > 0 and now_s -| oldest.started_s < window_s;
        if (live and !limiter.eviction_reported) {
            limiter.eviction_reported = true;
            log.warn("table full ({d} keys): evicting the oldest", .{entries_max});
        }
        oldest.* = fresh(key, now_s);
        return oldest;
    }
};

fn fresh(key: u64, now_s: u32) Entry {
    return .{ .key = key, .started_s = now_s, .attempts = 0 };
}

fn hashKey(kind: Kind, name: []const u8) u64 {
    var hasher = std.hash.Wyhash.init(@backingInt(kind));
    for (name) |char| hasher.update(&.{std.ascii.toLower(char)});
    return hasher.final();
}

test "a key gets ten attempts per window" {
    var limiter = RateLimiter.init(std.testing.io);
    for (0..attempts_max) |_| try std.testing.expect(limiter.allow(.login, "Mira", 100));
    try std.testing.expect(!limiter.allow(.login, "mira", 100 + window_s - 1));
    try std.testing.expect(limiter.allow(.address, "mira", 100));
    try std.testing.expect(limiter.allow(.login, "mira", 100 + window_s));
}

test "only failures count, and a full window blocks until it ends" {
    var limiter = RateLimiter.init(std.testing.io);
    for (0..attempts_max * 3) |_| try std.testing.expect(limiter.permits(.login, "1.2.3.4", 5));
    for (0..attempts_max) |_| limiter.recordFailure(.login, "1.2.3.4", 5);
    try std.testing.expect(!limiter.permits(.login, "1.2.3.4", 5));
    try std.testing.expect(limiter.permits(.login, "5.6.7.8", 5));
    try std.testing.expect(limiter.permits(.register, "1.2.3.4", 5));
    try std.testing.expect(limiter.permits(.login, "1.2.3.4", 5 + window_s));
}

test "password changes are counted per user id" {
    var limiter = RateLimiter.init(std.testing.io);
    for (0..attempts_max) |_| try std.testing.expect(limiter.allowPasswordChange(7, 1));
    try std.testing.expect(!limiter.allowPasswordChange(7, 1));
    try std.testing.expect(limiter.allowPasswordChange(8, 1));
}

test "a full table evicts the oldest key" {
    var limiter = RateLimiter.init(std.testing.io);
    for (0..attempts_max) |_| try std.testing.expect(limiter.allow(.login, "first", 1));
    // Quiet: the eviction warning is expected here.
    limiter.eviction_reported = true;
    var buffer: [16]u8 = undefined;
    for (0..entries_max) |index| {
        const name = try std.fmt.bufPrint(&buffer, "user{d}", .{index});
        try std.testing.expect(limiter.allow(.login, name, 2));
    }
    try std.testing.expect(limiter.allow(.login, "first", 3));
}
