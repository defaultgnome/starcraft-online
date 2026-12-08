//! A channel's name as fixed bytes: "lobby", "game:<id>" or "chat:<id>", stored without an
//! allocator so a socket's subscriptions live inside the registry.

const std = @import("std");
const envelope = @import("envelope");

pub const Name = struct {
    bytes: [bytes_max]u8,
    len: u8,

    /// "game:" and "chat:" are the longest prefixes.
    const bytes_max = 5 + envelope.channel_id_len_max;

    /// Trust boundary: the text may come from the wire.
    pub fn init(text: []const u8) error{Invalid}!Name {
        if (!envelope.isChannelValid(text)) return error.Invalid;
        var name: Name = .{ .bytes = undefined, .len = @intCast(text.len) };
        @memcpy(name.bytes[0..text.len], text);
        return name;
    }

    pub fn slice(name: *const Name) []const u8 {
        return name.bytes[0..name.len];
    }

    pub fn eql(a: *const Name, b: *const Name) bool {
        return std.mem.eql(u8, a.slice(), b.slice());
    }
};

test "a name keeps valid channels and refuses the rest" {
    const name = try Name.init("game:42");
    try std.testing.expectEqualStrings("game:42", name.slice());
    const same = try Name.init("game:42");
    try std.testing.expect(name.eql(&same));
    const other = try Name.init("lobby");
    try std.testing.expect(!name.eql(&other));
    try std.testing.expectError(error.Invalid, Name.init("room:1"));
    try std.testing.expectError(error.Invalid, Name.init("game:"));
    const long: [Name.bytes_max]u8 = @splat('x');
    try std.testing.expectError(error.Invalid, Name.init("game:" ++ long));
}
