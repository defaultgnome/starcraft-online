//! The Charge Roll as passives and Effects change it, with test-only code on printed abilities.
//! Here because `Exec` and a Charge's Resolution are not part of the engine's public interface.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const charge = @import("charge.zig");
const characteristics = @import("../rules/characteristics.zig");
const ids = @import("../ids.zig");
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const Model = @import("../unit.zig").Model;
const expectEqual = std.testing.expectEqual;

const zealots = 1;
const marauder = 2;

/// Charge (2D6, keep the higher) and Leap (+2) as Effects on the charger.
fn rolling(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .charge, .leap => .{ .kind = .active, .answer = answerRoll },
        else => abilities.ability(id),
    };
}

fn answerRoll(_: *const Reader, holder: abilities.Holder, question: *characteristics.Question) void {
    if (question.* != .charge_roll or holder != .effect) return;
    if (holder.effect.unit != question.charge_roll.unit) return;
    switch (holder.effect.effect.source) {
        .charge => question.charge_roll.dice = @max(question.charge_roll.dice, 2),
        .leap => question.charge_roll.bonus += 2,
        else => {},
    }
}

const Game = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// A Zealot of player 0 5" from a Marauder, having declared a Charge on it, with Effects
    /// from `sources`.
    fn init(game: *Game, sources: []const data.AbilityId) !void {
        game.arena = .init(std.testing.allocator);
        const arena = game.arena.allocator();
        var units = [_]Unit{
            try game.unit(zealots, 0, .zealot, 1000),
            try game.unit(marauder, 1, .marauder, 1626),
        };
        const effects = try arena.alloc(@import("../effect.zig").Effect, sources.len);
        for (effects, sources) |*held, source| {
            held.* = .{ .source = source, .kind = .{ .ability_defined = .{ 0, 0 } } };
        }
        units[0].effects = effects;
        game.state = .{ .seed = 0, .prng = .init(0), .public = .{
            .rules_version = .current,
            .round = 1,
            .phase = .assault,
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = try arena.dupe(Unit, &units),
            .decisions = &.{},
        } };
        game.exec = .{ .arena = arena, .state = &game.state };
        try game.exec.pushResolution(.{ .charge = .{
            .unit = zealots,
            .targets = &.{marauder},
            .leader = 0,
        } });
    }

    fn deinit(game: *Game) void {
        game.arena.deinit();
    }

    fn unit(game: *Game, id: ids.UnitId, owner: ids.PlayerId, profile: data.UnitProfileId, x: i32) !Unit {
        const models = try game.arena.allocator().alloc(Model, 1);
        models[0] = .{
            .position = .{ .x = x, .y = 1000 },
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        };
        return .{
            .id = id,
            .owner = owner,
            .profile = profile,
            .deployed = true,
            .models = models,
            .model_count_starting = 1,
        };
    }

    /// Resumes the Charge on top of the Resolution stack with these dice.
    fn resumeWith(game: *Game, faces: []const u4) !void {
        game.state.forced_dice = faces;
        var top = game.exec.popResolution().kind.charge;
        try charge.resumeWith(rolling, &game.exec, &top);
    }

    fn waiting(game: *const Game) charge.ChargeResolution {
        const resolving = game.state.resolving;
        return resolving[resolving.len - 1].kind.charge;
    }

    /// The `charge_move` distance less the Zealot's Speed, in 1/100 inch.
    fn rolledPart(game: *Game) !u32 {
        const reader: Reader = .{ .view = &game.state.public, .arena = game.arena.allocator() };
        const speed: u32 = characteristics.speed(&reader, zealots).?;
        return game.state.public.decisionTop().?.charge_move.distance - speed * 100;
    }
};

test "2D6 \"use the higher\": the highest of the dice rolled counts" {
    var game: Game = undefined;
    try game.init(&.{.charge});
    defer game.deinit();
    try game.resumeWith(&.{ 2, 5 });
    try expectEqual(charge.ChargeResolution.Stage.rolled, game.waiting().stage);
    try std.testing.expectEqualSlices(u4, &.{ 2, 5 }, game.waiting().rolled);
    try game.resumeWith(&.{});
    try expectEqual(500, try game.rolledPart());
}

test "R-103 a die added after 2D6 makes the best of three, and Leap's +2 comes after" {
    var game: Game = undefined;
    try game.init(&.{ .charge, .leap });
    defer game.deinit();
    try game.resumeWith(&.{ 2, 3 });
    try expectEqual(2, game.waiting().bonus);
    game.state.forced_dice = &.{4};
    try expectEqual(null, try charge.addDice(&game.exec, 0, 1));
    try std.testing.expectEqualSlices(u4, &.{ 2, 3, 4 }, game.waiting().rolled);
    try game.resumeWith(&.{});
    try expectEqual(600, try game.rolledPart());
}

test "no die is added once the Charge Roll is no longer waiting" {
    var game: Game = undefined;
    try game.init(&.{});
    defer game.deinit();
    try expectEqual(.not_eligible_now, try charge.addDice(&game.exec, 0, 1));
}
