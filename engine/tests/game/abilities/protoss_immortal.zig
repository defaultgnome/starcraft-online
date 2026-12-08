//! Game tests: the abilities of `abilities/protoss/immortal.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const protoss_support = @import("protoss_support.zig");
const Shot = protoss_support.Shot;
const keywordsOf = protoss_support.keywordsOf;
const open_ground = protoss_support.open_ground;
const shield = protoss_support.shield;
const valueOf = protoss_support.valueOf;

/// What a Praetor Guard takes from a Marine, with its first Armour Roll of the Round `spent`.
fn praetorDamage(spent: bool, instant: bool) !u16 {
    var shot = try Shot.init(.praetor_guard, &.{}, .marine);
    defer shot.deinit();
    try shot.s.deal(0, &.{});
    if (spent) try shot.s.apply(.{ .effect_added = .{ .unit = Shot.target, .effect = .{
        .source = .shield_overcharge,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    if (instant) try shot.s.apply(.{ .effect_added = .{ .unit = shot.attacker, .effect = .{
        .source = .ancient_pride,
        .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .instant } },
    } } });
    try shot.fire(0);
    try shot.declineAll();
    return shot.damageOf(Shot.target);
}

test "Improved Barrier: a SHIELDED Immortal takes at most 1 Damage per die" {
    var plain = try Shot.init(.immortal, &.{}, .marauder);
    defer plain.deinit();
    try shield(&plain.s, Shot.target);
    try plain.fire(0);
    try plain.declineAll();

    var shot = try Shot.init(.immortal, &.{}, .marauder);
    defer shot.deinit();
    try shield(&shot.s, Shot.target);
    try shot.fire(0);
    try expect((try shot.react(Shot.target, .improved_barrier)) == .accepted);
    try shot.declineAll();
    try expect(shot.damageOf(Shot.target) > 0);
    try expectEqual(plain.damageOf(Shot.target), 2 * shot.damageOf(Shot.target));
}

test "Improved Barrier is not offered without SHIELDED" {
    var shot = try Shot.init(.immortal, &.{}, .marauder);
    defer shot.deinit();
    try shot.fire(0);
    try expect(!try shot.offered(.improved_barrier));
}

test "Shield Overcharge: TOUGH (2) for one Armour Roll of a SHIELDED Immortal" {
    var plain = try Shot.init(.immortal, &.{.shield_overcharge}, .marine);
    defer plain.deinit();
    try shield(&plain.s, Shot.target);
    try plain.fire(0);
    try plain.declineAll();

    var shot = try Shot.init(.immortal, &.{.shield_overcharge}, .marine);
    defer shot.deinit();
    try shield(&shot.s, Shot.target);
    try shot.fire(0);
    try shot.declineUntil(.shield_overcharge_reaction);
    try expect((try shot.react(Shot.target, .shield_overcharge_reaction)) == .accepted);
    try shot.declineAll();
    try expectEqual(plain.damageOf(Shot.target) - 2, shot.damageOf(Shot.target));
}

test "Shield Overcharge: the Praetor Guard has TOUGH (2) on its first Armour Roll each Round" {
    const without = try praetorDamage(true, false);
    try expectEqual(without - 2, try praetorDamage(false, false));
}

test "Shield Overcharge is no Reaction: it works against an INSTANT weapon" {
    const without = try praetorDamage(true, true);
    try expectEqual(without - 2, try praetorDamage(false, true));
}

test "Shield Overcharge is spent by the first Armour Roll" {
    var shot = try Shot.init(.praetor_guard, &.{}, .marine);
    defer shot.deinit();
    try shot.fire(0);
    try shot.declineAll();
    var spent = false;
    for (shot.s.unitOf(Shot.target).effects) |held| {
        if (held.source == .shield_overcharge) spent = true;
    }
    try expect(spent);
}

test "Shield Overcharge counts a roll whose dice DODGE brought back" {
    var shot = try Shot.init(.praetor_guard, &.{}, .marine);
    defer shot.deinit();
    // Two of six hit, and a Surge of 3 sends both past the Armour Roll.
    try shot.s.forceDice(&.{ 6, 6, 1, 1, 1, 1, 6, 1, 1 });
    try expect((try shot.send(1, .{ .ranged_attack = .{
        .unit = shot.attacker,
        .weapon = 0,
        .target = Shot.target,
    } })) == .accepted);
    try shot.declineUntil(.guardian_shell);
    try expect((try shot.react(Shot.target, .guardian_shell)) == .accepted);
    try shot.declineAll();
    try expectEqual(2, shot.rolled(.armour));
    try expectEqual(0, shot.damageOf(Shot.target));
}

test "For the Ancients: PRECISION (1) at targets more than 8 inches away" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const immortal = try s.put(0, .immortal, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.for_the_ancients},
    });
    const near = try s.put(1, .marine, .{ .at = &.{at(1600, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(2200, 1000)} });
    const gun = .left_photon_disruptor;
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, gun, near), .precision));
    try expectEqual(1, valueOf(try keywordsOf(&s, immortal, gun, far), .precision));
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, .stomp, far), .precision));
}

test "Fury Unyielding: CRITICAL HIT (1) when both are within 3 inches of one marker" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const immortal = try s.put(0, .immortal, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.fury_unyielding},
    });
    const contesting = try s.put(1, .marine, .{ .at = &.{at(1600, 1000)} });
    const outside = try s.put(1, .marine, .{ .at = &.{at(2400, 1000)} });
    for (0..s.view().markers.len) |index| s.marker(@intCast(index), .{
        .position = at(4000, 2800),
    });
    s.marker(0, .{ .position = at(1300, 1000) });
    // A second marker the far Marine alone is near.
    s.marker(1, .{ .position = at(2600, 1000) });
    const gun = .left_photon_disruptor;
    const critical = .critical_hit;
    try expectEqual(1, valueOf(try keywordsOf(&s, immortal, gun, contesting), critical));
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, gun, outside), critical));
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, .stomp, contesting), critical));
    s.marker(0, .{ .position = at(1300, 1000), .on_battlefield = false });
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, gun, contesting), critical));
}
