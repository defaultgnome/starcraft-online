//! Ability files (`common.zig` and `{terran,zerg,protoss}/*.zig`) are written against `Ctx`,
//! `Reader` and `aim`, never the machinery under them: Zig has no private fields, so this
//! test keeps them off it. ADR-0001.
//!
//! The list below is by path: whoever renames or adds an ability file updates it, and the
//! count check fails until they do.

const std = @import("std");
const abilities = @import("../abilities.zig");

const sources = [_]struct { path: []const u8, text: []const u8 }{
    .{ .path = "common.zig", .text = @embedFile("common.zig") },
    .{ .path = "terran/unit_kits.zig", .text = @embedFile("terran/unit_kits.zig") },
    .{ .path = "terran/reactions.zig", .text = @embedFile("terran/reactions.zig") },
    .{ .path = "terran/attack_boosts.zig", .text = @embedFile("terran/attack_boosts.zig") },
    .{
        .path = "terran/heroes_and_specialists.zig",
        .text = @embedFile("terran/heroes_and_specialists.zig"),
    },
    .{
        .path = "terran/reinforcement_and_transport.zig",
        .text = @embedFile("terran/reinforcement_and_transport.zig"),
    },
    .{ .path = "terran/blocked.zig", .text = @embedFile("terran/blocked.zig") },
    .{ .path = "zerg/unit_kits.zig", .text = @embedFile("zerg/unit_kits.zig") },
    .{ .path = "zerg/carapace_and_claws.zig", .text = @embedFile("zerg/carapace_and_claws.zig") },
    .{ .path = "zerg/creep.zig", .text = @embedFile("zerg/creep.zig") },
    .{ .path = "zerg/ravager_and_defiler.zig", .text = @embedFile("zerg/ravager_and_defiler.zig") },
    .{ .path = "zerg/raptor_and_speed.zig", .text = @embedFile("zerg/raptor_and_speed.zig") },
    .{ .path = "zerg/arrival.zig", .text = @embedFile("zerg/arrival.zig") },
    .{ .path = "zerg/morph_and_summon.zig", .text = @embedFile("zerg/morph_and_summon.zig") },
    .{ .path = "protoss/unit_kits.zig", .text = @embedFile("protoss/unit_kits.zig") },
    .{ .path = "protoss/reactions.zig", .text = @embedFile("protoss/reactions.zig") },
    .{ .path = "protoss/attack_boosts.zig", .text = @embedFile("protoss/attack_boosts.zig") },
    .{ .path = "protoss/shadow_and_khala.zig", .text = @embedFile("protoss/shadow_and_khala.zig") },
    .{ .path = "protoss/psionic_spells.zig", .text = @embedFile("protoss/psionic_spells.zig") },
    .{ .path = "protoss/charge_and_warp.zig", .text = @embedFile("protoss/charge_and_warp.zig") },
    .{
        .path = "protoss/activation_and_warp_in.zig",
        .text = @embedFile("protoss/activation_and_warp_in.zig"),
    },
};

comptime {
    // Every file the registry reads is listed here.
    std.debug.assert(sources.len == abilities.ability_files.len);
}

/// What an ability file may not name: how a command is run, not what an ability does. Whole
/// words, so "Executor's Will" is not `Exec`.
const forbidden = [_][]const u8{
    ".exec", "Exec", "exec.zig", "state.zig", "step.zig", "apply.zig",
};

test "no ability file reaches for Exec, State, step or apply" {
    var found = false;
    for (sources) |source| {
        for (forbidden) |word| {
            if (!named(source.text, word)) continue;
            std.debug.print("{s} names `{s}`: use Ctx, Reader or aim\n", .{ source.path, word });
            found = true;
        }
    }
    try std.testing.expect(!found);
}

/// Whether `word` is in `text` and not part of a longer name.
fn named(text: []const u8, word: []const u8) bool {
    var from: usize = 0;
    while (std.mem.find(u8, text[from..], word)) |offset| {
        const start = from + offset;
        const end = start + word.len;
        from = start + 1;
        // A word that starts with a dot is a field access: whatever stands before it is fine.
        const before_ok = start == 0 or !isName(text[start - 1]) or word[0] == '.';
        // A file name ends in its extension, so what follows it does not matter either.
        const is_file = std.mem.endsWith(u8, word, ".zig");
        const after_ok = end == text.len or !isName(text[end]) or is_file;
        if (before_ok and after_ok) return true;
    }
    return false;
}

fn isName(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}

test "named finds whole words only" {
    try std.testing.expect(named("const Exec = x;", "Exec"));
    try std.testing.expect(named("ctx.exec.view()", ".exec"));
    try std.testing.expect(!named("Executor's Will", "Exec"));
    try std.testing.expect(!named("ctx.executed", ".exec"));
    try std.testing.expect(named("@import(\"../../exec.zig\")", "exec.zig"));
}
