//! The State hash a browser compares to find a desync (ADR-0006): Wyhash, seed 0, of the view's
//! JSON. The server and the browser's wasm write the same view as the same bytes.

const std = @import("std");
const GameView = @import("game_view.zig").GameView;

/// Bytes of JSON gathered before each update of the hash; any size gives the same hash.
const chunk_len = 256;

pub fn hashView(shown: GameView) u64 {
    // Both are read off the server's Resolution stack: a browser applying events lacks them.
    var view = shown;
    view.charge = null;
    view.effect_options = &.{};
    view.choice_options = &.{};
    var buffer: [chunk_len]u8 = undefined;
    var hashing: std.Io.Writer.Hashing(std.hash.Wyhash) = .initHasher(.init(0), &buffer);
    // A hashing writer keeps nothing, so writing to it cannot fail.
    std.json.Stringify.value(view, .{}, &hashing.writer) catch unreachable;
    hashing.writer.flush() catch unreachable;
    return hashing.hasher.final();
}
