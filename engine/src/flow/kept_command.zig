//! A command kept past its step: its slices are the caller's and live only for the step, so a
//! Resolution that keeps one keeps a copy in the Exec's arena.

const std = @import("std");
const Allocator = std.mem.Allocator;
const command = @import("../command.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const Command = command.Command;

/// The commands of a Unit's Activation (`activation.handleActivationCommand`).
pub fn owned(arena: Allocator, sent: Command) Allocator.Error!Command {
    return switch (sent) {
        .deploy => |path| .{ .deploy = try ownedUnitPath(arena, path) },
        .move => |path| .{ .move = try ownedUnitPath(arena, path) },
        .disengage => |path| .{ .disengage = try ownedUnitPath(arena, path) },
        .run => |path| .{ .run = try ownedUnitPath(arena, path) },
        .ranged_attack => |attack| .{ .ranged_attack = try ownedAttack(arena, attack) },
        .close_combat_attack => |attack| .{
            .close_combat_attack = try ownedAttack(arena, attack),
        },
        .use_ability => |used| .{ .use_ability = try ownedUse(arena, used) },
        .declare_charge => |declared| .{ .declare_charge = .{
            .unit = declared.unit,
            .targets = try arena.dupe(ids.UnitId, declared.targets),
            .leader = declared.leader,
            .nominated = try arena.dupe(ids.ModelIndex, declared.nominated),
        } },
        .hold, .mission_action => sent,
        else => unreachable,
    };
}

fn ownedUnitPath(arena: Allocator, path: Command.UnitPath) Allocator.Error!Command.UnitPath {
    var kept = path;
    kept.waypoints = try arena.dupe(geometry.Point, path.waypoints);
    kept.followers = try arena.dupe(geometry.Point, path.followers);
    return kept;
}

fn ownedLeaderPath(arena: Allocator, path: command.LeaderPath) Allocator.Error!command.LeaderPath {
    var kept = path;
    kept.waypoints = try arena.dupe(geometry.Point, path.waypoints);
    kept.followers = try arena.dupe(geometry.Point, path.followers);
    return kept;
}

fn ownedAttack(arena: Allocator, attack: Command.Attack) Allocator.Error!Command.Attack {
    var kept = attack;
    kept.targets = try arena.dupe(ids.UnitId, attack.targets);
    if (attack.close_ranks) |path| kept.close_ranks = try ownedLeaderPath(arena, path);
    return kept;
}

fn ownedUse(arena: Allocator, used: Command.UseAbility) Allocator.Error!Command.UseAbility {
    var kept = used;
    kept.targets = try arena.dupe(command.Target, used.targets);
    kept.payment = try arena.dupe(@TypeOf(used.payment[0]), used.payment);
    kept.discounts = try arena.dupe(command.Discount, used.discounts);
    if (used.path) |path| kept.path = try ownedLeaderPath(arena, path);
    return kept;
}

test "a kept command no longer shares the sender's slices" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var waypoints = [_]geometry.Point{.{ .x = 100, .y = 200 }};
    const sent: Command = .{ .move = .{
        .unit = 1,
        .to = .{ .x = 0, .y = 0 },
        .waypoints = &waypoints,
    } };
    const kept = try owned(arena.allocator(), sent);
    waypoints[0].x = 0;
    try std.testing.expectEqual(100, kept.move.waypoints[0].x);
}
