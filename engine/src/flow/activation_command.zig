//! The commands that name a Unit's Action or ability: the ones `step` sends to
//! `activation.handleActivationCommand`, and what each says of its Action. Every table here
//! switches over all of them with no `else`, so a new command compiles only once it has a row.

const std = @import("std");
const Allocator = std.mem.Allocator;
const actions = @import("../action.zig");
const command_file = @import("../command.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const ActionKind = actions.ActionKind;
const Command = command_file.Command;
const Decision = @import("../decision.zig").Decision;
const Stage = Decision.UnitTurn.Stage;

pub const ActivationCommand = union(enum) {
    deploy: Command.UnitPath,
    move: Command.UnitPath,
    disengage: Command.UnitPath,
    hold: Command.UnitOnly,
    run: Command.UnitPath,
    ranged_attack: Command.Attack,
    close_combat_attack: Command.Attack,
    use_ability: Command.UseAbility,
    declare_charge: Command.DeclareCharge,
    mission_action: Command.MissionAction,

    /// The one classifier: null for a command that names no Unit's Action or ability.
    pub fn from(command: Command) ?ActivationCommand {
        return switch (command) {
            inline .deploy,
            .move,
            .disengage,
            .hold,
            .run,
            .ranged_attack,
            .close_combat_attack,
            .use_ability,
            .declare_charge,
            .mission_action,
            => |payload, tag| @unionInit(ActivationCommand, @tagName(tag), payload),
            .charge,
            .close_ranks,
            .pass,
            .react,
            .decline_reaction,
            .choose,
            .draft_pick,
            .timeout,
            .charge_move,
            .end_activation,
            .remove_casualties,
            .concede,
            .ability_input,
            .displace,
            => null,
        };
    }

    pub fn toCommand(self: ActivationCommand) Command {
        return switch (self) {
            inline else => |payload, tag| @unionInit(Command, @tagName(tag), payload),
        };
    }

    pub fn unit(self: ActivationCommand) ids.UnitId {
        return switch (self) {
            inline else => |payload| payload.unit,
        };
    }

    /// Null for an ability, which is not an Action.
    pub fn kind(self: ActivationCommand) ?ActionKind {
        return switch (self) {
            .deploy => .deploy,
            .move => .move,
            .disengage => .disengage,
            .hold => .hold,
            .run => .run,
            .ranged_attack => .ranged_attack,
            .declare_charge => .charge,
            .close_combat_attack => .close_combat_attack,
            .mission_action => |action| if (action.kind == .gather) .gather else .sabotage,
            .use_ability => null,
        };
    }

    /// The stage the Unit Turn reaches once the command is done; `now` is where it stands.
    pub fn stageAfter(self: ActivationCommand, now: Stage) Stage {
        return switch (self) {
            .use_ability => now,
            // Further Batches follow; `finishAction` ends the Action.
            .ranged_attack => .in_action,
            .deploy,
            .move,
            .disengage,
            .hold,
            .run,
            .close_combat_attack,
            .declare_charge,
            .mission_action,
            => .after_action,
        };
    }

    /// A copy whose slices live in `arena`: the sender's live only for the step, so a Resolution
    /// that keeps a command keeps this.
    pub fn owned(self: ActivationCommand, arena: Allocator) Allocator.Error!ActivationCommand {
        return switch (self) {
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
            .hold, .mission_action => self,
        };
    }
};

fn ownedUnitPath(arena: Allocator, path: Command.UnitPath) Allocator.Error!Command.UnitPath {
    var kept = path;
    kept.waypoints = try arena.dupe(geometry.Point, path.waypoints);
    kept.followers = try arena.dupe(geometry.Point, path.followers);
    kept.follower_facings = try arena.dupe(geometry.Facing, path.follower_facings);
    return kept;
}

fn ownedLeaderPath(
    arena: Allocator,
    path: command_file.LeaderPath,
) Allocator.Error!command_file.LeaderPath {
    var kept = path;
    kept.waypoints = try arena.dupe(geometry.Point, path.waypoints);
    kept.followers = try arena.dupe(geometry.Point, path.followers);
    kept.follower_facings = try arena.dupe(geometry.Facing, path.follower_facings);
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
    kept.targets = try arena.dupe(command_file.Target, used.targets);
    kept.payment = try arena.dupe(@TypeOf(used.payment[0]), used.payment);
    kept.discounts = try arena.dupe(command_file.Discount, used.discounts);
    kept.facings = try arena.dupe(geometry.Facing, used.facings);
    if (used.path) |path| kept.path = try ownedLeaderPath(arena, path);
    return kept;
}

test "a kept command no longer shares the sender's slices" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var waypoints = [_]geometry.Point{.{ .x = 100, .y = 200 }};
    const sent: ActivationCommand = .{ .move = .{
        .unit = 1,
        .to = .{ .x = 0, .y = 0 },
        .waypoints = &waypoints,
    } };
    const kept = try sent.owned(arena.allocator());
    waypoints[0].x = 0;
    try std.testing.expectEqual(100, kept.move.waypoints[0].x);
}

test "a kept ability use keeps its token facings, and a facing of 64 does not parse" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var facings = [_]geometry.Facing{ 16, 8 };
    var sent = useStub();
    sent.facings = &facings;
    const kept = try (ActivationCommand{ .use_ability = sent }).owned(arena.allocator());
    facings[0] = 0;
    try std.testing.expectEqualSlices(geometry.Facing, &.{ 16, 8 }, kept.use_ability.facings);
    const head =
        \\{"unit":1,"owner":{"unit":1},"ability":"stimpack","targets":[],"payment":[],
    ;
    const last = std.json.parseFromSlice(Command.UseAbility, arena.allocator(), head ++
        \\"facings":[63]}
    , .{});
    try std.testing.expectEqual(63, (try last).value.facings[0]);
    const past = std.json.parseFromSlice(Command.UseAbility, arena.allocator(), head ++
        \\"facings":[64]}
    , .{});
    try std.testing.expect(std.meta.isError(past));
}

/// One value of every `Command` tag.
fn onePerTag() [@typeInfo(Command).@"union".field_names.len]Command {
    const path: Command.UnitPath = .{ .unit = 1, .to = .{ .x = 0, .y = 0 } };
    const attack: Command.Attack = .{ .unit = 1, .target = 2, .weapon = 0 };
    return .{
        .{ .deploy = path },
        .{ .move = path },
        .{ .disengage = path },
        .{ .hold = .{ .unit = 1 } },
        .{ .run = path },
        .{ .ranged_attack = attack },
        .{ .charge = .{ .unit = 1, .target = 2, .to = .{ .x = 0, .y = 0 } } },
        .{ .close_ranks = .{ .unit = 1 } },
        .{ .close_combat_attack = attack },
        .pass,
        .{ .react = .{ .unit = 1, .ability = .stimpack } },
        .decline_reaction,
        .{ .choose = .{ .option = 0 } },
        .{ .draft_pick = .{ .option = 0 } },
        .timeout,
        .{ .use_ability = useStub() },
        .{ .declare_charge = .{ .unit = 1, .targets = &.{2} } },
        .{ .charge_move = .{ .to = .{ .x = 0, .y = 0 } } },
        .end_activation,
        .{ .remove_casualties = .{ .models = &.{} } },
        .{ .mission_action = .{ .unit = 1, .marker = 0, .kind = .gather } },
        .concede,
        .{ .ability_input = .{} },
        .{ .displace = .{ .to = .{ .x = 0, .y = 0 } } },
    };
}

fn useStub() Command.UseAbility {
    return .{
        .unit = 1,
        .owner = .{ .unit = 1 },
        .ability = .stimpack,
        .targets = &.{},
        .payment = &.{},
    };
}

test "only the commands that name a Unit's Action or ability classify, and round-trip" {
    var activation_count: usize = 0;
    for (onePerTag()) |sent| {
        const classified = ActivationCommand.from(sent) orelse continue;
        activation_count += 1;
        const tag = std.meta.activeTag(sent);
        try std.testing.expectEqual(tag, std.meta.activeTag(classified.toCommand()));
    }
    const expected = @typeInfo(ActivationCommand).@"union".field_names.len;
    try std.testing.expectEqual(expected, activation_count);
}

test "an Action's kind and the stage it leaves the Unit Turn at" {
    const path: Command.UnitPath = .{ .unit = 3, .to = .{ .x = 0, .y = 0 } };
    const attack: Command.Attack = .{ .unit = 3, .target = 4, .weapon = 0 };
    const mission = struct {
        fn of(kind: @FieldType(Command.MissionAction, "kind")) ActivationCommand {
            return .{ .mission_action = .{ .unit = 3, .marker = 0, .kind = kind } };
        }
    }.of;
    try std.testing.expectEqual(3, (ActivationCommand{ .move = path }).unit());
    const batch: ActivationCommand = .{ .ranged_attack = attack };
    const step_on: ActivationCommand = .{ .move = path };
    try std.testing.expectEqual(.in_action, batch.stageAfter(.before_action));
    try std.testing.expectEqual(.after_action, step_on.stageAfter(.before_action));
    const ability: ActivationCommand = .{ .use_ability = useStub() };
    try std.testing.expectEqual(.in_action, ability.stageAfter(.in_action));
    try std.testing.expectEqual(null, ability.kind());
    try std.testing.expectEqual(.gather, mission(.gather).kind().?);
    try std.testing.expectEqual(.sabotage, mission(.sabotage_up).kind().?);
    try std.testing.expectEqual(.sabotage, mission(.sabotage_down).kind().?);
}
