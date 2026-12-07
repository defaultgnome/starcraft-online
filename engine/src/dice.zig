//! D6 rolls and what they pass (rules Part 3). The only randomness is the game's PRNG (ADR-0007).

const std = @import("std");
const assert = std.debug.assert;
const ids = @import("ids.zig");
const Event = @import("event.zig").Event;
const DicePurpose = @import("event.zig").DicePurpose;
const Exec = @import("exec.zig").Exec;
const DieFace = Event.DieFace;

/// Hard limit: 64 tied Roll-Offs in a row only happen to a broken PRNG.
const roll_off_attempts_max = 64;

/// Changing how a face comes out of the PRNG breaks stored games.
pub fn rollD6(random: std.Random) DieFace {
    return random.intRangeAtMost(DieFace, 1, 6);
}

/// Rules 3.1: halve, rounding up.
pub fn d3(face: DieFace) u8 {
    assert(face >= 1);
    assert(face <= 6);
    return (@as(u8, face) + 1) / 2;
}

/// Rules 3.6: a 6 always passes and a 1 never does.
pub fn passes(face: DieFace, target_number: u8) bool {
    assert(target_number >= 2);
    assert(target_number <= 6);
    if (face == 1) return false;
    return face == 6 or face >= target_number;
}

/// Rules 3.4: a modified Target Number stays within 2 to 6.
pub fn clampTargetNumber(value: i16) u8 {
    return @intCast(std.math.clamp(value, 2, 6));
}

/// Rules 3.2: both players roll 2D6, the higher total wins, ties are rolled again.
pub fn rollOff(exec: *Exec, purpose: DicePurpose) Exec.Error!ids.PlayerId {
    for (0..roll_off_attempts_max) |_| {
        var totals: [ids.player_count]u8 = @splat(0);
        for (&totals, 0..) |*total, player| {
            const faces = try exec.rollD6(2, @intCast(player), purpose, null);
            for (faces) |face| total.* += face;
        }
        if (totals[0] != totals[1]) return if (totals[0] > totals[1]) 0 else 1;
    }
    unreachable;
}

test "the first 20 faces from seed 42 never change" {
    var prng: std.Random.Xoshiro256 = .init(42);
    var faces: [20]DieFace = undefined;
    for (&faces) |*face| face.* = rollD6(prng.random());
    const golden = [20]DieFace{ 6, 1, 5, 5, 3, 3, 3, 2, 1, 5, 5, 5, 6, 6, 5, 2, 2, 5, 5, 5 };
    try std.testing.expectEqualSlices(DieFace, &golden, &faces);
}

test "d3" {
    const halved = [_]u8{ 1, 1, 2, 2, 3, 3 };
    for (halved, 1..) |expected, face| try std.testing.expectEqual(expected, d3(@intCast(face)));
}

test "a 1 never passes and a 6 always does" {
    try std.testing.expect(!passes(1, 2));
    try std.testing.expect(passes(6, 6));
    try std.testing.expect(passes(4, 4));
    try std.testing.expect(!passes(3, 4));
}

test "clampTargetNumber" {
    try std.testing.expectEqual(@as(u8, 2), clampTargetNumber(-3));
    try std.testing.expectEqual(@as(u8, 4), clampTargetNumber(4));
    try std.testing.expectEqual(@as(u8, 6), clampTargetNumber(9));
}

test "rollOff rolls a tie again" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var state = try @import("game.zig").handBuiltGame(arena.allocator(), .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    }, .current, 42);
    // 6 against 6, then 2 against 11.
    state.forced_dice = &.{ 3, 3, 4, 2, 1, 1, 6, 5 };
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    try std.testing.expectEqual(@as(ids.PlayerId, 1), try rollOff(&exec, .roll_off));
    try std.testing.expectEqual(@as(usize, 4), exec.events.items.len);
    const last = exec.events.items[3].dice_rolled;
    try std.testing.expectEqualSlices(DieFace, &.{ 6, 5 }, last.results);
    try std.testing.expectEqual(@as(?ids.PlayerId, 1), last.player);
}
