//! A command that cannot get memory fails with `OutOfMemory` and leaves the State as it was.
//! White-box: it steps with a scratch of its own and compares the State byte for byte.

const std = @import("std");
const engine = @import("root.zig");
const game = @import("game.zig");
const GameScenario = @import("GameScenario.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// A one-Model Marine Unit on the battlefield.
fn marine(scenario: *GameScenario, owner: engine.PlayerId, x: i32, y: i32) !engine.UnitId {
    const id = try scenario.unit(owner, .marine, 1, &.{});
    try scenario.place(id, &.{.{ .x = x, .y = y }});
    return id;
}

fn begin(scenario: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    try scenario.phase(1, phase);
    try scenario.decide(.{ .activation = .{ .player = player } });
}

/// Steps `command` with a scratch that fails at its first, second, ... allocation, until the
/// command has what it needs: every failure is `OutOfMemory` and leaves the State as it was.
fn failsThenAccepted(
    scenario: *GameScenario,
    player: engine.PlayerId,
    command: engine.Command,
) !void {
    const before = scenario.state;
    var failed: u32 = 0;
    for (0..64) |fail_index| {
        var failing: std.testing.FailingAllocator = .init(
            std.testing.allocator,
            .{ .fail_index = fail_index },
        );
        var scratch: std.heap.ArenaAllocator = .init(failing.allocator());
        defer scratch.deinit();
        const arena = scenario.arena.allocator();
        const result = game.step(arena, &scratch, &scenario.state, player, command) catch |err| {
            try expectEqual(error.OutOfMemory, err);
            try std.testing.expectEqualSlices(
                u8,
                std.mem.asBytes(&before),
                std.mem.asBytes(&scenario.state),
            );
            failed += 1;
            continue;
        };
        try expect(result == .accepted);
        break;
    } else return error.NeverAccepted;
    try expect(failed > 0);
}

test "a command that cannot get memory for its Boards fails and leaves the State as it was" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    _ = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 0);
    const go: engine.Command = .{ .move = .{ .unit = mover, .to = .{ .x = 900, .y = 500 } } };
    try failsThenAccepted(&scenario, 0, go);
}

test "a ranged attack that cannot get memory fails and leaves the State as it was" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const shooter = try marine(&scenario, 0, 1000, 1000);
    const target = try marine(&scenario, 1, 1500, 1000);
    try begin(&scenario, .assault, 0);
    const fire: engine.Command = .{ .ranged_attack = .{
        .unit = shooter,
        .weapon = 0,
        .target = target,
    } };
    try failsThenAccepted(&scenario, 0, fire);
}

test "a charge that cannot get memory fails and leaves the State as it was" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const roaches = try scenario.unit(0, .roach, 2, &.{});
    const marauders = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(roaches, &.{ .{ .x = 1000, .y = 1000 }, .{ .x = 860, .y = 1000 } });
    try scenario.place(marauders, &.{.{ .x = 1000 + 126 + 750, .y = 1000 }});
    try scenario.forceDice(&.{3});
    try begin(&scenario, .assault, 0);
    const charge: engine.Command = .{ .declare_charge = .{
        .unit = roaches,
        .targets = &.{marauders},
    } };
    try failsThenAccepted(&scenario, 0, charge);
}
