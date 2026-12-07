//! Why the engine refused a command. Each has one human message for the player.

const std = @import("std");

pub const Rejection = enum {
    no_decision_pending,
    not_your_decision,
    not_implemented,

    pub fn message(rejection: Rejection) []const u8 {
        return switch (rejection) {
            .no_decision_pending => "Nothing is waiting for a decision right now.",
            .not_your_decision => "It is the other player's turn to decide.",
            .not_implemented => "That command is not supported yet.",
        };
    }
};

test "every rejection has a message" {
    inline for (@typeInfo(Rejection).@"enum".field_names) |name| {
        try std.testing.expect(@field(Rejection, name).message().len > 0);
    }
}
