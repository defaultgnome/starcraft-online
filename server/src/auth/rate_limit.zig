//! The in-memory limiter for sign-in attempts and game exports: a fixed window per key (a client
//! address, or a login name). Some kinds have their own higher cap. A restart forgets it. IPv6
//! addresses count by /64.

const std = @import("std");
const log = std.log.scoped(.rate_limit);

/// Soft limit, attempts per key per window.
const attempts_max = 10;
/// Soft limit, failed sign-ins per account name per window, from all addresses together. Higher
/// than an address's, so it stops spread-out guessing without a stranger being able to hold the
/// owner out past one window.
const name_attempts_max = 50;
/// Soft limit, game exports per address per window: each one holds the store lock while it reads
/// a whole command log.
const export_attempts_max = 30;
const window_s = 15 * 60;
/// Soft limit, keys: a new key beyond it evicts the oldest window.
const entries_max = 4096;

pub const refusal = "Too many attempts. Try again in a few minutes.";

/// What a key names, so one kind cannot spend another's attempts. `login`, `register`,
/// `guest` and `game_export` are client addresses; `login_name` is an account name; `password` is
/// a user id
/// or an email.
pub const Kind = enum { address, login, login_name, register, password, game_export, guest };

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
        if (entry.attempts >= capOf(kind)) return false;
        entry.attempts += 1;
        return true;
    }

    /// Whether the key has used up its window, without counting an attempt or taking a slot.
    pub fn spent(limiter: *RateLimiter, kind: Kind, name: []const u8, now_s: u32) bool {
        const key = hashKey(kind, name);
        limiter.mutex.lockUncancelable(limiter.io);
        defer limiter.mutex.unlock(limiter.io);
        for (&limiter.entries) |*entry| {
            if (entry.attempts == 0 or entry.key != key) continue;
            return now_s -| entry.started_s < window_s and entry.attempts >= capOf(kind);
        }
        return false;
    }

    /// Gives back one attempt `allow` counted at `reserved_s`, for a try that turned out well.
    /// Never goes below zero, and does nothing if the key has no live entry or its window began
    /// after the attempt was counted (the attempt's own window is gone). An entry left with no
    /// attempt is freed: `slot` would never find it again, and it must not outlive older keys.
    pub fn refund(limiter: *RateLimiter, kind: Kind, name: []const u8, reserved_s: u32) void {
        const key = hashKey(kind, name);
        limiter.mutex.lockUncancelable(limiter.io);
        defer limiter.mutex.unlock(limiter.io);
        for (&limiter.entries) |*entry| {
            if (entry.attempts == 0 or entry.key != key) continue;
            if (entry.started_s > reserved_s) return;
            entry.attempts -= 1;
            if (entry.attempts == 0) entry.* = .{};
            return;
        }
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

fn capOf(kind: Kind) u8 {
    return switch (kind) {
        .login_name => name_attempts_max,
        .game_export => export_attempts_max,
        .address, .login, .register, .password, .guest => attempts_max,
    };
}

fn fresh(key: u64, now_s: u32) Entry {
    return .{ .key = key, .started_s = now_s, .attempts = 0 };
}

fn hashKey(kind: Kind, name: []const u8) u64 {
    var hasher = std.hash.Wyhash.init(@backingInt(kind));
    var buffer: [address_text_max]u8 = undefined;
    const keyed = if (kind == .login_name) name else prefix64(&buffer, name) orelse name;
    for (keyed) |char| hasher.update(&.{std.ascii.toLower(char)});
    return hasher.final();
}

const address_text_max = 48;

/// An IPv6 address as its /64 ("a:b:c:d"): one customer holds a whole /64, so it is one key.
/// Null for anything that is not a plain IPv6 address, which is then used as it is.
fn prefix64(buffer: []u8, address: []const u8) ?[]const u8 {
    const bare = std.mem.trim(u8, address, "[]");
    // "::ffff:1.2.3.4" is the client's IPv4 address.
    const mapped_prefix = "::ffff:";
    if (std.ascii.startsWithIgnoreCase(bare, mapped_prefix)) {
        const rest = bare[mapped_prefix.len..];
        if (std.mem.findScalar(u8, rest, '.') != null) return rest;
    }
    if (std.mem.findScalar(u8, bare, ':') == null or std.mem.findScalar(u8, bare, '.') != null) {
        return null;
    }
    var groups: [8]u16 = @splat(0);
    var count: usize = 0;
    var tail_at: ?usize = null;
    var parts = std.mem.splitScalar(u8, bare, ':');
    var tail: [8]u16 = undefined;
    var tail_count: usize = 0;
    var empty_run = false;
    while (parts.next()) |part| {
        if (part.len == 0) {
            // "::" gives one or two empty parts in a row; the groups after it go to the tail.
            if (!empty_run) tail_at = count;
            empty_run = true;
            continue;
        }
        empty_run = false;
        const group = std.fmt.parseInt(u16, part, 16) catch return null;
        if (tail_at != null) {
            if (tail_count == tail.len) return null;
            tail[tail_count] = group;
            tail_count += 1;
        } else {
            if (count == groups.len) return null;
            groups[count] = group;
            count += 1;
        }
    }
    if (tail_at == null and count != groups.len) return null;
    if (count + tail_count > groups.len) return null;
    for (tail[0..tail_count], 0..) |group, index| groups[groups.len - tail_count + index] = group;
    if (mappedIpv4(&groups)) |v4| {
        return std.fmt.bufPrint(buffer, "{d}.{d}.{d}.{d}", .{ v4[0], v4[1], v4[2], v4[3] }) catch
            null;
    }
    return std.fmt.bufPrint(buffer, "{x}:{x}:{x}:{x}", .{
        groups[0], groups[1], groups[2], groups[3],
    }) catch null;
}

/// "::ffff:a.b.c.d" in hex groups: a client on IPv4, whatever the text form.
fn mappedIpv4(groups: *const [8]u16) ?[4]u8 {
    for (groups[0..5]) |group| if (group != 0) return null;
    if (groups[5] != 0xffff) return null;
    const high: [2]u8 = @bitCast(std.mem.nativeToBig(u16, groups[6]));
    const low: [2]u8 = @bitCast(std.mem.nativeToBig(u16, groups[7]));
    return high ++ low;
}

test "an IPv6 address counts by its /64" {
    var buffer: [address_text_max]u8 = undefined;
    const expect = std.testing.expectEqualStrings;
    try expect("2001:db8:1:2", prefix64(&buffer, "2001:db8:1:2:aaaa:bbbb:cccc:dddd").?);
    try expect("2001:db8:0:0", prefix64(&buffer, "[2001:db8::5]").?);
    try expect("0:0:0:0", prefix64(&buffer, "::1").?);
    try std.testing.expectEqual(null, prefix64(&buffer, "1.2.3.4"));
    try std.testing.expectEqual(null, prefix64(&buffer, "not an address"));
    const same_a = hashKey(.login, "2001:db8:1:2::1");
    try std.testing.expectEqual(same_a, hashKey(.login, "2001:db8:1:2::9"));
    try std.testing.expect(same_a != hashKey(.login, "2001:db8:1:3::1"));
}

test "an IPv4-mapped IPv6 address counts as its IPv4 address, not as one /64" {
    // std prints these dotted, but a proxy may write the hex form.
    const first = hashKey(.login, "::ffff:102:304");
    try std.testing.expect(first != hashKey(.login, "::ffff:506:708"));
    try std.testing.expectEqual(hashKey(.login, "1.2.3.4"), first);
    try std.testing.expectEqual(hashKey(.login, "::ffff:1.2.3.4"), hashKey(.login, "1.2.3.4"));
    try std.testing.expect(hashKey(.login, "::ffff:1.2.3.4") != hashKey(.login, "::ffff:5.6.7.8"));
}

test "a key gets ten attempts per window" {
    var limiter = RateLimiter.init(std.testing.io);
    for (0..attempts_max) |_| try std.testing.expect(limiter.allow(.login, "Mira", 100));
    try std.testing.expect(!limiter.allow(.login, "mira", 100 + window_s - 1));
    try std.testing.expect(limiter.allow(.address, "mira", 100));
    try std.testing.expect(limiter.allow(.login, "mira", 100 + window_s));
}

test "a full window blocks until it ends, per key and kind" {
    var limiter = RateLimiter.init(std.testing.io);
    for (0..attempts_max) |_| try std.testing.expect(limiter.allow(.login, "1.2.3.4", 5));
    try std.testing.expect(!limiter.allow(.login, "1.2.3.4", 5));
    try std.testing.expect(limiter.allow(.login, "5.6.7.8", 5));
    try std.testing.expect(limiter.allow(.register, "1.2.3.4", 5));
    try std.testing.expect(limiter.allow(.login, "1.2.3.4", 5 + window_s));
}

test "an account name has its own higher cap that a window ends" {
    var limiter = RateLimiter.init(std.testing.io);
    for (0..name_attempts_max - 1) |_| {
        try std.testing.expect(limiter.allow(.login_name, "Mira", 5));
    }
    try std.testing.expect(limiter.allow(.login_name, "mira", 5));
    try std.testing.expect(!limiter.allow(.login_name, "MIRA", 5));
    try std.testing.expect(limiter.allow(.login_name, "other", 5));
    try std.testing.expect(limiter.allow(.login_name, "Mira", 5 + window_s));
}

test "a refund from a window that has rolled is ignored" {
    var limiter = RateLimiter.init(std.testing.io);
    try std.testing.expect(limiter.allow(.login, "1.2.3.4", 5));
    // The window rolls; the new one holds one attempt.
    try std.testing.expect(limiter.allow(.login, "1.2.3.4", 5 + window_s));
    limiter.refund(.login, "1.2.3.4", 5);
    for (0..attempts_max - 1) |_| {
        try std.testing.expect(limiter.allow(.login, "1.2.3.4", 6 + window_s));
    }
    try std.testing.expect(!limiter.allow(.login, "1.2.3.4", 6 + window_s));
}

test "a refunded try frees its slot, so refunds never evict a live window" {
    var limiter = RateLimiter.init(std.testing.io);
    for (0..attempts_max) |_| try std.testing.expect(limiter.allow(.login, "1.2.3.4", 1));
    var buffer: [16]u8 = undefined;
    for (0..entries_max + 10) |index| {
        const name = try std.fmt.bufPrint(&buffer, "10.0.{d}.{d}", .{ index / 256, index % 256 });
        try std.testing.expect(limiter.allow(.login, name, 2));
        limiter.refund(.login, name, 2);
    }
    try std.testing.expect(!limiter.allow(.login, "1.2.3.4", 2));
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
