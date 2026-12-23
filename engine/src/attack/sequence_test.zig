//! The attack sequence with forced dice: `start`, then the Resolutions resumed as `step` would.
//! Here because `Exec` is not part of the engine's public interface.

const std = @import("std");
const stack = @import("../decision_stack.zig");
const data = @import("data");
const content = @import("../content.zig");
const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const sequence = @import("sequence.zig");
const casualties = @import("casualties.zig");
const Battlefield = @import("../battlefield.zig").Battlefield;
const DicePurpose = @import("../event.zig").DicePurpose;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const Model = @import("../unit.zig").Model;
const Point = @import("../geometry.zig").Point;
const Terrain = @typeInfo(@FieldType(Battlefield, "terrain")).pointer.child;

const Game = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,
    /// What casualty removal was given, pool by pool.
    removals: std.ArrayList(casualties.CasualtySpec),

    fn init(game: *Game) void {
        game.arena = .init(std.testing.allocator);
        game.removals = .empty;
        game.state = .{
            .seed = 0,
            .prng = .init(0),
            .public = .{
                .rules_version = .current,
                .round = 1,
                .phase = .assault,
                .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
                .units = &.{},
                .decisions = &.{},
            },
        };
        game.exec = Exec.init(game.arena.allocator(), &game.state);
    }

    fn deinit(game: *Game) void {
        game.arena.deinit();
    }

    /// A deployed Unit in a column from `at`, 1.5" apart. Ids count up from 1.
    fn unit(
        game: *Game,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        model_count: u8,
        at: Point,
    ) !ids.UnitId {
        const arena = game.arena.allocator();
        const models = try arena.alloc(Model, model_count);
        for (models, 0..) |*model, index| model.* = .{
            .position = .{ .x = at.x, .y = at.y + @as(i32, @intCast(index)) * 150 },
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        };
        const held = game.state.public.units;
        const units = try arena.alloc(Unit, held.len + 1);
        @memcpy(units[0..held.len], held);
        const id: ids.UnitId = @intCast(units.len);
        units[held.len] = .{
            .id = id,
            .owner = owner,
            .profile = profile,
            .deployed = true,
            .models = models,
        };
        game.state.public.units = units;
        return id;
    }

    fn change(game: *Game, id: ids.UnitId) *Unit {
        const units: []Unit = @constCast(game.state.public.units);
        return &units[id - 1];
    }

    fn actors(game: *Game, id: ids.UnitId) ![]const Event.ModelRef {
        const count = game.change(id).models.len;
        const refs = try game.arena.allocator().alloc(Event.ModelRef, count);
        for (refs, 0..) |*ref, index| ref.* = .{ .unit = id, .model = @intCast(index) };
        return refs;
    }

    /// A weapon printed on the Unit's card.
    fn weaponId(game: *Game, id: ids.UnitId, index: u8) data.WeaponId {
        const profile = content.unitProfile(.current, game.change(id).profile);
        return profile.weapons[index].id;
    }

    /// A Ranged Attack with the first weapon by every Model.
    fn shot(game: *Game, attacker: ids.UnitId, target: ids.UnitId) !sequence.AttackSpec {
        return .{
            .attacker = attacker,
            .weapon = game.weaponId(attacker, 0),
            .target = target,
            .phase = .assault,
            .acting_models = try game.actors(attacker),
            .long_range_models = 0,
            .casualty_rule = .any,
        };
    }

    /// Runs the attack to its end with these faces, which it must use up.
    fn attack(game: *Game, spec: sequence.AttackSpec, faces: []const Event.DieFace) !void {
        game.state.forced_dice = faces;
        try sequence.start(&game.exec, spec);
        try game.run();
        try std.testing.expectEqual(0, game.state.forced_dice.len);
    }

    fn resumeTop(game: *Game) !void {
        var resolution = stack.next(&game.exec).?;
        const waiting = &resolution.kind.attack;
        if (waiting.stage == .damage) {
            const reader = game.exec.reader();
            if (try sequence.casualtySpec(&reader, waiting)) |removal| {
                try game.removals.append(game.arena.allocator(), removal);
            }
        }
        try sequence.@"resume"(&game.exec, waiting);
    }

    fn removeDefault(game: *Game) !void {
        const asked = game.state.public.decisionTop().?.casualties;
        const refused = try casualties.handleRemove(&game.exec, asked.player, asked.default);
        try std.testing.expectEqual(null, refused);
    }

    fn run(game: *Game) !void {
        for (0..64) |_| {
            if (game.state.resolving.len == 0) return;
            const top = game.state.resolving[game.state.resolving.len - 1];
            if (top.kind == .casualties) try game.removeDefault() else try game.resumeTop();
        }
        return error.AttackNeverEnded;
    }

    /// The dice of each roll made for `purpose`, in order.
    fn expectRolls(game: *Game, purpose: DicePurpose, expected: []const usize) !void {
        var counts: std.ArrayList(usize) = .empty;
        for (game.exec.events.items) |event| {
            if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
            try counts.append(game.arena.allocator(), event.dice_rolled.results.len);
        }
        try std.testing.expectEqualSlices(usize, expected, counts.items);
    }

    fn targetNumber(game: *Game, purpose: DicePurpose) ?u4 {
        for (game.exec.events.items) |event| {
            if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
            return event.dice_rolled.target_number;
        }
        return null;
    }
};

fn grant(source: data.AbilityId, keyword: effect.WeaponKeyword) effect.Effect {
    return .{
        .source = source,
        .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = keyword } },
    };
}

test "rules p12: Marauders against engaged Roaches deal 4 Damage" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauders = try game.unit(0, .marauder, 2, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    _ = try game.unit(0, .marine, 1, .{ .x = 1950, .y = 1000 });
    // 5 of 6 hit; a Surge D3 of 2; 3 Armour dice with 2 saves; 1 of 3 Evaded.
    try game.attack(try game.shot(marauders, roaches), &.{
        3, 4, 5, 6, 3, 1, 3, 3, 3, 2, 5, 1, 1,
    });
    try game.expectRolls(.armour, &.{3});
    try game.expectRolls(.evade, &.{3});
    try std.testing.expectEqual(1, game.removals.items.len);
    try std.testing.expectEqual(4, game.removals.items[0].total_damage);
}

test "R-219 no Surge Die against a target without the Surge tag" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const marines = try game.unit(1, .marine, 3, .{ .x = 1800, .y = 1000 });
    // 3 hits, then straight to 3 Armour dice with no saves failed.
    try game.attack(try game.shot(marauder, marines), &.{ 6, 6, 6, 6, 6, 6 });
    try game.expectRolls(.surge, &.{});
    try game.expectRolls(.armour, &.{3});
}

test "the Damage Marker adds to Total Damage, and CONCENTRATED FIRE caps the removals" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.change(roaches).damage = 3;
    game.change(marauder).effects = &.{grant(.stimpack, .{ .concentrated_fire = 2 })};
    var spec = try game.shot(marauder, roaches);
    spec.hits = .{ .count = 2, .damage = 2 };
    try game.attack(spec, &.{ 1, 1 });
    try std.testing.expectEqual(7, game.removals.items[0].total_damage);
    // HITS are not an attack with the weapon.
    try std.testing.expectEqual(null, game.removals.items[0].removable_max);
    spec.hits = null;
    try game.attack(spec, &.{ 6, 6, 6, 1 });
    try std.testing.expectEqual(2, game.removals.items[1].removable_max);
}

test "a natural 1 fails at 2+, and PRECISION moves misses before Surge" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.change(marauder).effects = &.{
        grant(.stimpack, .{ .precision = 3 }),
        .{
            .source = .wild_mutation,
            .kind = .{ .buff = .{ .characteristic = .hit, .amount = 5 } },
        },
    };
    // Three 1s all miss at 2+; PRECISION (3) moves them; a Surge D3 of 3 takes all of them.
    try game.attack(try game.shot(marauder, roaches), &.{ 1, 1, 1, 6 });
    try std.testing.expectEqual(2, game.targetNumber(.hit).?);
    try game.expectRolls(.armour, &.{});
    try std.testing.expectEqual(6, game.removals.items[0].total_damage);
}

test "Evade rolls against Surge dice, and ANTI-EVADE stops at 6+" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.change(roaches).statuses.hidden = true;
    game.change(marauder).effects = &.{grant(.stimpack, .{ .anti_evade = 3 })};
    // 3 hits, all surged; the HIDDEN Roaches still roll them as Evade.
    try game.attack(try game.shot(marauder, roaches), &.{ 3, 3, 3, 6, 6, 5, 1 });
    try std.testing.expectEqual(6, game.targetNumber(.evade).?);
    try game.expectRolls(.evade, &.{3});
    try std.testing.expectEqual(4, game.removals.items[0].total_damage);
}

test "Long Range Models roll apart, at -1 to hit" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauders = try game.unit(0, .marauder, 2, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 2500, .y = 1000 });
    var spec = try game.shot(marauders, roaches);
    spec.long_range_models = 0b10;
    try game.attack(spec, &.{ 1, 1, 1, 3, 3, 3, 1 });
    try game.expectRolls(.hit, &.{3});
    try game.expectRolls(.long_range_hit, &.{3});
    try std.testing.expectEqual(4, game.targetNumber(.long_range_hit).?);
    try std.testing.expectEqual(0, game.removals.items.len);
}

test "LOCKED IN and BURST FIRE add dice per Model" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauders = try game.unit(0, .marauder, 2, .{ .x = 1000, .y = 1000 });
    const roach = try game.unit(1, .roach, 1, .{ .x = 1720, .y = 1000 });
    game.change(roach).statuses.stationary = true;
    const burst: effect.WeaponKeyword =
        .{ .burst_fire = .{ .range_inches = 6, .rate_of_attack = 2 } };
    game.change(marauders).effects = &.{
        grant(.stimpack, .{ .locked_in = 1 }),
        grant(.wild_mutation, burst),
    };
    // Only the first Marauder is within 6": 6 dice from it and 4 from the other.
    const misses: [11]Event.DieFace = @splat(1);
    try game.attack(try game.shot(marauders, roach), &misses);
    try game.expectRolls(.hit, &.{10});
}

test "IMPACT starts at the Armour Roll with the dice the charger allocated (rules p22)" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const zerglings = try game.unit(0, .zergling, 6, .{ .x = 1000, .y = 1000 });
    const marines = try game.unit(1, .marine, 3, .{ .x = 1800, .y = 1000 });
    var spec = try game.shot(zerglings, marines);
    spec.phase = .combat;
    spec.impact = .{ .dice = 5, .target_number = 5 };
    // 4 of 5 Impact hits, 2 failed Armour Rolls.
    try game.attack(spec, &.{ 5, 5, 6, 6, 1, 6, 6, 1, 1 });
    try game.expectRolls(.surge, &.{});
    try game.expectRolls(.evade, &.{});
    try std.testing.expectEqual(2, game.removals.items[0].total_damage);
    // A HIDDEN Unit is immune.
    game.change(marines).statuses.hidden = true;
    try game.attack(spec, &.{});
}

test "R-068 a split Batch shares PRECISION between its pools" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauders = try game.unit(0, .marauder, 2, .{ .x = 1000, .y = 1000 });
    const first = try game.unit(1, .roach, 3, .{ .x = 1200, .y = 1000 });
    const second = try game.unit(1, .roach, 3, .{ .x = 1200, .y = 1600 });
    game.change(marauders).effects = &.{grant(.stimpack, .{ .precision = 3 })};
    const both = try game.actors(marauders);
    var spec = try game.shot(marauders, first);
    spec.weapon = game.weaponId(marauders, 1);
    spec.phase = .combat;
    spec.acting_models = both[0..1];
    spec.pools_for = &.{
        .{ .target = second, .acting_models = both[1..], .casualty_rule = .engaged },
    };
    // All 4 miss: 2 of the PRECISION go to the first pool and 1 to the second.
    try game.attack(spec, &.{ 1, 1, 1, 1, 1, 1, 1 });
    try game.expectRolls(.armour, &.{ 2, 1 });
    try std.testing.expectEqual(2, game.removals.items.len);
    try std.testing.expectEqual(second, game.removals.items[1].unit);
}

test "Reactions change the dice before the roll and the Total Damage after it" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.state.forced_dice = &.{ 6, 6, 1, 1 };
    try sequence.start(&game.exec, try game.shot(marauder, roaches));
    try sequence.addAttackDice(&game.exec, -1, null);
    // To the `damage_total` window: roll to hit, then Armour.
    try game.resumeTop();
    try game.resumeTop();
    try game.expectRolls(.hit, &.{2});
    try sequence.reducePendingDamage(&game.exec, 1);
    try game.run();
    // 1 surged and 1 failed save, 2 Damage each, less 1.
    try std.testing.expectEqual(3, game.removals.items[0].total_damage);
}

test "HIGH GROUND Cover grants Evade against a Ranged Attack from below" {
    const platform: Terrain = .{ .kind = .platform, .size = 3, .footprint = &.{
        .{ .x = 1600, .y = 800 },
        .{ .x = 2200, .y = 800 },
        .{ .x = 2200, .y = 1400 },
        .{ .x = 1600, .y = 1400 },
    } };
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    game.state.public.map.terrain = &.{platform};
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roach = try game.unit(1, .roach, 1, .{ .x = 1700, .y = 1000 });
    try game.attack(try game.shot(marauder, roach), &.{ 3, 1, 1, 1, 1 });
    try game.expectRolls(.evade, &.{1});
}

test "R-083 dice removed before the roll are the Long Range ones first" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauders = try game.unit(0, .marauder, 2, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 2500, .y = 1000 });
    var spec = try game.shot(marauders, roaches);
    spec.long_range_models = 0b10;
    game.state.forced_dice = &.{ 1, 1, 1, 1, 1 };
    try sequence.start(&game.exec, spec);
    try sequence.addAttackDice(&game.exec, -2, null);
    try game.run();
    try game.expectRolls(.hit, &.{3});
    try game.expectRolls(.long_range_hit, &.{1});
}

test "rules 3.4: Long Range and ANTI-EVADE join the other modifiers before the one clamp" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 2500, .y = 1000 });
    // Hit 3+ with +2 is 1+; at Long Range 2+. Evade 5+ with +4 is 1+; ANTI-EVADE (1) 2+.
    game.change(marauder).effects = &.{
        .{
            .source = .wild_mutation,
            .kind = .{ .buff = .{ .characteristic = .hit, .amount = 2 } },
        },
        grant(.stimpack, .{ .anti_evade = 1 }),
    };
    game.change(roaches).effects = &.{.{
        .source = .wild_mutation,
        .kind = .{ .buff = .{ .characteristic = .evade, .amount = 4 } },
    }};
    game.change(roaches).statuses.hidden = true;
    var spec = try game.shot(marauder, roaches);
    spec.long_range_models = 1;
    try game.attack(spec, &.{ 2, 2, 2, 6, 6, 6, 6 });
    try std.testing.expectEqual(2, game.targetNumber(.long_range_hit).?);
    try std.testing.expectEqual(2, game.targetNumber(.evade).?);
}

test "TOUGH turns failed Armour Rolls into successes and DODGE holds back Surge" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.change(roaches).effects = &.{
        .{ .source = .stimpack, .kind = .{ .tough = 1 } },
        .{ .source = .wild_mutation, .kind = .{ .dodge = 2 } },
    };
    // 3 hits; a Surge of 3 less DODGE (2) moves 1; both Armour Rolls fail, TOUGH saves one.
    try game.attack(try game.shot(marauder, roaches), &.{ 6, 6, 6, 6, 1, 1 });
    try game.expectRolls(.armour, &.{2});
    try std.testing.expectEqual(4, game.removals.items[0].total_damage);
}

test "INDIRECT FIRE kills what no attacker sees, and INSTANT reaches casualty removal" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    game.state.public.map.terrain = &.{.{ .kind = .wall, .size = 5, .footprint = &.{
        .{ .x = 1400, .y = 0 },
        .{ .x = 1450, .y = 0 },
        .{ .x = 1450, .y = 3000 },
        .{ .x = 1400, .y = 3000 },
    } }};
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.change(marauder).effects = &.{
        grant(.stimpack, .indirect_fire),
        grant(.wild_mutation, .instant),
    };
    var spec = try game.shot(marauder, roaches);
    spec.casualty_rule = .{ .visible_to = spec.acting_models };
    // 3 hits all surged, none Evaded: 6 Damage kills one Roach behind the wall.
    try game.attack(spec, &.{ 6, 6, 6, 6, 1, 1, 1 });
    try std.testing.expect(game.removals.items[0].instant);
    try std.testing.expectEqual(2, game.change(roaches).models.len);
}

test "casualties are seen from every Model of the attacker, or from the spotter (R-058)" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauders = try game.unit(0, .marauder, 2, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    const spotter = try game.unit(0, .marine, 2, .{ .x = 1000, .y = 1600 });
    var spec = try game.shot(marauders, roaches);
    spec.acting_models = spec.acting_models[0..1];
    spec.casualty_rule = .{ .visible_to = spec.acting_models };
    try game.attack(spec, &.{ 6, 6, 6, 1 });
    try std.testing.expectEqual(2, game.removals.items[0].rule.visible_to.len);
    spec.casualty_rule = .{ .visible_to = &.{.{ .unit = spotter, .model = 1 }} };
    try game.attack(spec, &.{ 6, 6, 6, 1 });
    try std.testing.expectEqual(spotter, game.removals.items[1].rule.visible_to[0].unit);
    try std.testing.expectEqual(1, game.removals.items[1].rule.visible_to.len);
}

test "an attacker with no Models left removes nothing it would have had to see" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    var spec = try game.shot(marauder, roaches);
    spec.casualty_rule = .{ .visible_to = spec.acting_models };
    game.state.forced_dice = &.{ 6, 6, 6, 6 };
    try sequence.start(&game.exec, spec);
    try game.resumeTop();
    game.change(marauder).destroyed = true;
    try game.run();
    try std.testing.expectEqual(0, game.removals.items.len);
    try std.testing.expectEqual(3, game.change(roaches).models.len);
}

test "a reduction made before the first pool opens is kept" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.state.forced_dice = &.{ 6, 6, 6, 6 };
    try sequence.start(&game.exec, try game.shot(marauder, roaches));
    try sequence.reducePendingDamage(&game.exec, 1);
    try game.run();
    try std.testing.expectEqual(5, game.removals.items[0].total_damage);
}

test "CONCENTRATED FIRE caps the removals of every pool of a split Batch" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauders = try game.unit(0, .marauder, 2, .{ .x = 1000, .y = 1000 });
    const first = try game.unit(1, .roach, 3, .{ .x = 1200, .y = 1000 });
    const second = try game.unit(1, .roach, 3, .{ .x = 1200, .y = 1600 });
    const both = try game.actors(marauders);
    var spec = try game.shot(marauders, first);
    spec.weapon = game.weaponId(marauders, 1);
    spec.phase = .combat;
    spec.acting_models = both[0..1];
    spec.pools_for = &.{
        .{ .target = second, .acting_models = both[1..], .casualty_rule = .engaged },
    };
    game.change(marauders).effects = &.{grant(.stimpack, .{ .concentrated_fire = 1 })};
    try game.attack(spec, &.{ 6, 6, 6, 6, 1, 1, 1, 1 });
    try std.testing.expectEqual(1, game.removals.items[0].removable_max);
    try std.testing.expectEqual(1, game.removals.items[1].removable_max);
}

test "dice past the limit of one roll are not rolled" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauders = try game.unit(0, .marauder, 2, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.change(marauders).effects = &.{.{
        .source = .wild_mutation,
        .kind = .{ .buff = .{ .characteristic = .rate_of_attack, .amount = 200 } },
    }};
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try sequence.start(&game.exec, try game.shot(marauders, roaches));
    try game.resumeTop();
    try game.expectRolls(.hit, &.{sequence.hit_dice_count_max});
}

test "reductions take the Damage Marker down with the new Damage" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marine = try game.unit(0, .marine, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.change(roaches).damage = 3;
    var spec = try game.shot(marine, roaches);
    spec.hits = .{ .count = 1, .damage = 1 };
    game.state.forced_dice = &.{1};
    try sequence.start(&game.exec, spec);
    try sequence.reducePendingDamage(&game.exec, 4);
    try game.run();
    try std.testing.expectEqual(0, game.removals.items[0].total_damage);
    try std.testing.expectEqual(0, game.change(roaches).damage);
}

test "R-087 DODGE gained in the Armour Roll window takes moved dice back" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marauder = try game.unit(0, .marauder, 1, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    // 3 hits, all surged past the Armour Roll.
    game.state.forced_dice = &.{ 6, 6, 6, 6, 6, 6 };
    try sequence.start(&game.exec, try game.shot(marauder, roaches));
    try game.resumeTop();
    game.change(roaches).effects = &.{.{ .source = .stimpack, .kind = .{ .dodge = 2 } }};
    try game.run();
    try game.expectRolls(.armour, &.{2});
    // Both saved: the one die still moved deals 2.
    try std.testing.expectEqual(2, game.removals.items[0].total_damage);
}

test "an attack whose weapon was lost with its Specialist rolls nothing" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marines = try game.unit(0, .marine, 2, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1800, .y = 1000 });
    game.change(marines).upgrades = &.{ .agg_12, .bayonet };
    var spec = try game.shot(marines, roaches);
    // The AGG-12; the Bayonet moves into its slot when the last Model is removed.
    spec.weapon = .agg_12;
    try sequence.start(&game.exec, spec);
    try game.exec.emit(.{ .model_removed = .{ .unit = marines, .model = 1 } });
    try game.run();
    try game.expectRolls(.hit, &.{});
}

test "an attack keeps its weapon when a lost Specialist moves it to an earlier slot" {
    var game: Game = undefined;
    game.init();
    defer game.deinit();
    const marines = try game.unit(0, .marine, 2, .{ .x = 1000, .y = 1000 });
    const roaches = try game.unit(1, .roach, 3, .{ .x = 1200, .y = 1000 });
    game.change(marines).upgrades = &.{ .agg_12, .bayonet };
    var spec = try game.shot(marines, roaches);
    spec.weapon = .bayonet;
    spec.phase = .combat;
    spec.acting_models = spec.acting_models[0..1];
    const misses: [8]Event.DieFace = @splat(1);
    game.state.forced_dice = &misses;
    try sequence.start(&game.exec, spec);
    try game.exec.emit(.{ .model_removed = .{ .unit = marines, .model = 1 } });
    try game.run();
    try std.testing.expect(game.state.forced_dice.len < misses.len);
}
