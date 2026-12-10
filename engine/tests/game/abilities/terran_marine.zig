//! Game tests: the abilities of `abilities/terran/marine.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const terran_support = @import("terran_support.zig");
const accepted = terran_support.accepted;
const begin = terran_support.begin;
const command_post = terran_support.command_post;
const ones = terran_support.ones;
const open_ground = terran_support.open_ground;
const radius = terran_support.radius;
const rolled = terran_support.rolled;
const sixes = terran_support.sixes;
const stats = terran_support.stats;
const table = terran_support.table;

/// Marines with Combat Shield, used or not in the Movement Phase, and an enemy beside them.
const Shielded = struct {
    s: GameScenario,
    marines: engine.UnitId,
    enemy: engine.UnitId,

    fn init(profile: data.UnitProfileId, used: bool) !Shielded {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const marines = try s.put(0, .marine, .{ .at = &.{
            at(1000, 1000), at(1000, 1150),
        }, .upgrades = &.{.combat_shield} });
        const enemy = try s.put(1, profile, .{ .at = &.{at(1130, 1000)} });
        try s.deal(0, &.{command_post});
        try s.activation(.movement, 0);
        if (used) {
            _ = try accepted(&s, 0, .{ .use_ability = .{
                .unit = marines,
                .owner = .{ .unit = marines },
                .ability = .combat_shield,
                .targets = &.{},
                .payment = &.{0},
            } });
        }
        return .{ .s = s, .marines = marines, .enemy = enemy };
    }
};

fn evadeDiceInCloseCombat(used: bool) !usize {
    var game = try Shielded.init(.zergling, used);
    defer game.s.deinit();
    game.s.clearPending();
    try game.s.activation(.combat, 1);
    try game.s.forceDice(&(sixes[0..2].* ++ ones[0..12].*));
    const events = try accepted(&game.s, 1, .{ .close_combat_attack = .{
        .unit = game.enemy,
        .weapon = 0,
        .target = game.marines,
    } });
    return rolled(events, .evade);
}

fn placedFrom(
    unit: engine.UnitId,
    from: engine.UnitId,
    enabler: engine.UnitId,
    to: Point,
) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .to = to,
        .via = .{ .place_from = .{ .unit = from, .enabler = .{ .unit = enabler } } },
    } };
}

fn antiEvadeOf(s: *GameScenario, marines: engine.UnitId, slot: u8, target: engine.UnitId) !u8 {
    const reader = s.reader();
    const upgrades = reader.unit(marines).upgrades;
    const carried = engine.rules.loadout.loadout(reader.profile(marines), upgrades, 1);
    const held = &carried.weapons[slot];
    const found = try engine.rules.characteristics.weapon(&reader, marines, held, target);
    for (found.keywords) |keyword| {
        if (keyword == .anti_evade) return keyword.anti_evade;
    }
    return 0;
}

test "Grenades - Frag: the C-14 Rifle's S Dice is D6 against a target Within 8 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.unit(0, .marine, 1, &.{.grenades_frag});
    try s.place(marine, &.{at(1000, 1000)});
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1700, 1000)} });
    try expectEqual(.d6, (try stats(&s, marine, .c_14_rifle, enemy)).surge_dice.?);
    try expect((try stats(&s, marine, .strike, enemy)).surge_dice != .d6);
    try s.place(enemy, &.{at(2100, 1000)});
    try expectEqual(.d3, (try stats(&s, marine, .c_14_rifle, enemy)).surge_dice.?);
    const raider = try s.put(0, .raynors_raider, .{ .at = &.{at(1500, 1000)} });
    try expectEqual(.d6, (try stats(&s, raider, .c_14_rifle, enemy)).surge_dice.?);
}

test "Combat Shield: an Evade Roll against a Close Combat Attack" {
    try expectEqual(0, try evadeDiceInCloseCombat(false));
    try expect(try evadeDiceInCloseCombat(true) > 0);
}

test "Rapid Reinforcements: PLACE (10) from a Friendly Unit; the Activation ends" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    const marine = try s.put(0, .marine, .{ .at = &.{at(1500, 1500)} });
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    // 8 inches from the Base's edge at (1500, 2500).
    _ = try s.put(1, .marine, .{ .at = &.{at(1500 + 800 + 2 * radius, 2500)} });
    const far = try s.command(0, placedFrom(raiders, marine, raiders, at(1500, 499)));
    try expectEqual(.target_out_of_range, far.rejected);
    const near = try s.command(0, placedFrom(raiders, marine, raiders, at(1500, 2500)));
    try expectEqual(.deploy_refused, near.rejected);
    const placed = try s.command(0, placedFrom(raiders, marine, raiders, at(1500, 500)));
    try expect(placed == .accepted);
    try expectEqual(at(1500, 500), s.unitOf(raiders).models[0].position);
    try expectEqual(.movement, s.unitOf(raiders).activated_in.?);
}

test "Rapid Reinforcements is for the Raiders alone: no other Unit PLACEs from them" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    const raiders = try s.put(0, .raynors_raider, .{ .at = &.{at(1500, 1500)} });
    const marine = try s.unit(0, .marine, 1, &.{});
    const result = try s.command(0, placedFrom(marine, raiders, raiders, at(1500, 1000)));
    try expectEqual(.not_eligible_now, result.rejected);
}

test "FAQ Rapid Reinforcements: never PLACE from a Structure" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    const structure = try s.put(0, .bile_launcher, .{ .at = &.{at(1500, 1500)} });
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    const result = try s.command(0, placedFrom(raiders, structure, raiders, at(1500, 1000)));
    try expectEqual(.target_illegal, result.rejected);
}

test "D15 Rapid Reinforcements: never PLACE from a Structure card either" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    const turret = try s.put(0, .auto_turret, .{ .at = &.{at(1500, 1500)} });
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    const result = try s.command(0, placedFrom(raiders, turret, raiders, at(1500, 1000)));
    try expectEqual(.target_illegal, result.rejected);
}

test "Slugthrower: the C-14 Rifle gains ANTI-EVADE (1) against a target within 8 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.slugthrower},
    });
    const plain = try s.put(0, .marine, .{ .at = &.{at(1000, 1200)} });
    const near = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    const far = try s.put(1, .marauder, .{ .at = &.{at(2400, 1000)} });
    try expectEqual(1, try antiEvadeOf(&s, marines, 0, near));
    try expectEqual(0, try antiEvadeOf(&s, marines, 0, far));
    // Strike is not the C-14 Rifle.
    try expectEqual(0, try antiEvadeOf(&s, marines, 1, near));
    try expectEqual(0, try antiEvadeOf(&s, plain, 0, near));
}
