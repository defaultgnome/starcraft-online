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

/// Ability code's only version test (ADR-0003): whether `running` predates the change made in
/// `version`. A compile error once `version` is no longer newer than `oldest_supported`, so
/// retiring a version lists every dead branch.
pub fn before(running: RulesVersion, comptime version: RulesVersion) bool {
    comptime if (@backingInt(version) <= @backingInt(RulesVersion.oldest_supported)) {
        @compileError("rules version retired: " ++ @tagName(version));
    };
    return @backingInt(running) < @backingInt(version);
}

comptime {
    std.debug.assert(@backingInt(RulesVersion.oldest_supported) <=
        @backingInt(RulesVersion.current));
}

// A second version is the first that anything can be older than; until then no call compiles.
test "before holds only for versions older than the change" {
    if (RulesVersion.current != RulesVersion.oldest_supported) {
        const changed = RulesVersion.current;
        try std.testing.expect(before(RulesVersion.oldest_supported, changed));
        try std.testing.expect(!before(changed, changed));
    }
}

test "label" {
    try std.testing.expectEqualStrings("2026.12.0", RulesVersion.current.label());
}

// Reached from here so that the content tests run with the engine's.
test {
    _ = @import("content.zig");
}
