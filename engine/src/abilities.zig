//! Ability behaviour is code (ADR-0001). Each `AbilityId` is implemented by the declaration of
//! the same name in exactly one file: `common.zig` when cards of several Factions name it, else
//! its Faction's file. A missing or doubled one is a compile error.

const std = @import("std");
const data = @import("data");

const ability_files = .{
    @import("abilities/common.zig"),
    @import("abilities/terran.zig"),
    @import("abilities/zerg.zig"),
    @import("abilities/protoss.zig"),
};

/// Rules 2.7 ability types.
pub const Ability = struct {
    kind: Kind,
    resolve: *const fn () void,

    pub const Kind = enum { active, passive, reaction };
};

pub fn ability(id: data.AbilityId) Ability {
    return switch (id) {
        inline else => |tag| implementation(@tagName(tag)),
    };
}

fn implementation(comptime name: []const u8) Ability {
    inline for (ability_files) |file| {
        if (@hasDecl(file, name)) return @field(file, name);
    }
    unreachable;
}

comptime {
    @setEvalBranchQuota(100_000);
    for (@typeInfo(data.AbilityId).@"enum".field_names) |name| {
        var found: u8 = 0;
        for (ability_files) |file| {
            if (@hasDecl(file, name)) found += 1;
        }
        if (found == 0) @compileError("ability has no implementation: " ++ name);
        if (found > 1) @compileError("ability implemented in more than one file: " ++ name);
    }
}

test "ability" {
    try std.testing.expectEqual(Ability.Kind.reaction, ability(.concussive_shells).kind);
    try std.testing.expectEqual(Ability.Kind.passive, ability(.devastating_charge).kind);
}
