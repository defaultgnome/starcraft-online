//! Game tests: the abilities of `abilities/terran/medic.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const terran_support = @import("terran_support.zig");
const beginBoostTurn = terran_support.beginBoostTurn;
const damageOf = terran_support.damageOf;
const damaged = terran_support.damaged;
const movementTurn = terran_support.movementTurn;
const open_ground = terran_support.open_ground;
const seat = terran_support.seat;
const stats = terran_support.stats;

const Shot = struct {
    /// Total Damage on the Marauders after the attack.
    damage: u16,
    /// Whether a `damage_total` window opened.
    offered: bool,
};

/// A Marine's two shots, both getting through, at a Marauder that already carries 1 Damage.
fn shoot(
    map: engine.Battlefield,
    medic_upgrades: []const data.UpgradeId,
    react: bool,
) !Shot {
    var s = GameScenario.init(map);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1150)} });
    const friends = try s.put(1, .marauder, .{ .at = &.{at(1700, 1150)} });
    const medics = try s.put(1, .medic, .{ .at = &.{
        at(1900, 1100), at(1900, 1250),
    }, .upgrades = medic_upgrades });
    try damaged(&s, friends, 1);
    try seat(&s, 1, .factory);
    try s.activation(.assault, 0);
    // To hit, then Armour and Evade.
    try s.forceDice(&.{ 6, 6, 1, 1, 1, 1 });
    const fired = try s.command(0, .{ .ranged_attack = .{
        .unit = marines,
        .weapon = 0,
        .target = friends,
    } });
    try expect(fired == .accepted);
    const top = s.view().decisionTop().?;
    const offered = top == .reaction_window;
    if (offered and react) {
        const answered = try s.command(1, .{ .react = .{
            .unit = medics,
            .ability = .life_support,
            .payment = &.{0},
        } });
        try expect(answered == .accepted);
    } else if (offered) {
        try expect((try s.command(1, .decline_reaction)) == .accepted);
    }
    return .{ .damage = damageOf(&s, friends), .offered = offered };
}

test "Optical Flare: DEBUFF Range (4) and no LONG RANGE until the End of the Round" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medic = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1800, 1000)} });
    const friend = try s.put(0, .marine, .{ .at = &.{at(1000, 1500)} });
    const printed = (try stats(&s, enemy, .c_14_rifle, medic)).range.?;
    try beginBoostTurn(&s, medic, .movement, null);
    const own = try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = friend }},
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, own.rejected);
    try expect(try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    }) == .accepted);
    // A DEBUFF, for whatever removes or hears of one.
    try expect(s.reader().findEffect(enemy, .optical_flare).?.kind == .weapon_debuff);
    const flared = try stats(&s, enemy, .c_14_rifle, medic);
    try expectEqual(printed - 4, flared.range.?);
    try expect(flared.long_range_denied);
    // Shooting at the flared Unit loses nothing.
    const at_it = try stats(&s, friend, .c_14_rifle, enemy);
    try expectEqual(printed, at_it.range.?);
    try expect(!at_it.long_range_denied);
}

test "Optical Flare reaches 12 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medic = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2500, 1000)} });
    try beginBoostTurn(&s, medic, .movement, null);
    const far = try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    });
    try expectEqual(.target_out_of_range, far.rejected);
}

test "A-13 Flash Grenade Launcher: Optical Flare reaches 16 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medic = try s.unit(0, .medic, 1, &.{.a_13_flash_grenade_launcher});
    try s.place(medic, &.{at(1000, 1000)});
    // 15 inches between the Bases, then 17.
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2626, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(1000, 2826)} });
    try beginBoostTurn(&s, medic, .movement, null);
    const refused = try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = far }},
        .payment = &.{0},
    });
    try expectEqual(.target_out_of_range, refused.rejected);
    try expect(try s.use(.{
        .unit = medic,
        .ability = .optical_flare,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    }) == .accepted);
}

test "Medpack: HEAL equal to the Medics within 4 inches of another friend" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // The third Medic is out of reach.
    const places: []const Point = &.{ at(1000, 1000), at(1000, 1150), at(1000, 300) };
    const medics = try s.put(0, .medic, .{ .at = places });
    const friend = try s.put(0, .marauder, .{ .at = &.{at(1450, 1000)} });
    try damaged(&s, friend, 4);
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);

    const self = try s.use(.{
        .unit = medics,
        .ability = .medpack,
        .targets = &.{.{ .unit = medics }},
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, self.rejected);
    const healed = try s.use(.{
        .unit = medics,
        .ability = .medpack,
        .targets = &.{.{ .unit = friend }},
        .payment = &.{0},
    });
    try expect(healed == .accepted);
    try expectEqual(2, damageOf(&s, friend));
}

test "Stabilizer Medpacks: Medpack counts one more Medic" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medics = try s.put(0, .medic, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.stabilizer_medpacks},
    });
    const friend = try s.put(0, .marauder, .{ .at = &.{at(1450, 1000)} });
    try damaged(&s, friend, 4);
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);

    const healed = try s.use(.{
        .unit = medics,
        .ability = .medpack,
        .targets = &.{.{ .unit = friend }},
        .payment = &.{0},
    });
    try expect(healed == .accepted);
    try expectEqual(2, damageOf(&s, friend));
}

test "Life Support: 1 less Total Damage per Medic within 4 inches, old Damage included (FAQ)" {
    const declined = try shoot(open_ground, &.{}, false);
    try expect(declined.offered);
    try expectEqual(3, declined.damage);
    const supported = try shoot(open_ground, &.{}, true);
    try expectEqual(1, supported.damage);
    const stabilized = try shoot(open_ground, &.{.stabilizer_medpacks}, true);
    try expectEqual(0, stabilized.damage);
}

test "R-128 Life Support needs Line of Sight to the damaged friend" {
    // Between the Marauder and the Medics.
    const wall: []const Point = &.{ at(1790, 800), at(1810, 800), at(1810, 1500), at(1790, 1500) };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    const unseen = try shoot(map, &.{}, true);
    try expect(!unseen.offered);
    try expectEqual(3, unseen.damage);
}
