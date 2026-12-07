//! Password hashing: argon2id, stored as a PHC string.

const std = @import("std");
const argon2 = std.crypto.pwhash.argon2;
const Allocator = std.mem.Allocator;
const log = std.log.scoped(.password);

/// OWASP's minimum: 19 MiB, two passes, one lane.
const params: argon2.Params = .{ .t = 2, .m = 19456, .p = 1 };
/// Hard limit, bytes: a PHC string with these parameters is under 100.
const phc_len_max = 128;
/// Soft limit: hashes running at once, to bound memory and CPU; the rest wait their turn.
const concurrent_max = 4;

var permits: std.Io.Semaphore = .{ .permits = concurrent_max };
/// Hashes running or waiting.
var callers: std.atomic.Value(u32) = .init(0);
var limit_reported: std.atomic.Value(bool) = .init(false);

pub fn hash(arena: Allocator, io: std.Io, password: []const u8) ![]const u8 {
    var buffer: [phc_len_max]u8 = undefined;
    const options: argon2.HashOptions = .{ .allocator = arena, .params = params };
    acquire(io);
    defer release(io);
    return arena.dupe(u8, try argon2.strHash(password, options, &buffer, io));
}

pub fn verify(arena: Allocator, io: std.Io, phc: []const u8, password: []const u8) !bool {
    acquire(io);
    defer release(io);
    argon2.strVerify(phc, password, .{ .allocator = arena }, io) catch |err| switch (err) {
        error.PasswordVerificationFailed => return false,
        else => return err,
    };
    return true;
}

fn acquire(io: std.Io) void {
    const ahead = callers.fetchAdd(1, .monotonic);
    if (ahead >= concurrent_max and !limit_reported.swap(true, .monotonic)) {
        log.warn("{d} password hashes at once: more wait their turn", .{concurrent_max});
    }
    permits.waitUncancelable(io);
}

fn release(io: std.Io) void {
    permits.post(io);
    _ = callers.fetchSub(1, .monotonic);
}

/// True when a stored hash costs less than a new one would.
pub fn needsRehash(phc: []const u8) bool {
    // "$argon2id$v=19$m=19456,t=2,p=1$salt$hash"
    var parts = std.mem.splitScalar(u8, phc, '$');
    if (parts.first().len != 0) return true;
    if (!std.mem.eql(u8, parts.next() orelse return true, "argon2id")) return true;
    // The version.
    if (parts.next() == null) return true;
    var costs = std.mem.splitScalar(u8, parts.next() orelse return true, ',');
    const memory = costOf(costs.next(), "m=") orelse return true;
    const passes = costOf(costs.next(), "t=") orelse return true;
    return memory < params.m or passes < params.t;
}

fn costOf(text: ?[]const u8, prefix: []const u8) ?u32 {
    const present = text orelse return null;
    if (!std.mem.startsWith(u8, present, prefix)) return null;
    return std.fmt.parseInt(u32, present[prefix.len..], 10) catch null;
}

test "a hash verifies only its own password" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const phc = try hash(arena.allocator(), std.testing.io, "hunter22");
    try std.testing.expect(std.mem.startsWith(u8, phc, "$argon2id$v=19$m=19456,t=2,p=1$"));
    try std.testing.expect(!needsRehash(phc));
    try std.testing.expect(try verify(arena.allocator(), std.testing.io, phc, "hunter22"));
    try std.testing.expect(!try verify(arena.allocator(), std.testing.io, phc, "hunter23"));
}

test "only a weaker hash needs rehashing" {
    try std.testing.expect(needsRehash("$argon2id$v=19$m=4096,t=2,p=1$s$h"));
    try std.testing.expect(needsRehash("$argon2id$v=19$m=19456,t=1,p=1$s$h"));
    try std.testing.expect(needsRehash("$argon2i$v=19$m=19456,t=2,p=1$s$h"));
    try std.testing.expect(!needsRehash("$argon2id$v=19$m=65536,t=3,p=1$s$h"));
}

fn acquireThenFlag(io: std.Io, entered: *std.atomic.Value(bool)) void {
    acquire(io);
    entered.store(true, .release);
    release(io);
}

test "one hash over the limit waits for a turn and is reported" {
    // The warning is expected.
    std.testing.log_level = .err;
    defer std.testing.log_level = .warn;
    const io = std.testing.io;
    for (0..concurrent_max) |_| acquire(io);
    var entered: std.atomic.Value(bool) = .init(false);
    const thread = try std.Thread.spawn(.{}, acquireThenFlag, .{ io, &entered });
    while (callers.load(.monotonic) <= concurrent_max) std.atomic.spinLoopHint();
    try std.testing.expect(!entered.load(.acquire));
    release(io);
    thread.join();
    try std.testing.expect(entered.load(.acquire));
    try std.testing.expect(limit_reported.load(.monotonic));
    for (1..concurrent_max) |_| release(io);
}
