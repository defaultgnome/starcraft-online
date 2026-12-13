//! A Room entry: a log row the room writes itself, with no `user_id`. Stored with each game, so
//! append-only.

const std = @import("std");
const engine = @import("engine");

pub const RoomEntry = union(enum) {
    /// This player's clock ran out: they lost on time.
    flag: Seat,
    /// This player agrees to play on untimed.
    play_on: Seat,
    /// The server stopped: no time is charged until `clock_resume`.
    clock_pause,
    clock_resume,
    /// This player agrees to save the game: one is enough for a casual game, a ranked game
    /// takes both.
    save: Seat,
    /// This player takes back their offer to save.
    save_withdraw: Seat,
    /// This player has seen the scoring: with both, the next Round goes on.
    review_ok: Seat,
    /// The score review's time ran out.
    review_end,

    pub const Seat = struct { player: engine.PlayerId };
};

test "each entry round-trips through its JSON" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const cases = [_]struct { entry: RoomEntry, text: []const u8 }{
        .{ .entry = .{ .flag = .{ .player = 1 } }, .text = "{\"flag\":{\"player\":1}}" },
        .{ .entry = .{ .play_on = .{ .player = 0 } }, .text = "{\"play_on\":{\"player\":0}}" },
        .{ .entry = .clock_pause, .text = "{\"clock_pause\":{}}" },
        .{ .entry = .clock_resume, .text = "{\"clock_resume\":{}}" },
        .{ .entry = .{ .save = .{ .player = 1 } }, .text = "{\"save\":{\"player\":1}}" },
        .{
            .entry = .{ .save_withdraw = .{ .player = 0 } },
            .text = "{\"save_withdraw\":{\"player\":0}}",
        },
        .{ .entry = .{ .review_ok = .{ .player = 0 } }, .text = "{\"review_ok\":{\"player\":0}}" },
        .{ .entry = .review_end, .text = "{\"review_end\":{}}" },
    };
    for (cases) |case| {
        const text = try std.json.Stringify.valueAlloc(arena.allocator(), case.entry, .{});
        try std.testing.expectEqualStrings(case.text, text);
        const back = try std.json.parseFromSliceLeaky(RoomEntry, arena.allocator(), text, .{});
        try std.testing.expectEqualDeep(case.entry, back);
    }
}
