//! What abilities change about one attack, through `Ctx`, at the moments its Reaction Windows
//! would be open. Here because the HITS queue is not part of the engine's public interface.

const std = @import("std");
const run = @import("use.zig").run;
const stack = @import("../decision_stack.zig");
const data = @import("data");
const ids = @import("../ids.zig");
const sequence = @import("../attack/sequence.zig");
const casualties = @import("../attack/casualties.zig");
const hits_file = @import("hits.zig");
const reactions = @import("../reactions.zig");
const abilities = @import("../abilities.zig");
const attack_hooks = @import("attack_hooks.zig");
const questions = @import("../rules/question.zig");
const evade = @import("../attack/evade.zig");
const Ctx = @import("ctx.zig").Ctx;
const Reader = @import("reader.zig").Reader;
const DicePurpose = @import("../event.zig").DicePurpose;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const Model = @import("../unit.zig").Model;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const marines = 1;
const roaches = 2;
const zerglings = 3;
const marauder = 4;

const Game = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// One Marine and a Marauder of player 0 against three Roaches and two Zerglings, none
    /// engaged. The Marine has declared its C-14 Rifle.
    fn init(game: *Game) !void {
        game.arena = .init(std.testing.allocator);
        const arena = game.arena.allocator();
        var units = [_]Unit{
            try game.unit(marines, 0, .marine, 1, 1000),
            try game.unit(roaches, 1, .roach, 3, 1800),
            try game.unit(zerglings, 1, .zergling, 2, 2000),
            try game.unit(marauder, 0, .marauder, 1, 1200),
        };
        units[marines - 1].weapons_fired = &.{.c_14_rifle};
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

    /// The ability of `player` that is answering a window.
    fn ctx(game: *Game, player: ids.PlayerId) Ctx {
        return .{
            .exec = &game.exec,
            .reader = game.exec.reader(),
            .player = player,
            .ability = .stimpack,
            .resolving_floor = @intCast(game.state.resolving.len),
        };
    }

    /// The Marine's C-14 Rifle at `target`, waiting to roll.
    fn shoot(game: *Game, target: ids.UnitId) !void {
        try game.shootWith(marines, .c_14_rifle, target);
    }

    /// A Ranged Attack by every Model of `attacker`, waiting to roll.
    fn shootWith(game: *Game, attacker: ids.UnitId, gun: data.WeaponId, target: ids.UnitId) !void {
        try sequence.start(&game.exec, try game.shot(attacker, gun, target));
    }

    fn shot(
        game: *Game,
        attacker: ids.UnitId,
        weapon: data.WeaponId,
        target: ids.UnitId,
    ) !sequence.AttackSpec {
        return .{
            .attacker = attacker,
            .weapon = weapon,
            .target = target,
            .phase = .assault,
            .acting_models = try game.everyModel(attacker),
            .long_range_models = 0,
            .casualty_rule = .any,
        };
    }

    fn everyModel(game: *Game, id: ids.UnitId) ![]const Event.ModelRef {
        const count = game.get(id).models.len;
        const refs = try game.arena.allocator().alloc(Event.ModelRef, count);
        for (refs, 0..) |*ref, index| ref.* = .{ .unit = id, .model = @intCast(index) };
        return refs;
    }

    /// Removes the first Model of `id` as a Reaction might, moving the others down.
    fn removeFirst(game: *Game, id: ids.UnitId) !void {
        try game.exec.emit(.{ .model_removed = .{ .unit = id, .model = 0 } });
    }

    /// The topmost attack, for what it would report or remove.
    fn waiting(game: *Game) *const sequence.AttackResolution {
        return &game.state.resolving[game.state.resolving.len - 1].kind.attack;
    }

    fn reader(game: *Game) Reader {
        return game.exec.reader();
    }

    /// The Target Number of the last Evade Roll.
    fn evadeTargetNumber(game: *Game) ?u4 {
        var found: ?u4 = null;
        for (game.exec.events.items) |event| {
            if (event != .dice_rolled or event.dice_rolled.purpose != .evade) continue;
            found = event.dice_rolled.target_number;
        }
        return found;
    }

    /// Resumes until the topmost attack has reached `stage`: the moment its window opens.
    fn runTo(game: *Game, stage: sequence.AttackResolution.Stage) !void {
        for (0..1024) |_| {
            const resolving = game.state.resolving;
            if (resolving.len == 0) return error.NeverReached;
            const top = resolving[resolving.len - 1].kind;
            if (top == .attack and top.attack.stage == stage) return;
            try game.resumeOne();
        }
        return error.NeverReached;
    }

    /// Everything waiting, as `step` would, taking the default casualties.
    fn run(game: *Game) !void {
        for (0..1024) |_| {
            if (game.state.resolving.len == 0) return;
            try game.resumeOne();
        }
        return error.NeverEnded;
    }

    fn resumeOne(game: *Game) !void {
        const top = game.state.resolving[game.state.resolving.len - 1];
        if (top.kind == .casualties) {
            const asked = game.state.public.decisionTop().?.casualties;
            const refused = try casualties.handleRemove(&game.exec, asked.player, asked.default);
            return expectEqual(null, refused);
        }
        var resolution = stack.next(&game.exec).?;
        switch (resolution.kind) {
            .attack => |*attack| try sequence.@"resume"(&game.exec, attack),
            .hits => |*queued| try hits_file.@"resume"(&game.exec, queued),
            .reaction_offer => |*offer| try reactions.@"resume"(&game.exec, offer),
            else => return error.Unexpected,
        }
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

test "TOUGH from an armour_roll Reaction applies to that roll only" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(1);
    // Two hits, the Surge Die, two failed saves.
    game.state.forced_dice = &.{ 6, 6, 1, 1, 1 };
    try game.shoot(roaches);
    try game.runTo(.armour);
    try ctx.attackModifiers(.{ .guard = .{ .tough = 1 } });
    try game.run();
    try expectEqual(1, game.get(roaches).damage);
    // The next attack fails both saves in full.
    game.state.forced_dice = &.{ 6, 6, 1, 1, 1 };
    try game.shoot(roaches);
    try game.run();
    try expectEqual(3, game.get(roaches).damage);
}

test "R-087 DODGE gained after Surge takes surged dice back into the Armour Roll" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    // Three hits, a Surge of 3 past the Armour Roll, then the two dice DODGE sends back fail.
    game.state.forced_dice = &.{ 6, 6, 6, 6, 1, 1 };
    try game.shootWith(marauder, .quad_k12, roaches);
    try game.runTo(.armour);
    var ctx = game.ctx(1);
    try ctx.attackModifiers(.{ .guard = .{ .dodge = 2 } });
    try game.run();
    try expectEqual(2, game.rolled(.armour));
    // Three dice of 2 Damage: one Roach of 4 Hit Points, and 2 on the marker.
    try expectEqual(2, game.get(roaches).models.len);
    try expectEqual(2, game.get(roaches).damage);
}

test "a fixed Evade of 4+ ignores ANTI-EVADE; without it ANTI-EVADE counts" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var attacker = game.ctx(0);
    var defender = game.ctx(1);
    // Two hits, the Surge Die, two failed saves, then one Evade die of the two passes.
    game.state.forced_dice = &.{ 6, 6, 1, 1, 1, 4, 3 };
    try game.shoot(roaches);
    try attacker.attackModifiers(.{ .keywords = &.{.{ .anti_evade = 2 }} });
    try defender.attackModifiers(.{ .guard = .{ .evade_granted = true, .evade_fixed = 4 } });
    try game.run();
    try expectEqual(4, game.evadeTargetNumber().?);
    try expectEqual(1, game.get(roaches).damage);
    // The Roaches' Evade 5+ worsened by 2 stops at 6+.
    game.state.forced_dice = &.{ 6, 6, 1, 1, 1, 6, 5 };
    try game.shoot(roaches);
    try attacker.attackModifiers(.{ .keywords = &.{.{ .anti_evade = 2 }} });
    try defender.attackModifiers(.{ .guard = .{ .evade_granted = true } });
    try game.run();
    try expectEqual(6, game.evadeTargetNumber().?);
    try expectEqual(2, game.get(roaches).damage);
}

test "an evade_roll Reaction's +1 changes the Evade Roll it answers" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(1);
    game.state.forced_dice = &.{ 6, 6, 1, 1, 1, 4, 4 };
    try game.shoot(roaches);
    try ctx.attackModifiers(.{ .guard = .{ .evade_granted = true } });
    try game.runTo(.evade);
    try ctx.attackModifiers(.{ .guard = .{ .evade_modifier = 1 } });
    try game.run();
    try expectEqual(4, game.evadeTargetNumber().?);
    try expectEqual(0, game.get(roaches).damage);
}

test "no evade_roll window opens when no Evade Roll is made" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    game.state.forced_dice = &.{ 6, 6, 1, 1, 1 };
    try game.shoot(roaches);
    try std.testing.expectError(error.NeverReached, game.runTo(.evade));
    try expectEqual(0, game.rolled(.evade));
}

test "an attack is redirected only to a Unit its weapon could be aimed at, before the roll" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(1);
    try game.shoot(roaches);
    try expectEqual(.target_illegal, (try run(&ctx, ctx.redirectAttack(marauder))).?);
    try expectEqual(roaches, game.waiting().spec.target);
    try expectEqual(null, try run(&ctx, ctx.redirectAttack(zerglings)));
    // Two hits, and a Surge of 3 against Light sends both past the Armour Roll.
    game.state.forced_dice = &.{ 6, 6, 6 };
    try game.runTo(.armour);
    try expectEqual(.not_eligible_now, (try run(&ctx, ctx.redirectAttack(roaches))).?);
    try game.run();
    try expect(game.get(zerglings).destroyed);
    try expectEqual(0, game.get(roaches).damage);
}

/// Precision for the first weapon used against Zerglings.
fn againstZerglings(id: data.AbilityId) abilities.Ability {
    if (id != .stimpack) return abilities.ability(id);
    return .{ .kind = .passive, .answer = answerAgainstZerglings };
}

fn answerAgainstZerglings(
    _: *const Reader,
    _: abilities.Holder,
    question: *questions.Question,
) void {
    if (question.* != .weapon or question.weapon.target != zerglings) return;
    question.weapon.addKeywordOnce(.{ .precision = 2 }, .{ .source = .stimpack, .lasts = null });
}

test "a redirected attack takes its first weapon's keywords against the new target" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try carry(&game, marines, .stimpack);
    var spec = try game.shot(marines, .c_14_rifle, roaches);
    spec.effects_before = game.get(marines).effects;
    try sequence.start(&game.exec, spec);

    game.exec.state.lookup = &againstZerglings;
    try expectEqual(null, try sequence.redirect(&game.exec, zerglings));
    try expectEqual(1, game.waiting().keywords_added.len);
    try expectEqual(1, game.waiting().spec.keywords.len);
    try expectEqual(0, game.get(marines).effects.len);

    game.exec.state.lookup = &againstZerglings;
    try expectEqual(null, try sequence.redirect(&game.exec, roaches));
    try expectEqual(0, game.waiting().keywords_added.len);
}

test "with no attack waiting, nothing is changed or redirected" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(1);
    try ctx.attackModifiers(.{ .guard = .{ .tough = 2 } });
    try expectEqual(.not_eligible_now, (try run(&ctx, ctx.redirectAttack(roaches))).?);
    try expectEqual(0, game.state.resolving.len);
}

test "Damage max 1 caps each die of a weapon that deals more" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(1);
    // Three hits, a Surge of 1, two saves: one die of PIERCE 2 Damage.
    game.state.forced_dice = &.{ 6, 6, 6, 1, 6, 6 };
    try game.shootWith(marauder, .quad_k12, roaches);
    try ctx.attackModifiers(.{ .guard = .{ .damage_max = 1 } });
    try game.run();
    try expectEqual(1, game.get(roaches).damage);
}

test "attack_resolved reports the Damage, the Supply lost and a destroyed target" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(0);
    // Three hits all surged past the Armour Roll, 4 Damage each: every Roach.
    game.state.forced_dice = &.{ 6, 6, 6, 6 };
    try game.shootWith(marauder, .quad_k12, roaches);
    try ctx.attackModifiers(.{ .guard = .{ .damage_fixed = 4 } });
    try game.runTo(.resolved);
    const reader = game.reader();
    const reported = sequence.resolvedReport(&reader, game.waiting(), 0).?;
    try expectEqual(marauder, reported.unit);
    try expectEqual(roaches, reported.target);
    try expectEqual(12, reported.damage_dealt);
    try expectEqual(1, reported.supply_reduced);
    try expect(reported.destroyed);
    try game.run();
}

test "attack_resolved follows an attack that hit nothing" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    game.state.forced_dice = &.{ 1, 1 };
    try game.shoot(roaches);
    try game.runTo(.resolved);
    const reader = game.reader();
    const reported = sequence.resolvedReport(&reader, game.waiting(), 0).?;
    try expectEqual(0, reported.damage_dealt);
    try expectEqual(0, reported.supply_reduced);
    try expect(!reported.destroyed);
}

test "an INSTANT attack's casualties offer no Reactions" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(0);
    game.state.forced_dice = &.{ 6, 6, 1, 1, 1 };
    try game.shoot(roaches);
    try ctx.attackModifiers(.{ .keywords = &.{.instant} });
    try game.runTo(.damage);
    const reader = game.reader();
    try expect((try sequence.casualtySpec(&reader, game.waiting())).?.instant);
    try game.run();
}

test "R-108 Damage outside an attack takes no Armour or Evade Roll" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(0);
    try ctx.damage(roaches, 5);
    try ctx.damage(roaches, 0);
    try game.run();
    try expectEqual(0, game.rolled(.armour));
    try expectEqual(0, game.rolled(.evade));
    try expectEqual(2, game.get(roaches).models.len);
    try expectEqual(1, game.get(roaches).damage);
}

test "FAQ Combat Shield evades Damage outside an attack" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try carry(&game, marines, .combat_shield);
    var ctx = game.ctx(1);
    try ctx.damage(marines, 1);
    game.state.forced_dice = &.{6};
    try game.run();
    try expectEqual(1, game.rolled(.evade));
    try expectEqual(0, game.get(marines).damage);
}

test "Models removed before the roll no longer act, and the others still do" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try game.shootWith(roaches, .acid_saliva, marines);
    try game.exec.emit(.{ .model_removed = .{ .unit = roaches, .model = 0 } });
    // Two Roaches of 3 dice each, all misses.
    game.state.forced_dice = &.{ 1, 1, 1, 1, 1, 1 };
    try game.run();
    try expectEqual(6, game.rolled(.hit));
    try expectEqual(0, game.state.forced_dice.len);
}

fn testAbility(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .combat_shield, .mutating_carapace => .{ .kind = .passive, .answer = testAnswer },
        else => abilities.ability(id),
    };
}

/// Combat Shield grants Evade against abilities; Mutating Carapace gives +2 against Marines.
fn testAnswer(
    _: *const Reader,
    holder: abilities.Holder,
    question: *questions.Question,
) void {
    const source = switch (holder) {
        .effect => |held| held.effect.source,
        .owner, .token => return,
    };
    switch (question.*) {
        .evade_granted => |*grant| {
            if (source == .combat_shield and grant.attack_kind == .ability) grant.granted = true;
        },
        .evade_roll => |*roll| {
            if (source == .mutating_carapace and roll.attacker == marines) {
                roll.tally.addModifier(2);
            }
        },
        else => {},
    }
}

fn carry(game: *Game, unit: ids.UnitId, source: data.AbilityId) !void {
    try game.exec.emit(.{ .effect_added = .{ .unit = unit, .effect = .{
        .source = source,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
}

test "R-107 an enemy's NON-LETHAL DAMAGE is evaded die by die when Evade is granted" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(0);
    // Not granted: no roll.
    ctx.exec.state.lookup = &testAbility;
    ctx.reader.lookup = &testAbility;
    try attack_hooks.nonLethalDamageFrom(&ctx, marines, roaches, 1);
    try expectEqual(1, game.get(roaches).damage);
    try carry(&game, roaches, .combat_shield);
    // FAQ Combat Shield: Evade 5+, one die per point.
    game.state.forced_dice = &.{ 6, 1 };
    ctx.exec.state.lookup = &testAbility;
    ctx.reader.lookup = &testAbility;
    try attack_hooks.nonLethalDamageFrom(&ctx, marines, roaches, 2);
    try expectEqual(2, game.get(roaches).damage);
    try expectEqual(5, game.evadeTargetNumber().?);
    // From a friend, or from no Unit: no roll.
    ctx.exec.state.lookup = &testAbility;
    ctx.reader.lookup = &testAbility;
    try attack_hooks.nonLethalDamageFrom(&ctx, zerglings, roaches, 1);
    ctx.exec.state.lookup = &testAbility;
    ctx.reader.lookup = &testAbility;
    try attack_hooks.nonLethalDamageFrom(&ctx, null, roaches, 1);
    try expectEqual(4, game.get(roaches).damage);
    try expectEqual(2, game.rolled(.evade));
    try expectEqual(0, game.state.forced_dice.len);
}

fn evadeAgainst(reader: *const Reader, attacker: ids.UnitId, fixed: ?u8) ?u8 {
    return evade.targetNumber(reader, .{
        .defender = roaches,
        .attacker = attacker,
        .fixed = fixed,
    });
}

test "the Evade Roll asks about its attacker, and a fixed Target Number takes no modifier" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try carry(&game, roaches, .mutating_carapace);
    game.exec.state.lookup = &testAbility;
    const reader = game.reader();
    try expectEqual(3, evadeAgainst(&reader, marines, null).?);
    try expectEqual(5, evadeAgainst(&reader, marauder, null).?);
    try expectEqual(4, evadeAgainst(&reader, marines, 4).?);
}

test "a Model at Long Range stays at Long Range when an earlier Model is removed" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var spec = try game.shot(roaches, .acid_saliva, marines);
    // The third Roach is at Long Range.
    spec.long_range_models = 0b100;
    try sequence.start(&game.exec, spec);
    try game.removeFirst(roaches);
    game.state.forced_dice = &.{ 1, 1, 1, 1, 1, 1 };
    try game.run();
    try expectEqual(3, game.rolled(.hit));
    try expectEqual(3, game.rolled(.long_range_hit));
}

test "a redirected attack removes casualties seen by the Models aimed anew" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var ctx = game.ctx(1);
    var spec = try game.shot(marines, .c_14_rifle, roaches);
    spec.casualty_rule = .{ .visible_to = &.{.{ .unit = marauder, .model = 0 }} };
    try sequence.start(&game.exec, spec);
    try expectEqual(null, try run(&ctx, ctx.redirectAttack(zerglings)));
    const rule = game.waiting().spec.casualty_rule.visible_to;
    try std.testing.expectEqualSlices(Event.ModelRef, &.{.{ .unit = marines, .model = 0 }}, rule);
}

test "a target destroyed in a window takes no further rolls and no Damage" {
    for ([_]sequence.AttackResolution.Stage{ .armour, .damage }) |stage| {
        var game: Game = undefined;
        try game.init();
        defer game.deinit();
        // Two hits, the Surge Die, and for the later window two failed saves.
        game.state.forced_dice = if (stage == .armour) &.{ 6, 6, 1 } else &.{ 6, 6, 1, 1, 1 };
        try game.shoot(roaches);
        try game.runTo(stage);
        const armour_rolled = game.rolled(.armour);
        try casualties.destroy(&game.exec, roaches, &.{ 0, 1, 2 }, false);
        try game.runTo(.resolved);
        try expectEqual(armour_rolled, game.rolled(.armour));
        const reader = game.reader();
        try expectEqual(0, sequence.resolvedReport(&reader, game.waiting(), 0).?.damage_dealt);
        try game.run();
        try expectEqual(0, game.state.forced_dice.len);
    }
}

test "Attack Dice from an attack_declared Reaction go to the pool of the target it names" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var spec = try game.shot(marines, .c_14_rifle, roaches);
    spec.pools_for = &.{.{
        .target = zerglings,
        .acting_models = spec.acting_models,
        .casualty_rule = .any,
    }};
    try sequence.start(&game.exec, spec);
    var ctx = game.ctx(1);
    ctx.use = .{
        .player = 1,
        .owner = .{ .unit = zerglings },
        .ability = .stimpack,
        .acting_unit = null,
        .targets = &.{},
        .trigger = .{ .attack_declared = .{
            .unit = marines,
            .weapon = .c_14_rifle,
            .target = zerglings,
        } },
    };
    try ctx.addAttackDice(2);
    try game.run();
    var pools: std.ArrayList(u8) = .empty;
    for (game.exec.events.items) |event| {
        if (event != .attack_pools or event.attack_pools.stage != .hit) continue;
        try pools.append(game.arena.allocator(), event.attack_pools.attack);
    }
    // The C-14 Rifle's 2 dice, and 2 more at the Zerglings.
    try std.testing.expectEqualSlices(u8, &.{ 2, 4 }, pools.items);
}

test "attack_resolved reports each pool's target its own Damage" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    var spec = try game.shot(marines, .c_14_rifle, roaches);
    spec.pools_for = &.{.{
        .target = zerglings,
        .acting_models = spec.acting_models,
        .casualty_rule = .any,
    }};
    try sequence.start(&game.exec, spec);
    // The Roaches' pool misses; the Zerglings' hits twice and both saves fail.
    game.state.forced_dice = &.{ 1, 1, 1, 6, 6, 1, 1 };
    try game.runTo(.resolved);
    try expect(game.get(zerglings).destroyed);
    const reader = game.reader();
    const reported = sequence.resolvedReport(&reader, game.waiting(), 0).?;
    try expectEqual(0, reported.damage_dealt);
    try expect(!reported.destroyed);
    const second = sequence.resolvedReport(&reader, game.waiting(), 1).?;
    try expectEqual(zerglings, second.target);
    try expectEqual(2, second.damage_dealt);
    try expect(second.destroyed);
    try game.run();
}

test "a spotter's Models are found again after one of them is removed" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    const units = try game.arena.allocator().dupe(Unit, game.state.public.units);
    units[marauder - 1] = try game.unit(marauder, 0, .marauder, 2, 1200);
    game.state.public.units = units;
    var spec = try game.shot(marines, .c_14_rifle, roaches);
    spec.casualty_rule = .{ .visible_to = &.{.{ .unit = marauder, .model = 1 }} };
    try sequence.start(&game.exec, spec);
    try game.removeFirst(marauder);
    // Two hits, the Surge Die, two failed saves.
    game.state.forced_dice = &.{ 6, 6, 1, 1, 1 };
    try game.runTo(.damage);
    const reader = game.reader();
    const removal = (try sequence.casualtySpec(&reader, game.waiting())).?;
    const seen = &[_]Event.ModelRef{.{ .unit = marauder, .model = 0 }};
    try std.testing.expectEqualSlices(Event.ModelRef, seen, removal.rule.visible_to);
    try game.run();
    try expectEqual(2, game.get(roaches).damage);
}

test "R-130 Combat Shield evades HITS" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    try carry(&game, marines, .combat_shield);
    var ctx = game.ctx(1);
    try ctx.hits(.{ .unit = marines, .count = 1, .damage = 1 });
    // The Armour Roll fails, the Evade Roll succeeds.
    game.state.forced_dice = &.{ 1, 6 };
    try game.run();
    try expectEqual(1, game.rolled(.evade));
    try expectEqual(0, game.get(marines).damage);
}

test "R-130 Combat Shield: IMPACT yes, a Ranged Attack and a friend's Damage no" {
    var game: Game = undefined;
    try game.init();
    defer game.deinit();
    const reader = game.reader();
    var attack: evade.Attack = .{ .attacker = roaches, .target = marines, .kind = .impact };
    try expect(!evade.granted(&reader, attack));
    try carry(&game, marines, .combat_shield);
    const shielded = game.reader();
    try expect(evade.granted(&shielded, attack));
    attack.kind = .ranged;
    try expect(!evade.granted(&shielded, attack));
    attack.kind = .impact;
    attack.attacker = marauder;
    try expect(!evade.granted(&shielded, attack));
}
