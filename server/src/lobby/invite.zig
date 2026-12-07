//! Invite codes, shown as `XXXX-XXXX`.

const std = @import("std");

/// No 0/O or 1/I. 32 characters, so one random byte picks one without bias.
const alphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";

pub const random_len = 8;
pub const Code = [random_len + 1]u8;

pub fn code(random: [random_len]u8) Code {
    var result: Code = undefined;
    result[4] = '-';
    for (random, 0..) |byte, index| {
        result[index + @intFromBool(index >= 4)] = alphabet[byte % alphabet.len];
    }
    return result;
}

test "a code is two groups of four unambiguous characters" {
    try std.testing.expectEqualStrings("2345-6789", &code(.{ 0, 1, 2, 3, 4, 5, 6, 7 }));
    try std.testing.expectEqualStrings("ZZZZ-2222", &code(.{ 31, 63, 95, 255, 32, 64, 96, 0 }));
}
