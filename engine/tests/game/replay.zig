//! Game tests: stored games replayed. A change that alters what a stored command does breaks
//! these, which is the point: games in the database replay under their rules version. Record a
//! new game with `zig build fuzz -Drecord=N`; real games are copied in by hand.
//!
//! Every file under `engine/tests/replays/<rules version>/` is read when the tests run, from the
//! repository root.

const std = @import("std");
const engine = @import("engine");
const replay_log = @import("replay_log.zig");
const Allocator = std.mem.Allocator;

const corpus_path = "engine/tests/replays";
/// Hard limit: stored games of one rules version.
const replay_count_max = 1000;
/// Hard limit: the size of one replay file.
const replay_bytes_max = 4 * 1024 * 1024;

/// A whole game stored under `version_name`: played under that version, to its end.
fn checkStored(arena: Allocator, version_name: []const u8, replay: replay_log.Replay) !void {
    if (!std.mem.eql(u8, @tagName(replay.rules_version), version_name)) {
        return error.ReplayVersionMismatch;
    }
    var failed_at: usize = undefined;
    const last = replay_log.verify(arena, replay, &failed_at) catch |err| {
        std.debug.print("seed {d}, command {d}\n", .{ replay.seed, failed_at });
        return err;
    };
    if (last.stage != .ended) return error.ReplayUnfinished;
}

/// The number of games checked.
fn checkVersion(corpus: std.Io.Dir, version_name: []const u8) !u32 {
    const io = std.testing.io;
    var directory = try corpus.openDir(io, version_name, .{ .iterate = true });
    defer directory.close(io);
    var files = directory.iterate();
    var count: u32 = 0;
    while (try files.next(io)) |file| {
        if (count == replay_count_max) return error.TooManyReplays;
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const limit: std.Io.Limit = .limited(replay_bytes_max);
        const json = try directory.readFileAlloc(io, file.name, arena.allocator(), limit);
        const replay = try replay_log.parse(arena.allocator(), json);
        checkStored(arena.allocator(), version_name, replay) catch |err| {
            std.debug.print("replay {s}/{s}\n", .{ version_name, file.name });
            return err;
        };
        count += 1;
    }
    return count;
}

test "stored games give their events again, rebuild their views and end" {
    const io = std.testing.io;
    var corpus = try std.Io.Dir.cwd().openDir(io, corpus_path, .{ .iterate = true });
    defer corpus.close(io);
    var versions = corpus.iterate();
    var current_count: u32 = 0;
    // Bounded by the rules versions there are: any other name fails to open or to match.
    while (try versions.next(io)) |version| {
        const count = try checkVersion(corpus, version.name);
        if (std.mem.eql(u8, version.name, @tagName(engine.RulesVersion.current))) {
            current_count = count;
        }
    }
    try std.testing.expect(current_count > 0);
}

/// One stored game to spoil.
fn sample(arena: Allocator) !replay_log.Replay {
    const json = @embedFile("../replays/v2026_12/seed_2.json");
    return replay_log.parse(arena, json);
}

test "a stored game whose events are not what its commands give is caught" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var replay = try sample(arena.allocator());
    const events = try arena.allocator().dupe([]const engine.Event, replay.events);
    events[0] = &.{};
    replay.events = events;
    var failed_at: usize = undefined;
    const checked = replay_log.verify(arena.allocator(), replay, &failed_at);
    try std.testing.expectError(error.ReplayDiffers, checked);
}

test "events that do not rebuild the view are caught" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const replay = try sample(arena.allocator());
    const opening = try engine.newGame(
        arena.allocator(),
        replay.setup,
        replay.rules_version,
        replay.seed,
    );
    var state = opening.state;
    var applied = try replay_log.copyOf(arena.allocator(), state.public);
    const first = replay.commands[0];
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    const result = try engine.step(
        arena.allocator(),
        &scratch,
        &state,
        first.player,
        first.command,
    );
    try std.testing.expect(result == .accepted);
    // As if the command had given no events.
    const checked = replay_log.expectRebuilt(arena.allocator(), &applied, &.{}, state.public);
    try std.testing.expectError(error.ReplayDesync, checked);
}

test "a truncated or empty stored game is caught" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var replay = try sample(arena.allocator());
    const version_name = @tagName(replay.rules_version);
    for ([_]usize{ replay.commands.len - 1, 0 }) |kept| {
        replay.commands = replay.commands[0..kept];
        replay.events = replay.events[0..kept];
        const checked = checkStored(arena.allocator(), version_name, replay);
        try std.testing.expectError(error.ReplayUnfinished, checked);
    }
}

test "a stored game in another version's directory is caught" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const replay = try sample(arena.allocator());
    const checked = checkStored(arena.allocator(), "v2000_01", replay);
    try std.testing.expectError(error.ReplayVersionMismatch, checked);
}
