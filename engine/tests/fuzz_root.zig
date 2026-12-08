//! Random and stored games, a test binary of their own so that they can run in ReleaseSafe.

test {
    _ = @import("game/fuzz.zig");
    _ = @import("game/memory.zig");
    _ = @import("game/replay.zig");
}
