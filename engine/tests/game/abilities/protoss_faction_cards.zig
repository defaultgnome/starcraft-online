//! Game tests: the abilities of `abilities/protoss/faction_cards.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const protoss_support = @import("protoss_support.zig");
const KitShot = protoss_support.KitShot;
const aimed = protoss_support.aimed;
const beginBoostTurn = protoss_support.beginBoostTurn;
const council = protoss_support.council;
const exhausted = protoss_support.exhausted;
const gate = protoss_support.gate;
const keyword = protoss_support.keyword;
const nerazim = protoss_support.nerazim;
const open_ground = protoss_support.open_ground;
const shoot = protoss_support.shoot;
const statsOf = protoss_support.statsOf;
const templar_caste = protoss_support.templar_caste;
const token_radius = protoss_support.token_radius;
const unreducedDamage = protoss_support.unreducedDamage;
const void_seeker = protoss_support.void_seeker;

/// A BURROWED Stalker loses HIDDEN by moving, and player 0 takes the window.
fn revealStalker(s: *GameScenario, stalker: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = stalker, .status = .burrowed, .on = true } });
    try s.apply(.{ .status_changed = .{ .unit = stalker, .status = .hidden, .on = true } });
    const moved = try s.command(0, .{ .move = .{
        .unit = stalker,
        .leader = 0,
        .to = at(1100, 1000),
        .waypoints = &.{},
        .followers = &.{},
    } });
    try expect(moved == .accepted);
    const reacted = try s.command(0, .{ .react = .{
        .unit = stalker,
        .ability = .might_of_the_nerazim,
    } });
    try expect(reacted == .accepted);
}

test "Might of the Nerazim: BUFF Speed (2) and CRITICAL HIT (2) on the first weapon (R-099)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    _ = try s.put(0, .zealot, .{ .at = &.{at(1000, 2500)} });
    try beginBoostTurn(&s, .movement, 0);
    const speed = engine.rules.characteristics.speed(&s.reader(), stalker).?;

    try revealStalker(&s, stalker);
    try expectEqual(speed + 2, engine.rules.characteristics.speed(&s.reader(), stalker).?);
    const gun = .particle_disruptors;
    try expectEqual(2, keyword(try statsOf(&s, stalker, gun, enemy), .critical_hit));
    try expectEqual(2, keyword(try statsOf(&s, stalker, .stomp, enemy), .critical_hit));
    // The Effect on the attacker gives nothing to those who shoot at it.
    const back = try statsOf(&s, enemy, .quad_k12, stalker);
    try expectEqual(null, keyword(back, .critical_hit));

    try s.activation(.assault, 0);
    try expect((try shoot(&s, stalker, enemy)) == .accepted);
    try expectEqual(null, keyword(try statsOf(&s, stalker, gun, enemy), .critical_hit));
    try expectEqual(speed + 2, engine.rules.characteristics.speed(&s.reader(), stalker).?);
}

test "R-124 Mass Recall: Friendly Protoss Units with a Model Within 6\" return to Reserves" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(2400, 1500), at(2900, 1500) } });
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(500, 500)} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(2000, 1700)} });
    const enemy = try s.put(1, .zealot, .{ .at = &.{at(2000, 1300)} });
    try s.deal(0, &.{.{ .card = .{ .faction = .daelaam } }});
    try s.activation(.movement, 0);
    const used = try aimed(&s, .{ .unit = stalker, .ability = .mass_recall, .owner = .{
        .card = 0,
    } }, &.{at(2000, 1500)});
    try expect((try s.use(used)) == .accepted);
    try expect(!s.unitOf(zealots).onBattlefield());
    try expect(s.unitOf(stalker).onBattlefield());
    try expect(s.unitOf(marine).onBattlefield());
    try expect(s.unitOf(enemy).onBattlefield());
}

test "Darkness Descends: the active Biological Unit is HIDDEN until the End of the Round" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1600)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{nerazim});
    try s.activation(.movement, 0);

    const machine = try s.use(.{
        .unit = stalker,
        .ability = .darkness_descends,
        .owner = .{ .card = 0 },
    });
    try expectEqual(.target_illegal, machine.rejected);
    try expect((try s.use(.{
        .unit = zealot,
        .ability = .darkness_descends,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expect((try s.command(0, .{ .hold = .{ .unit = zealot } })) == .accepted);
    try expect(s.unitOf(zealot).statuses.hidden);
    try s.apply(.round_cleaned_up);
    try expectEqual(0, s.unitOf(zealot).effects.len);
}

test "R-122 Our Duty Is Unending: up to two Exhausted Tactical Cards, once per Game" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    var spent_seeker = void_seeker;
    spent_seeker.exhausted = true;
    var spent_gate = gate;
    spent_gate.exhausted = true;
    try s.deal(0, &.{ templar_caste, spent_seeker, spent_gate, council });
    try s.activation(.movement, 0);

    var used = GameScenario.Use{ .unit = zealot, .ability = .our_duty_is_unending, .owner = .{
        .card = 0,
    } };
    const wrong = [_][]const engine.Target{
        &.{},
        &.{.{ .card = 3 }},
        &.{ .{ .card = 1 }, .{ .card = 1 } },
        &.{ .{ .card = 1 }, .{ .card = 2 }, .{ .card = 3 } },
    };
    for (wrong) |targets| {
        used.targets = targets;
        try expectEqual(.target_illegal, (try s.use(used)).rejected);
    }
    // The Void Seeker is Unique: the text leaves none out.
    used.targets = &.{ .{ .card = 1 }, .{ .card = 2 } };
    try expect((try s.use(used)) == .accepted);
    try expect(!exhausted(&s, 0, 1));
    try expect(!exhausted(&s, 0, 2));
    try expect(s.view().players[0].cards[0].used_game);
}

test "Dae'uhl takes 2 off the Total Damage" {
    const unreduced = try unreducedDamage(.marauder);
    try expect(unreduced >= 3);
    var shot = try KitShot.init(.marauder);
    defer shot.s.deinit();
    try shot.fire();
    const result = try shot.s.command(0, .{ .react = .{
        .unit = KitShot.zealot,
        .ability = .daeuhl,
    } });
    try expect(result == .accepted);
    try expectEqual(unreduced - 2, shot.damage());
}

test "Dae'uhl leaves a Total Damage of at least 1" {
    try expectEqual(2, try unreducedDamage(.marine));
    var shot = try KitShot.init(.marine);
    defer shot.s.deinit();
    try shot.fire();
    _ = try shot.s.command(0, .{ .react = .{ .unit = KitShot.zealot, .ability = .daeuhl } });
    try expectEqual(1, shot.damage());
}

test "Dae'uhl counts the Damage Marker already on the Unit in the Total Damage" {
    var shot = try KitShot.init(.marine);
    defer shot.s.deinit();
    try shot.s.apply(.{ .damage_added = .{
        .unit = KitShot.zealot,
        .amount = 2,
        .non_lethal = true,
    } });
    try shot.fire();
    _ = try shot.s.command(0, .{ .react = .{ .unit = KitShot.zealot, .ability = .daeuhl } });
    // 2 on the Marker and 2 from the shot, less the full 2.
    try expectEqual(2, shot.damage());
}

test "R-131 Dae'uhl is answered only with the Unit receiving the Damage" {
    var shot = try KitShot.init(.marauder);
    defer shot.s.deinit();
    try shot.fire();
    const other: engine.Command = .{ .react = .{ .unit = 3, .ability = .daeuhl } };
    try expectEqual(.not_eligible_now, (try shot.s.command(0, other)).rejected);
}
