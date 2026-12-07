//! The building blocks that reach into an attack or move a Unit, through `Ctx`. Here because
//! `Exec` is not part of the engine's public interface.

const std = @import("std");
const data = @import("data");
const ids = @import("../ids.zig");
const sequence = @import("../attack/sequence.zig");
const casualties = @import("../attack/casualties.zig");
const ctx_file = @import("ctx.zig");
const Ctx = ctx_file.Ctx;
const DicePurpose = @import("../event.zig").DicePurpose;
const Exec = @import("../exec.zig").Exec;
const LeaderPath = @import("../command.zig").LeaderPath;
const Point = @import("../geometry.zig").Point;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const Model = @import("../unit.zig").Model;

const marauder = 1;
const roaches = 2;
const marines = 3;

const Game = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,
    units: [3]Unit,

    /// A Marauder and Marines of player 0 against three Roaches, none engaged.
    fn init(game: *Game) !void {
        game.arena = .init(std.testing.allocator);
        const arena = game.arena.allocator();
        game.units = .{
            try game.unit(marauder, 0, .marauder, 1, 1000),
            try game.unit(roaches, 1, .roach, 3, 1800),
            try game.unit(marines, 0, .marine, 2, 3000),
        };
        game.state = .{ .seed = 0, .prng = .init(0), .public = .{
            .rules_version = .current,
            .round = 1,
            .phase = .assault,
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = try arena.dupe(Unit, &game.units),
            .decisions = &.{},
        } };
        game.exec = .{ .arena = arena, .state = &game.state };
    }

    fn deinit(game: *Game) void {
        game.arena.deinit();
    }

    /// A column of Models 1.5" apart.
    fn unit(
        game: *Game,
        id: ids.UnitId,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        model_count: u8,
        x: i32,
    ) !Unit {
        const models = try game.arena.allocator().alloc(Model, model_count);
        for (models, 0..) |*model, index| model.* = .{
            .position = .{ .x = x, .y = 1000 + @as(i32, @intCast(index)) * 150 },
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        };
        return .{
            .id = id,
            .owner = owner,
            .profile = profile,
            .deployed = true,
            .models = models,
            .model_count_starting = model_count,
        };
    }

    fn ctx(game: *Game) Ctx {
        return .{
            .exec = &game.exec,
            .reader = .{ .view = &game.state.public, .arena = game.arena.allocator() },
            .player = 0,
            .ability = .stimpack,
        };
    }

    /// The Marauder's Ranged Attack on the Roaches, waiting to roll.
    fn shoot(game: *Game) !void {
        try sequence.start(&game.exec, .{
            .attacker = marauder,
            .weapon = 0,
            .target = roaches,
            .phase = .assault,
            .acting_models = &.{.{ .unit = marauder, .model = 0 }},
            .long_range_models = 0,
            .casualty_rule = .any,
        });
    }

    fn resumeTop(game: *Game) !void {
        var resolution = game.exec.popResolution();
        try sequence.@"resume"(&game.exec, &resolution.kind.attack);
    }

    /// Everything waiting, as `step` would, taking the default casualties.
    fn run(game: *Game) !void {
        for (0..128) |_| {
            if (game.state.resolving.len == 0) return;
            const top = game.state.resolving[game.state.resolving.len - 1];
            if (top.kind != .casualties) {
                try game.resumeTop();
                continue;
            }
            const asked = game.state.public.decisionTop().?.casualties;
            const refused =
                try casualties.handleRemove(&game.exec, asked.player, asked.default);
            try std.testing.expectEqual(null, refused);
        }
        return error.NeverEnded;
    }

    fn rolled(game: *Game, purpose: DicePurpose) usize {
        var count: usize = 0;
        for (game.exec.events.items) |event| {
            if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
            count += event.dice_rolled.results.len;
        }
        return count;
    }

    fn get(game: *Game, id: ids.UnitId) *const Unit {
        return game.state.public.findUnit(id).?;
    }
};

test "Attack Dice are changed and Total Damage reduced on the waiting attack" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx();
    game.state.forced_dice = &.{ 6, 6, 1, 1 };
    try game.shoot();
    try ctx.addAttackDice(-1);
    try game.resumeTop();
    try game.resumeTop();
    try std.testing.expectEqual(2, game.rolled(.hit));
    try ctx.reducePendingDamage(3);
    try game.run();
    // 1 surged and 1 failed save, 2 Damage each, less 3.
    try std.testing.expectEqual(1, game.get(roaches).damage);
    try std.testing.expectEqual(3, game.get(roaches).models.len);
}

test "with no attack to change, or its dice already rolled, nothing happens" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx();
    try ctx.addAttackDice(2);
    try ctx.reducePendingDamage(2);
    try std.testing.expectEqual(0, game.state.resolving.len);
    game.state.forced_dice = &.{ 6, 6, 6, 1 };
    try game.shoot();
    try game.resumeTop();
    try ctx.addAttackDice(2);
    try std.testing.expectEqual(0, game.state.resolving[0].kind.attack.dice_added);
}

test "HITS go to the Armour Roll once the ability has returned, in the order queued" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx();
    try ctx.hits(.{ .unit = roaches, .count = 2, .damage = 1 });
    try ctx.hits(.{ .unit = marines, .count = 1, .damage = 1 });
    try std.testing.expectEqual(0, game.exec.events.items.len);
    // Both Roach saves fail, and the Marines' one.
    game.state.forced_dice = &.{ 1, 1, 1 };
    try game.run();
    try std.testing.expectEqual(2, game.get(roaches).damage);
    try std.testing.expectEqual(0, game.rolled(.hit));
    for (game.exec.events.items) |event| {
        if (event != .dice_rolled) continue;
        // The Roaches, queued first, roll first.
        try std.testing.expectEqual(1, event.dice_rolled.player.?);
        try std.testing.expectEqual(2, event.dice_rolled.results.len);
        break;
    }
}

test "HITS on no Unit that is there, or of no dice, queue nothing" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx();
    try ctx.hits(.{ .unit = 99, .count = 1, .damage = 1 });
    try ctx.hits(.{ .unit = roaches, .count = 0, .damage = 1 });
    var gone = game.units;
    gone[roaches - 1].deployed = false;
    gone[roaches - 1].models = &.{};
    game.state.public.units = &gone;
    try ctx.hits(.{ .unit = roaches, .count = 1, .damage = 1 });
    try std.testing.expectEqual(0, game.state.resolving.len);
}

test "HITS past the soft limit of waiting work are dropped" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx();
    for (0..ctx_file.hits_waiting_max + 3) |_| {
        try ctx.hits(.{ .unit = roaches, .count = 1, .damage = 1 });
    }
    try std.testing.expectEqual(ctx_file.hits_waiting_max, game.state.resolving.len);
}

test "HITS wait beneath a Choice the same ability asks, whichever came first" {
    for ([_]bool{ true, false }) |hits_first| {
        var game: Game = undefined;
        try game.init();
        defer game.deinit();
        var ctx = game.ctx();
        ctx.use = .{
            .player = 0,
            .owner = .{ .unit = marauder },
            .ability = .stimpack,
            .acting_unit = marauder,
            .targets = &.{},
        };
        const queued: Ctx.Hits = .{ .unit = roaches, .count = 1, .damage = 1 };
        if (hits_first) try ctx.hits(queued);
        try ctx.choose(.{ .player = 0, .option_count = 2, .default = 0 });
        if (!hits_first) try ctx.hits(queued);
        const resolving = game.state.resolving;
        try std.testing.expect(resolving[0].kind == .attack);
        try std.testing.expect(resolving[1].kind == .ability);
        try std.testing.expectEqual(1, resolving[0].waits_on_depth);
        try std.testing.expectEqual(marauder, resolving[0].kind.attack.spec.attacker);
    }
}

test "an extra Move goes as far as it is given, not as far as the Unit's Speed" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx();
    const far = try ctx.performMove(marauder, .{ .to = .{ .x = 1201, .y = 1000 } }, 200);
    try std.testing.expectEqual(.path_too_long, far.?);
    try std.testing.expectEqual(.path_too_long, ctx.rejected.?);
    try std.testing.expectEqual(0, game.exec.events.items.len);
    ctx.rejected = null;
    const to: Point = .{ .x = 1200, .y = 1000 };
    try std.testing.expectEqual(null, try ctx.performMove(marauder, .{ .to = to }, 200));
    try std.testing.expectEqual(to, game.get(marauder).models[0].position);
    try std.testing.expectEqual(null, ctx.rejected);
}

test "an extra Move refuses what a client could send, and emits nothing" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx();
    const near: Point = .{ .x = 1100, .y = 1000 };
    const outside: Point = .{ .x = -5, .y = 1000 };
    const many: [40]Point = @splat(near);
    const cases = [_]struct { unit: ids.UnitId, path: LeaderPath, why: Rejection }{
        .{ .unit = 99, .path = .{ .to = near }, .why = .unit_not_found },
        .{ .unit = marauder, .path = .{ .to = near, .leader = 1 }, .why = .end_illegal },
        .{ .unit = marauder, .path = .{ .to = outside }, .why = .end_illegal },
        .{
            .unit = marauder,
            .path = .{ .to = near, .waypoints = &many },
            .why = .waypoints_too_many,
        },
        .{ .unit = marauder, .path = .{ .to = near, .followers = &.{near} }, .why = .end_illegal },
    };
    for (cases) |case| {
        const why = try ctx.performMove(case.unit, case.path, 200);
        try std.testing.expectEqual(case.why, why.?);
    }
    const huge = std.math.maxInt(i32);
    const backwards = try ctx.performMove(marauder, .{ .to = near }, -huge);
    try std.testing.expectEqual(.path_too_long, backwards.?);
    try std.testing.expectEqual(null, try ctx.performMove(marauder, .{ .to = near }, huge));
}
