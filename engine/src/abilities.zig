//! Ability behaviour is code (ADR-0001). Each `AbilityId` is implemented by the declaration of
//! the same name in a faction file; a missing one is a compile error.

const std = @import("std");
const data = @import("data");
const terran = @import("abilities/terran.zig");

/// Rules 2.7 ability types.
pub const Ability = struct {
    kind: Kind,
    resolve: *const fn () void,

    pub const Kind = enum { active, passive, reaction };
};

pub fn ability(id: data.AbilityId) Ability {
    return switch (id) {
        inline else => |tag| @field(terran, @tagName(tag)),
    };
}

comptime {
    for (@typeInfo(data.AbilityId).@"enum".field_names) |name| {
        if (!@hasDecl(terran, name)) @compileError("ability has no implementation: " ++ name);
    }
}

test "ability" {
    try std.testing.expectEqual(Ability.Kind.reaction, ability(.concussive_shells).kind);
}
