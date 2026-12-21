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
    .{ .path = "terran/faction_cards.zig", .text = @embedFile("terran/faction_cards.zig") },
    .{ .path = "terran/firebat.zig", .text = @embedFile("terran/firebat.zig") },
    .{ .path = "terran/goliath.zig", .text = @embedFile("terran/goliath.zig") },
    .{ .path = "terran/jim_raynor.zig", .text = @embedFile("terran/jim_raynor.zig") },
    .{ .path = "terran/marauder.zig", .text = @embedFile("terran/marauder.zig") },
    .{ .path = "terran/marine.zig", .text = @embedFile("terran/marine.zig") },
    .{ .path = "terran/medic.zig", .text = @embedFile("terran/medic.zig") },
    .{ .path = "terran/nova.zig", .text = @embedFile("terran/nova.zig") },
    .{ .path = "terran/raven.zig", .text = @embedFile("terran/raven.zig") },
    .{ .path = "terran/shared.zig", .text = @embedFile("terran/shared.zig") },
    .{ .path = "terran/siege_tank.zig", .text = @embedFile("terran/siege_tank.zig") },
    .{ .path = "terran/summoned.zig", .text = @embedFile("terran/summoned.zig") },
    .{ .path = "terran/tactical_cards.zig", .text = @embedFile("terran/tactical_cards.zig") },
    .{ .path = "terran/tauren_marine.zig", .text = @embedFile("terran/tauren_marine.zig") },
    .{ .path = "zerg/arrival.zig", .text = @embedFile("zerg/arrival.zig") },
    .{ .path = "zerg/bile_launcher.zig", .text = @embedFile("zerg/bile_launcher.zig") },
    .{ .path = "zerg/creep.zig", .text = @embedFile("zerg/creep.zig") },
    .{ .path = "zerg/defiler.zig", .text = @embedFile("zerg/defiler.zig") },
    .{ .path = "zerg/faction_cards.zig", .text = @embedFile("zerg/faction_cards.zig") },
    .{ .path = "zerg/hydralisk.zig", .text = @embedFile("zerg/hydralisk.zig") },
    .{ .path = "zerg/kerrigan.zig", .text = @embedFile("zerg/kerrigan.zig") },
    .{ .path = "zerg/queen.zig", .text = @embedFile("zerg/queen.zig") },
    .{ .path = "zerg/ravager.zig", .text = @embedFile("zerg/ravager.zig") },
    .{ .path = "zerg/roach.zig", .text = @embedFile("zerg/roach.zig") },
    .{ .path = "zerg/shared.zig", .text = @embedFile("zerg/shared.zig") },
    .{ .path = "zerg/stukov.zig", .text = @embedFile("zerg/stukov.zig") },
    .{ .path = "zerg/summoned.zig", .text = @embedFile("zerg/summoned.zig") },
    .{ .path = "zerg/tactical_cards.zig", .text = @embedFile("zerg/tactical_cards.zig") },
    .{ .path = "zerg/zagara.zig", .text = @embedFile("zerg/zagara.zig") },
    .{ .path = "zerg/zergling.zig", .text = @embedFile("zerg/zergling.zig") },
    .{ .path = "protoss/adept.zig", .text = @embedFile("protoss/adept.zig") },
    .{ .path = "protoss/alarak.zig", .text = @embedFile("protoss/alarak.zig") },
    .{ .path = "protoss/artanis.zig", .text = @embedFile("protoss/artanis.zig") },
    .{ .path = "protoss/faction_cards.zig", .text = @embedFile("protoss/faction_cards.zig") },
    .{ .path = "protoss/high_templar.zig", .text = @embedFile("protoss/high_templar.zig") },
    .{ .path = "protoss/immortal.zig", .text = @embedFile("protoss/immortal.zig") },
    .{ .path = "protoss/reaver.zig", .text = @embedFile("protoss/reaver.zig") },
    .{ .path = "protoss/sentry.zig", .text = @embedFile("protoss/sentry.zig") },
    .{ .path = "protoss/shared.zig", .text = @embedFile("protoss/shared.zig") },
    .{ .path = "protoss/slayer.zig", .text = @embedFile("protoss/slayer.zig") },
    .{ .path = "protoss/stalker.zig", .text = @embedFile("protoss/stalker.zig") },
    .{ .path = "protoss/summoned.zig", .text = @embedFile("protoss/summoned.zig") },
    .{ .path = "protoss/tactical_cards.zig", .text = @embedFile("protoss/tactical_cards.zig") },
    .{ .path = "protoss/tassadar.zig", .text = @embedFile("protoss/tassadar.zig") },
    .{ .path = "protoss/who_acts.zig", .text = @embedFile("protoss/who_acts.zig") },
    .{ .path = "protoss/zealot.zig", .text = @embedFile("protoss/zealot.zig") },
    .{ .path = "protoss/zeratul.zig", .text = @embedFile("protoss/zeratul.zig") },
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
