//! Game tests: the abilities of `abilities/terran/faction_cards.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const characteristics = engine.rules.characteristics;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");
const accept = terran_support.accept;
const armed_forces = terran_support.armed_forces;
const attackWith = terran_support.attackWith;
const beginHeroTurn = terran_support.beginHeroTurn;
const critical = terran_support.critical;
const dropship = terran_support.dropship;
const listed = terran_support.listed;
const movementTurn = terran_support.movementTurn;
const openTurn = terran_support.openTurn;
const open_ground = terran_support.open_ground;
const penalised = terran_support.penalised;
const precision = terran_support.precision;
const seat = terran_support.seat;
const stats = terran_support.stats;

const raiders: engine.CardState = .{ .card = .{ .faction = .raynors_raiders } };

/// Marks `enemy` with player 0's Nova Covert Ops, used on `unit`'s Turn.
fn mark(s: *GameScenario, unit: engine.UnitId, enemy: engine.UnitId) !void {
    const player = s.reader().owner(unit);
    const cards = try s.arena.allocator().dupe(engine.CardState, &.{
        .{ .card = .{ .faction = .nova_covert_ops } },
    });
    try s.deal(player, cards);
    try s.phase(1, .movement);
    try openTurn(s, unit);
    const result = try s.command(player, .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = 0 },
        .ability = .mark_for_death,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{},
    } });
    try expect(result == .accepted);
}

fn marked(found: characteristics.WeaponStats) bool {
    return critical(found) and precision(found) == 1;
}

test "R-099 Mark for Death: the first weapon of each Attack against the marked Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // The AGG-12 is left to fire after the rifles, so the Attack goes on.
    const marine = try s.unit(0, .marine, 2, &.{.agg_12});
    try s.place(marine, &.{ at(1000, 1000), at(1000, 1150) });
    const other = try s.put(0, .marine, .{ .at = &.{at(1000, 1600)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    const bystander = try s.put(1, .marauder, .{ .at = &.{at(1700, 1600)} });
    try mark(&s, marine, enemy);
    try expect(marked(try stats(&s, marine, .c_14_rifle, enemy)));
    try expect(marked(try stats(&s, marine, .strike, enemy)));
    try expect(!critical(try stats(&s, marine, .c_14_rifle, bystander)));
    try expect(!critical(try stats(&s, enemy, .quad_k12, marine)));
    try s.phase(1, .assault);
    try openTurn(&s, marine);
    try attackWith(&s, marine, .c_14_rifle, enemy);
    try expect(!critical(try stats(&s, marine, .agg_12, enemy)));
    // Another Unit's Attack has its own first weapon.
    try expect(marked(try stats(&s, other, .c_14_rifle, enemy)));
    // And so has this Unit's next one.
    try s.apply(.phase_cleaned_up);
    try expect(marked(try stats(&s, marine, .strike, enemy)));
}

test "Mark for Death on both sides: a marked Unit keeps its mark when it uses the other" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const mine = try s.unit(0, .marine, 2, &.{.agg_12});
    try s.place(mine, &.{ at(1000, 1000), at(1000, 1150) });
    const theirs = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    try mark(&s, mine, theirs);
    try mark(&s, theirs, mine);
    try s.phase(1, .assault);
    try openTurn(&s, mine);
    try attackWith(&s, mine, .c_14_rifle, theirs);
    try expect(!critical(try stats(&s, mine, .agg_12, theirs)));
    try expect(marked(try stats(&s, theirs, .quad_k12, mine)));
    // The last weapon ends the Activation, and the record with it.
    try attackWith(&s, mine, .agg_12, theirs);
    try expect(s.unitOf(mine).activated_in == .assault);
    try expect(marked(try stats(&s, mine, .strike, theirs)));
    try expect(marked(try stats(&s, theirs, .quad_k12, mine)));
}

test "Tactical Retreat: the active Unit ignores the Disengage penalty" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(&s, marine, .movement);
    try expect(penalised(&s, marine));
    try accept(&s, .{ .unit = marine, .ability = .tactical_retreat, .owner = .{
        .card = 0,
    } });
    try expect(!penalised(&s, marine));
}

test "Ready for Pickup?: PLACE (12) instead of an action, once, not into Engagement Range" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .zergling, .{ .at = &.{at(2200, 1000)} });
    try s.deal(0, &.{raiders});
    try beginHeroTurn(&s, marine, .movement);
    var used = GameScenario.Use{ .unit = marine, .ability = .ready_for_pickup, .owner = .{
        .card = 0,
    } };
    used.path = .{ .to = at(2050, 1000) };
    try expect(try s.use(used) == .rejected);
    used.path = .{ .to = at(1900, 1000) };
    try accept(&s, used);
    try expectEqual(1900, s.unitOf(marine).models[0].position.x);
    // It was the Unit's action, and with nothing left to do the Activation ended.
    try expectEqual(.movement, s.unitOf(marine).activated_in.?);
    try expect(s.view().players[0].cards[0].used_game);
}

test "Ready for Pickup?: refused once the Unit has taken its action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // A Unit with no ability of its own to hold the Unit Turn open.
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{ raiders, dropship });
    try beginHeroTurn(&s, goliath, .movement);
    try expect(try listed(&s, goliath, .ready_for_pickup));
    try expect(try listed(&s, goliath, .strap_in));
    try expect(try s.command(0, .{ .hold = .{ .unit = goliath } }) == .accepted);
    // Only Rapid Ingress, which needs no action, is left to use, so the Unit Turn stays open.
    try expect(!try listed(&s, goliath, .ready_for_pickup));
    try expect(!try listed(&s, goliath, .strap_in));
}

test "Strap In?: refused once the Unit has taken its action, and the Hold ends the Activation" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{dropship});
    try beginHeroTurn(&s, goliath, .movement);
    try expect(try listed(&s, goliath, .strap_in));
    try expect(try s.command(0, .{ .hold = .{ .unit = goliath } }) == .accepted);
    // Nothing is left to use, so the Hold ended the Activation.
    try expectEqual(.movement, s.unitOf(goliath).activated_in.?);
    try expect(s.view().decisionTop().? != .unit_turn);
}

test "Terran Tenacity: claims the First Player Marker and locks it, once per Game" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(1, .marine, .{ .at = &.{at(1000, 1000)} });
    try seat(&s, 1, .factory);
    try movementTurn(&s, 1);

    try expect((try s.use(.{
        .unit = marines,
        .ability = .terran_tenacity,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expectEqual(1, s.view().first_player);
    try expect(s.view().first_player_locked);
    try expect(s.view().players[1].cards[0].used_game);
}

test "Terran Tenacity: refused while the First Player Marker is locked" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(1, .marine, .{ .at = &.{at(1000, 1000)} });
    try seat(&s, 1, .factory);
    try movementTurn(&s, 1);
    try s.apply(.{ .first_player_set = .{ .player = 0, .locked = true } });

    const refused = try s.use(.{
        .unit = marines,
        .ability = .terran_tenacity,
        .owner = .{ .card = 0 },
    });
    try expectEqual(.not_eligible_now, refused.rejected);
}
