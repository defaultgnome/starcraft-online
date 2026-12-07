//! Game tests: stored games replayed. A change that alters what a stored command does breaks
//! these, which is the point: games in the database replay under their rules version. Record a
//! new game with `zig build fuzz -Drecord=N`; real games are copied in by hand.

const std = @import("std");
const replay_log = @import("replay_log.zig");

/// Rules version 2026.12: games the fuzzer played.
const corpus = [_][]const u8{
    @embedFile("../replays/v2026_12/seed_6.json"),
    @embedFile("../replays/v2026_12/seed_7.json"),
    @embedFile("../replays/v2026_12/seed_31.json"),
    @embedFile("../replays/v2026_12/seed_39.json"),
};

test "stored games give their events again and rebuild their views" {
    for (corpus) |json| {
        var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
        defer arena.deinit();
        const replay = try replay_log.parse(arena.allocator(), json);
        var failed_at: usize = undefined;
        replay_log.verify(arena.allocator(), replay, &failed_at) catch |err| {
            std.debug.print("seed {d}, command {d}\n", .{ replay.seed, failed_at });
            return err;
        };
    }
}

test "a stored game whose events are not what its commands give is caught" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var replay = try replay_log.parse(arena.allocator(), corpus[0]);
    // The same commands with other dice.
    replay.seed +%= 1;
    var failed_at: usize = undefined;
    const checked = replay_log.verify(arena.allocator(), replay, &failed_at);
    try std.testing.expect(std.meta.isError(checked));
}
