//! `zig build fuzz`: random games for as long as asked, or one seed alone.
//!
//! Arguments: `seconds N` plays seeds in turn for N seconds, `seed N` plays one game,
//! `record N` writes that game as a replay file to stdout.

const std = @import("std");
const engine = @import("engine");
const fuzz = @import("game/fuzz.zig");
const replay_log = @import("game/replay_log.zig");

/// So that a panic or assert names the game to play again.
pub const panic = std.debug.FullPanic(panicNamingSeed);

fn panicNamingSeed(message: []const u8, first_trace_address: ?usize) noreturn {
    if (fuzz.seed_playing) |seed| std.debug.print("panic while playing seed {d}\n", .{seed});
    std.debug.defaultPanic(message, first_trace_address);
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len != 3) return error.ExpectedModeAndNumber;
    const mode = std.meta.stringToEnum(enum { seconds, seed, record }, arguments[1]) orelse
        return error.UnknownMode;
    const number = try std.fmt.parseInt(u64, arguments[2], 10);
    switch (mode) {
        .seconds => try playFor(init.io, init.gpa, number),
        .seed => report(number, (try fuzz.playRecorded(arena, init.gpa, number)).outcome),
        .record => try writeReplay(init.io, arena, init.gpa, number),
    }
}

/// How often each command was accepted and each event emitted, to show what the games reached.
const Coverage = struct {
    commands: std.EnumArray(std.meta.Tag(engine.Command), u64) = .initFill(0),
    events: std.EnumArray(std.meta.Tag(engine.Event), u64) = .initFill(0),

    fn add(coverage: *Coverage, replay: replay_log.Replay) void {
        for (replay.commands) |sent| coverage.commands.getPtr(sent.command).* += 1;
        for (replay.events) |events| {
            for (events) |event| coverage.events.getPtr(event).* += 1;
        }
    }

    fn print(coverage: *Coverage) void {
        var commands = coverage.commands.iterator();
        while (commands.next()) |entry| {
            std.debug.print("command {t}: {d}\n", .{ entry.key, entry.value.* });
        }
        var events = coverage.events.iterator();
        while (events.next()) |entry| {
            std.debug.print("event {t}: {d}\n", .{ entry.key, entry.value.* });
        }
    }
};

fn playFor(io: std.Io, gpa: std.mem.Allocator, seconds: u64) !void {
    const started = std.Io.Clock.awake.now(io);
    var coverage: Coverage = .{};
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var seed: u64 = 0;
    while (true) : (seed += 1) {
        const spent = started.durationTo(std.Io.Clock.awake.now(io));
        if (spent.toSeconds() >= seconds) break;
        _ = arena.reset(.retain_capacity);
        const played = try fuzz.playRecorded(arena.allocator(), gpa, seed);
        coverage.add(played.replay);
        if (!played.outcome.ended) report(seed, played.outcome);
    }
    coverage.print();
    std.debug.print("{d} games played\n", .{seed});
}

fn report(seed: u64, outcome: fuzz.Outcome) void {
    std.debug.print("seed {d}: {s} in round {d} after {d} commands\n", .{
        seed,
        if (outcome.ended) "ended" else "still running",
        outcome.round,
        outcome.commands,
    });
}

fn writeReplay(io: std.Io, arena: std.mem.Allocator, gpa: std.mem.Allocator, seed: u64) !void {
    const played = try fuzz.record(arena, gpa, seed);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.Writer.init(.stdout(), io, &buffer);
    try replay_log.write(played.replay, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}
