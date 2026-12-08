//! The Charge Roll as passives, Effects and Reactions change it, with test-only code on printed
//! abilities. Here because `Exec` and a Charge's Resolution are not part of the engine's public
//! interface.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const charge = @import("charge.zig");
const characteristics = @import("../rules/characteristics.zig");
const ids = @import("../ids.zig");
const reactions = @import("../reactions.zig");
const target_queries = @import("../query/targets.zig");
const CardState = @import("../player.zig").CardState;
const Ctx = @import("../abilities/ctx.zig").Ctx;
const Effect = @import("../effect.zig").Effect;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const Model = @import("../unit.zig").Model;
const expectEqual = std.testing.expectEqual;
const Question = characteristics.Question;

const zealots = 1;
const marauder = 2;

/// Charge (2D6, keep the higher), Leap (+2) and Metabolic Boost (as nine dice) as Effects on
/// the charger; Pneumatized Carapace as a Reaction that adds a die.
fn rolling(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .charge, .leap, .metabolic_boost => .{ .kind = .active, .answer = answerRoll },
        .pneumatized_carapace => .{
            .kind = .reaction,
            .triggers = &.{.charge_rolled},
            .eligible = afterOwnRoll,
            .resolve = addDie,
        },
        else => abilities.ability(id),
    };
}

fn answerRoll(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .charge_roll or holder != .effect) return;
    if (holder.effect.unit != question.charge_roll.unit) return;
    const asked = &question.charge_roll;
    switch (holder.effect.effect.source) {
        .charge => asked.dice = @max(asked.dice, 2),
        .leap => asked.bonus += 2,
        .metabolic_boost => asked.dice = 9,
        else => {},
    }
}

fn afterOwnRoll(reader: *const Reader, occasion: abilities.Occasion) bool {
    if (occasion.trigger != .charge_rolled) return false;
    return reader.owner(occasion.trigger.charge_rolled.unit) == occasion.player;
}

fn addDie(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    _ = try ctx.addChargeDice(1);
}

const Game = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// A Zealot of player 0 5" from a Marauder, having declared a Charge on it, with Effects
    /// from `sources`. Player 0 may hold the Overseer card.
    fn init(game: *Game, sources: []const data.AbilityId, overseer: bool) !void {
        game.arena = .init(std.testing.allocator);
        const arena = game.arena.allocator();
        var units = [_]Unit{
            try game.unit(zealots, 0, .zealot, 1000),
            try game.unit(marauder, 1, .marauder, 1626),
        };
        const effects = try arena.alloc(Effect, sources.len);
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
            .active_player = 0,
        } };
        const overseer_card: CardState = .{ .card = .{ .tactical = .overseer } };
        const cards = try arena.dupe(CardState, &.{overseer_card});
        if (overseer) game.state.public.players[0].cards = cards;
        game.exec = .{ .arena = arena, .state = &game.state };
        try game.exec.pushResolution(.{ .charge = .{
            .unit = zealots,
            .targets = &.{marauder},
            .declared = &.{marauder},
            .leader = 0,
        } });
    }

    fn deinit(game: *Game) void {
        game.arena.deinit();
    }

    fn unit(
        game: *Game,
        id: ids.UnitId,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        x: i32,
    ) !Unit {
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

    /// What `step` does after a command: resumes whatever no longer waits on a Decision.
    fn drive(game: *Game) !void {
        for (0..8) |_| {
            const resolving = game.state.resolving;
            const depth = game.state.public.decisions.len;
            if (resolving.len == 0 or resolving[resolving.len - 1].waits_on_depth <= depth) return;
            switch (game.exec.popResolution().kind) {
                .reaction_offer => |offer| {
                    var open = offer;
                    try reactions.resumeWith(rolling, &game.exec, &open);
                },
                .charge => |held| {
                    var paused = held;
                    try charge.resumeWith(rolling, &game.exec, &paused);
                },
                else => unreachable,
            }
        }
        unreachable;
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
    try game.init(&.{.charge}, false);
    defer game.deinit();
    try game.resumeWith(&.{ 2, 5 });
    try expectEqual(charge.ChargeResolution.Stage.rolled, game.waiting().stage);
    try std.testing.expectEqualSlices(u4, &.{ 2, 5 }, game.waiting().rolled);
    try game.resumeWith(&.{});
    try expectEqual(500, try game.rolledPart());
}

test "R-103 a die added after 2D6 makes the best of three, and Leap's +2 comes after" {
    var game: Game = undefined;
    try game.init(&.{ .charge, .leap }, false);
    defer game.deinit();
    try game.resumeWith(&.{ 2, 3 });
    try expectEqual(2, game.waiting().bonus);
    game.state.forced_dice = &.{4};
    try expectEqual(null, try charge.addDice(&game.exec, 0, 1));
    try std.testing.expectEqualSlices(u4, &.{ 2, 3, 4 }, game.waiting().rolled);
    try game.resumeWith(&.{});
    try expectEqual(600, try game.rolledPart());
}

test "R-103 a charge_rolled Reaction adds its die through the window" {
    var game: Game = undefined;
    try game.init(&.{.charge}, true);
    defer game.deinit();
    try game.resumeWith(&.{ 2, 3 });
    const window = game.state.public.decisionTop().?.reaction_window;
    try expectEqual(0, window.player);
    try expectEqual(zealots, window.trigger.charge_rolled.unit);
    game.state.forced_dice = &.{5};
    const reacted = try reactions.reactWith(rolling, &game.exec, 0, .{
        .unit = zealots,
        .ability = .pneumatized_carapace,
    });
    try expectEqual(null, reacted);
    try game.drive();
    try expectEqual(500, try game.rolledPart());
}

test "a Charge Roll keeps to 4 dice, however many are asked for or added" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    const most = target_queries.charge_dice_count_max;
    var game: Game = undefined;
    try game.init(&.{.metabolic_boost}, false);
    defer game.deinit();
    try game.resumeWith(&.{ 1, 1, 1, 2 });
    try expectEqual(most, game.waiting().rolled.len);
    try expectEqual(null, try charge.addDice(&game.exec, 0, 1));
    try expectEqual(most, game.waiting().rolled.len);
    try game.resumeWith(&.{});
    try expectEqual(200, try game.rolledPart());
}

test "no die is added once the Charge Roll is no longer waiting" {
    var game: Game = undefined;
    try game.init(&.{}, false);
    defer game.deinit();
    try expectEqual(.not_eligible_now, try charge.addDice(&game.exec, 0, 1));
}
