//! The chess clock (ADR-0013): a pure function of the log's timestamps, so a room and its
//! rebuild agree. Whole seconds between rows are charged to the player who was to act; wall time
//! only decides that a clock ran out and what remains.

const std = @import("std");
const assert = std.debug.assert;
const engine = @import("engine");
const PlayerId = engine.PlayerId;

pub const Clock = struct {
    /// Per player; null is an untimed game.
    total_ms: ?u32,
    charged_s: [2]u32 = .{ 0, 0 },
    /// The latest time charged up to.
    last_ts_s: u32,
    /// Whose time runs: the player on top of the decision stack.
    running: ?PlayerId = null,
    paused: bool = false,

    pub fn init(minutes: ?u32, created_at_s: u32) Clock {
        const total_ms: ?u32 = if (minutes) |count| blk: {
            assert(count <= std.math.maxInt(u32) / std.time.ms_per_min);
            break :blk count * std.time.ms_per_min;
        } else null;
        return .{ .total_ms = total_ms, .last_ts_s = created_at_s };
    }

    /// Charges the time up to `ts_s`. A time before the last one charges nothing.
    pub fn advance(clock: *Clock, ts_s: u32) void {
        if (clock.paused or ts_s <= clock.last_ts_s) return;
        if (clock.running) |player| clock.charged_s[player] +|= ts_s - clock.last_ts_s;
        clock.last_ts_s = ts_s;
    }

    /// After a row: who is to act now.
    pub fn run(clock: *Clock, player: ?PlayerId) void {
        clock.running = player;
    }

    pub fn pause(clock: *Clock, ts_s: u32) void {
        clock.advance(ts_s);
        clock.paused = true;
    }

    /// The time since the pause is nobody's.
    pub fn unpause(clock: *Clock, ts_s: u32) void {
        clock.paused = false;
        clock.last_ts_s = ts_s;
    }

    pub fn remainingMs(clock: Clock, seat: PlayerId, now_ms: i64) u32 {
        const total_ms = clock.total_ms orelse return std.math.maxInt(u32);
        var used_ms: i64 = @as(i64, clock.charged_s[seat]) * std.time.ms_per_s;
        if (clock.running == seat and !clock.paused) {
            used_ms += @max(0, now_ms - @as(i64, clock.last_ts_s) * std.time.ms_per_s);
        }
        return @intCast(std.math.clamp(total_ms - used_ms, 0, total_ms));
    }

    /// The second a running player's time ran out, never before the last row.
    pub fn outAtS(clock: Clock, player: PlayerId) u32 {
        const total_s = (clock.total_ms orelse unreachable) / std.time.ms_per_s;
        return clock.last_ts_s +| (total_s -| clock.charged_s[player]);
    }

    /// The running player, once they have no time left.
    pub fn outOfTime(clock: Clock, now_ms: i64) ?PlayerId {
        const player = clock.running orelse return null;
        if (clock.paused or clock.total_ms == null) return null;
        return if (clock.remainingMs(player, now_ms) == 0) player else null;
    }
};

test "time is charged to the player to act, and to nobody when none is" {
    var clock: Clock = .init(1, 100);
    clock.advance(110);
    try std.testing.expectEqual([2]u32{ 0, 0 }, clock.charged_s);
    clock.run(1);
    clock.advance(130);
    clock.run(0);
    clock.advance(135);
    try std.testing.expectEqual([2]u32{ 5, 20 }, clock.charged_s);
    // A clock that went backwards charges nothing.
    clock.advance(120);
    clock.advance(135);
    try std.testing.expectEqual([2]u32{ 5, 20 }, clock.charged_s);
    try std.testing.expectEqual(@as(u32, 40_000), clock.remainingMs(1, 140_000));
    try std.testing.expectEqual(@as(u32, 50_000), clock.remainingMs(0, 140_000));
}

test "a pause charges nobody for the gap" {
    var clock: Clock = .init(1, 0);
    clock.run(0);
    clock.pause(10);
    try std.testing.expectEqual(@as(u32, 50_000), clock.remainingMs(0, 5_000_000));
    try std.testing.expectEqual(null, clock.outOfTime(5_000_000));
    clock.unpause(1000);
    clock.advance(1005);
    try std.testing.expectEqual([2]u32{ 15, 0 }, clock.charged_s);
}

test "a clock runs out at exactly zero and stays there" {
    var clock: Clock = .init(1, 0);
    clock.run(1);
    try std.testing.expectEqual(null, clock.outOfTime(59_999));
    try std.testing.expectEqual(@as(?PlayerId, 1), clock.outOfTime(60_000));
    try std.testing.expectEqual(@as(u32, 0), clock.remainingMs(1, 90_000));
    var untimed: Clock = .init(null, 0);
    untimed.run(1);
    try std.testing.expectEqual(null, untimed.outOfTime(std.math.maxInt(i32)));
}
