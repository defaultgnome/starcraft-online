//! IMPACT as passives and Effects change it, with test-only code on printed abilities. Here
//! because `Exec` and the attack's Resolution are not part of the engine's public interface.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const ids = @import("../ids.zig");
const impact = @import("impact.zig");
const sequence = @import("../attack/sequence.zig");
const Effect = @import("../effect.zig").Effect;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const Model = @import("../unit.zig").Model;
const expectEqual = std.testing.expectEqual;

const charger = 1;
const target = 2;

/// Three differently named +1 Modifiers to IMPACT Hit Rolls as Effects, My Life for Aiur as the
/// upgrade, and Biological Structure on the target.
fn impacting(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .adrenal_overload, .extended_claws, .malevolent_matriarch => .{
            .kind = .active,
            .answer = addHitModifier,
        },
        .my_life_for_aiur => .{ .kind = .passive, .answer = addDie },
        .biological_structure => .{ .kind = .passive, .answer = immune },
        else => abilities.ability(id),
    };
}

fn addHitModifier(_: *const Reader, holder: abilities.Holder, question: *characteristics.Question) void {
    if (question.* != .impact or holder != .effect) return;
    if (holder.effect.unit == question.impact.attacker) question.impact.hit.addModifier(1);
}

fn addDie(_: *const Reader, holder: abilities.Holder, question: *characteristics.Question) void {
    if (question.* != .impact or holder != .owner) return;
    if (holder.owner.owner.unit == question.impact.attacker) question.impact.dice_per_model += 1;
}

fn immune(_: *const Reader, holder: abilities.Holder, question: *characteristics.Question) void {
    if (question.* != .impact or holder != .owner) return;
    if (holder.owner.owner.unit == question.impact.target) question.impact.immune = true;
}

const Game = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// Two Models of `attacker` that have charged one of `defender`: the first in Base contact,
    /// the second behind it.
    fn init(
        game: *Game,
        attacker: data.UnitProfileId,
        upgrades: []const data.UpgradeId,
        sources: []const data.AbilityId,
        defender: data.UnitProfileId,
    ) !void {
        game.arena = .init(std.testing.allocator);
        const arena = game.arena.allocator();
        var units = [_]Unit{
            try game.unit(charger, 0, attacker, &.{ 1000, 874 }),
            try game.unit(target, 1, defender, &.{1126}),
        };
        units[0].upgrades = upgrades;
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
        } };
        game.exec = .{ .arena = arena, .state = &game.state };
    }

    fn deinit(game: *Game) void {
        game.arena.deinit();
    }

    fn unit(
        game: *Game,
        id: ids.UnitId,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        xs: []const i32,
    ) !Unit {
        const models = try game.arena.allocator().alloc(Model, xs.len);
        for (models, xs) |*model, x| model.* = .{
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
            .model_count_starting = @intCast(xs.len),
        };
    }

    fn strike(game: *Game) !void {
        try impact.start(impacting, &game.exec, .{ .unit = charger, .targets = &.{target} }, &.{});
    }

    /// The IMPACT attack waiting on top, if one was started.
    fn started(game: *const Game) ?sequence.AttackSpec.Impact {
        const resolving = game.state.resolving;
        if (resolving.len == 0) return null;
        return resolving[resolving.len - 1].kind.attack.spec.impact.?;
    }
};

test "FAQ: Raptors stack IMPACT Hit Roll Modifiers from three sources to +3" {
    var game: Game = undefined;
    const sources: []const data.AbilityId = &.{
        .adrenal_overload,
        .extended_claws,
        .malevolent_matriarch,
    };
    try game.init(.raptor, &.{}, sources, .marauder);
    defer game.deinit();
    try game.strike();
    // IMPACT (1) 5+ on each of two Models.
    try expectEqual(sequence.AttackSpec.Impact{ .dice = 2, .target_number = 2 }, game.started());
}

test "My Life for Aiur: each eligible Model makes one more Impact Die" {
    var game: Game = undefined;
    try game.init(.zealot, &.{.my_life_for_aiur}, &.{}, .marauder);
    defer game.deinit();
    try game.strike();
    // IMPACT (3) 4+, and one more, on each of two Models.
    try expectEqual(sequence.AttackSpec.Impact{ .dice = 8, .target_number = 4 }, game.started());
}

test "a Unit immune to IMPACT receives no dice" {
    var game: Game = undefined;
    try game.init(.zealot, &.{}, &.{}, .bile_launcher);
    defer game.deinit();
    try game.strike();
    try expectEqual(null, game.started());
}

test "a Unit that prints no IMPACT makes no Impact Dice" {
    var game: Game = undefined;
    try game.init(.marine, &.{}, &.{}, .marauder);
    defer game.deinit();
    try game.strike();
    try expectEqual(null, game.started());
}
