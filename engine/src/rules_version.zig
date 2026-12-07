//! One date-based version covers engine code and data together (ADR-0003). Ordered: a later
//! field is a later version.

const std = @import("std");

pub const RulesVersion = enum(u16) {
    v2026_12,

    pub const current: RulesVersion = .v2026_12;
    pub const oldest_supported: RulesVersion = .v2026_12;

    /// The release label, as used in `data-<label>.json` and git tags.
    pub fn label(version: RulesVersion) []const u8 {
        return switch (version) {
            .v2026_12 => "2026.12.0",
        };
    }
};

comptime {
    std.debug.assert(@backingInt(RulesVersion.oldest_supported) <=
        @backingInt(RulesVersion.current));
}

test "label" {
    try std.testing.expectEqualStrings("2026.12.0", RulesVersion.current.label());
}
