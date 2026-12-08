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
    .{ .path = "terran/t1.zig", .text = @embedFile("terran/t1.zig") },
    .{ .path = "terran/t2a.zig", .text = @embedFile("terran/t2a.zig") },
    .{ .path = "terran/t2b.zig", .text = @embedFile("terran/t2b.zig") },
    .{ .path = "terran/t3.zig", .text = @embedFile("terran/t3.zig") },
    .{ .path = "terran/t4.zig", .text = @embedFile("terran/t4.zig") },
    .{ .path = "terran/t5.zig", .text = @embedFile("terran/t5.zig") },
    .{ .path = "zerg/z1.zig", .text = @embedFile("zerg/z1.zig") },
    .{ .path = "zerg/z2.zig", .text = @embedFile("zerg/z2.zig") },
    .{ .path = "zerg/z3.zig", .text = @embedFile("zerg/z3.zig") },
    .{ .path = "zerg/z4.zig", .text = @embedFile("zerg/z4.zig") },
    .{ .path = "zerg/z5.zig", .text = @embedFile("zerg/z5.zig") },
    .{ .path = "zerg/z6.zig", .text = @embedFile("zerg/z6.zig") },
    .{ .path = "zerg/z7.zig", .text = @embedFile("zerg/z7.zig") },
    .{ .path = "protoss/p1.zig", .text = @embedFile("protoss/p1.zig") },
    .{ .path = "protoss/p2a.zig", .text = @embedFile("protoss/p2a.zig") },
    .{ .path = "protoss/p2b.zig", .text = @embedFile("protoss/p2b.zig") },
    .{ .path = "protoss/p3.zig", .text = @embedFile("protoss/p3.zig") },
    .{ .path = "protoss/p4.zig", .text = @embedFile("protoss/p4.zig") },
    .{ .path = "protoss/p5.zig", .text = @embedFile("protoss/p5.zig") },
    .{ .path = "protoss/p6.zig", .text = @embedFile("protoss/p6.zig") },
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
