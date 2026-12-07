//! Password hashing: argon2id, stored as a PHC string.

const std = @import("std");
const argon2 = std.crypto.pwhash.argon2;
const Allocator = std.mem.Allocator;

/// OWASP's minimum: 19 MiB, two passes, one lane.
const params: argon2.Params = .{ .t = 2, .m = 19456, .p = 1 };
/// Hard limit, bytes: a PHC string with these parameters is under 100.
const phc_len_max = 128;

pub fn hash(arena: Allocator, io: std.Io, password: []const u8) ![]const u8 {
    var buffer: [phc_len_max]u8 = undefined;
    const options: argon2.HashOptions = .{ .allocator = arena, .params = params };
    return arena.dupe(u8, try argon2.strHash(password, options, &buffer, io));
}

pub fn verify(arena: Allocator, io: std.Io, phc: []const u8, password: []const u8) !bool {
    argon2.strVerify(phc, password, .{ .allocator = arena }, io) catch |err| switch (err) {
        error.PasswordVerificationFailed => return false,
        else => return err,
    };
    return true;
}

test "a hash verifies only its own password" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const phc = try hash(arena.allocator(), std.testing.io, "hunter22");
    try std.testing.expect(std.mem.startsWith(u8, phc, "$argon2id$v=19$m=19456,t=2,p=1$"));
    try std.testing.expect(try verify(arena.allocator(), std.testing.io, phc, "hunter22"));
    try std.testing.expect(!try verify(arena.allocator(), std.testing.io, phc, "hunter23"));
}
