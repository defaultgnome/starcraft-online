//! IMPACT as passives and Effects change it, with test-only code on printed abilities. Here
//! because `Exec` and the attack's Resolution are not part of the engine's public interface.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const questions = @import("../rules/question.zig");
const ids = @import("../ids.zig");
const impact = @import("impact.zig");
const sequence = @import("../attack/sequence.zig");
const Ctx = @import("ctx.zig").Ctx;
const Effect = @import("../effect.zig").Effect;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const Model = @import("../unit.zig").Model;
const expectEqual = std.testing.expectEqual;
const Question = questions.Question;

const charger = 1;
const target = 2;

/// Test-only stand-in for a carrier no attack may target. The real Structure stops only the
/// targets of abilities (R-176), so this tests IMPACT against a target it must leave out.
const structure_flag: data.AbilityId = .commander;

/// Three differently named +1 Modifiers to IMPACT Hit Rolls as Effects, My Life for Aiur as the
/// upgrade, Biological Structure on the target, Charge as an Effect making 200 more dice per
/// Model, and the Structure stand-in.
fn impacting(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .adrenal_overload, .extended_claws, .malevolent_matriarch => .{
            .kind = .active,
            .answer = addHitModifier,
        },
        .my_life_for_aiur => .{ .kind = .passive, .answer = addDie },
        .biological_structure => .{ .kind = .passive, .answer = immune },
        .charge => .{ .kind = .active, .answer = addManyDice },
        structure_flag => .{ .kind = .passive, .answer = untargetable },
        else => abilities.ability(id),
    };
}

fn addHitModifier(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .impact or holder != .effect) return;
    if (holder.effect.unit == question.impact.attacker) question.impact.hit.addModifier(1);
}

fn addDie(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .impact or holder != .owner) return;
    if (holder.owner.owner.unit == question.impact.attacker) question.impact.dice_per_model += 1;
}

fn immune(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .impact or holder != .owner) return;
    if (holder.owner.owner.unit == question.impact.target) question.impact.immune = true;
}

fn addManyDice(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .impact or holder != .effect) return;
    if (holder.effect.unit == question.impact.attacker) question.impact.dice_per_model += 200;
}

fn untargetable(_: *const Reader, holder: abilities.Holder, question: *Question) void {
    if (question.* != .may_target or holder != .effect) return;
    if (holder.effect.unit == question.may_target.target) question.may_target.forbidden = true;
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
        game.exec = Exec.init(arena, &game.state);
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

    /// Gives the target an Effect from `source`.
    fn flagTarget(game: *Game, source: data.AbilityId) !void {
        const arena = game.arena.allocator();
        const units = try arena.dupe(Unit, game.state.public.units);
        const held: Effect = .{ .source = source, .kind = .{ .ability_defined = .{ 0, 0 } } };
        units[target - 1].effects = try arena.dupe(Effect, &.{held});
        game.state.public.units = units;
    }

    /// `count` enemy Units in Reserves after the target, with their ids.
    fn reserves(game: *Game, count: usize) ![]const ids.UnitId {
        const arena = game.arena.allocator();
        const held = game.state.public.units;
        const units = try arena.alloc(Unit, held.len + count);
        @memcpy(units[0..held.len], held);
        const added = try arena.alloc(ids.UnitId, count);
        for (units[held.len..], added, held.len..) |*unit_slot, *id, index| {
            id.* = @intCast(index + 1);
            unit_slot.* = try game.unit(id.*, 1, .marauder, &.{3000});
            unit_slot.deployed = false;
        }
        game.state.public.units = units;
        return added;
    }

    fn ctx(game: *Game) Ctx {
        return .{
            .exec = &game.exec,
            .reader = game.exec.reader(),
            .player = 0,
            .ability = .lightning_dash,
            .resolving_floor = @intCast(game.state.resolving.len),
        };
    }

    fn strike(game: *Game) !void {
        game.exec.state.lookup = &impacting;
        try impact.start(&game.exec, .{ .unit = charger, .targets = &.{target} }, &.{});
    }

    fn strikeFixed(game: *Game, fixed: impact.Printed) !void {
        game.exec.state.lookup = &impacting;
        try impact.start(&game.exec, .{
            .unit = charger,
            .targets = &.{target},
            .printed = fixed,
        }, &.{});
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

test "an IMPACT a card gives is rolled by a Unit that prints none" {
    var game: Game = undefined;
    try game.init(.marine, &.{}, &.{}, .marauder);
    defer game.deinit();
    try game.strikeFixed(.{ .dice_per_model = 1, .target_number = 4 });
    // IMPACT (1) 4+ on each of two Models.
    try expectEqual(sequence.AttackSpec.Impact{ .dice = 2, .target_number = 4 }, game.started());
}

test "a Unit immune to IMPACT receives no dice" {
    var game: Game = undefined;
    try game.init(.zealot, &.{}, &.{}, .bile_launcher);
    defer game.deinit();
    try game.strike();
    try expectEqual(null, game.started());
}

test "Impact Dice past the most one roll counts are not rolled" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var game: Game = undefined;
    try game.init(.zealot, &.{}, &.{.charge}, .marauder);
    defer game.deinit();
    try game.strike();
    // IMPACT (3) 4+ and 200 more on each of two Models: 406 dice.
    const most = sequence.hit_dice_count_max;
    try expectEqual(sequence.AttackSpec.Impact{ .dice = most, .target_number = 4 }, game.started());
}

test "FAQ: IMPACT targets no Unit, so a Structure receives it" {
    var game: Game = undefined;
    try game.init(.zealot, &.{}, &.{}, .marauder);
    defer game.deinit();
    try game.flagTarget(structure_flag);
    try game.strike();
    try expectEqual(sequence.AttackSpec.Impact{ .dice = 6, .target_number = 4 }, game.started());
}

test "a split names every declared target, up to the 8 a Charge may declare" {
    var game: Game = undefined;
    try game.init(.zealot, &.{}, &.{}, .marauder);
    defer game.deinit();
    const others = try game.reserves(impact.targets_max - 1);
    var targets: [impact.targets_max + 1]ids.UnitId = undefined;
    targets[0] = target;
    @memcpy(targets[1..impact.targets_max], others);
    targets[impact.targets_max] = target + impact.targets_max;
    const charged: impact.Charged = .{ .unit = charger, .targets = targets[0..impact.targets_max] };
    var split: [impact.targets_max]u16 = @splat(0);
    split[0] = 6;
    game.exec.state.lookup = &impacting;
    try expectEqual(null, try impact.allocationRefusal(&game.exec, charged, &split));
    // Units off the battlefield receive none.
    split = .{ 5, 1, 0, 0, 0, 0, 0, 0 };
    game.exec.state.lookup = &impacting;
    const refused = try impact.allocationRefusal(&game.exec, charged, &split);
    try expectEqual(.target_illegal, refused);
    game.exec.state.lookup = &impacting;
    const short = try impact.allocationRefusal(&game.exec, charged, split[1..]);
    try expectEqual(.target_illegal, short);
    var context = game.ctx();
    try std.testing.expectError(error.Refused, context.declareCharge(.{
        .unit = charger,
        .targets = &targets,
        .ignore_engaged = true,
    }));
    try expectEqual(.target_illegal, context.rejected.?);
}

test "a Unit that prints no IMPACT makes no Impact Dice" {
    var game: Game = undefined;
    try game.init(.marine, &.{}, &.{}, .marauder);
    defer game.deinit();
    try game.strike();
    try expectEqual(null, game.started());
}
