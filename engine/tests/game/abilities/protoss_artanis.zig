//! Game tests: the abilities of `abilities/protoss/artanis.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const protoss_support = @import("protoss_support.zig");
const Shot = protoss_support.Shot;
const acropolis = protoss_support.acropolis;
const chargeAt = protoss_support.chargeAt;
const impactDice = protoss_support.impactDice;
const placedFrom = protoss_support.placedFrom;
const radius = protoss_support.radius;
const templar_caste = protoss_support.templar_caste;
const usedAbility = protoss_support.usedAbility;
const wide_ground = protoss_support.wide_ground;

const Dash = struct {
    artanis: engine.UnitId,
    first: engine.UnitId,
    second: engine.UnitId,
};

/// Artanis has charged the first of two Marines and the IMPACT dice have missed: the Lightning
/// Dash window is open.
fn dashReady(s: *GameScenario) !Dash {
    const artanis = try s.put(0, .artanis, .{ .at = &.{at(1000, 1000)} });
    const first = try s.put(1, .marine, .{ .at = &.{at(1500, 1000)} });
    const second = try s.put(1, .marine, .{ .at = &.{at(1500, 1400)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.assault, 0);
    try s.forceDice(&.{6});
    _ = (try s.command(0, try chargeAt(s, artanis, first))).accepted;
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1 });
    _ = (try s.command(0, .{ .charge_move = .{ .to = at(1500 - 126, 1000) } })).accepted;
    const window = s.view().decisionTop().?.reaction_window;
    try expectEqual(0, window.player);
    try expect(window.trigger == .charge_succeeded);
    return .{ .artanis = artanis, .first = first, .second = second };
}

/// The command's slices live in the scenario's arena.
fn dashAt(s: *GameScenario, dash: Dash, target: engine.UnitId) !engine.Command {
    const targets = try s.arena.allocator().dupe(engine.Target, &.{.{ .unit = target }});
    return .{ .react = .{
        .unit = dash.artanis,
        .ability = .lightning_dash,
        .targets = targets,
        .payment = &.{0},
    } };
}

/// A Stalker is to shoot a Zealot beside Artanis, who has activated: its Particle Disruptors
/// are INSTANT against him and not against the Zealot. `standing` has the Stand already used.
fn instantAgainstArtanis(standing: bool) !Shot {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    errdefer shot.deinit();
    const stalker = try shot.s.put(1, .stalker, .{
        .at = &.{at(1800, 800)},
        .upgrades = &.{.fury_of_the_nerazim},
    });
    const artanis = try shot.s.put(0, .artanis, .{ .at = &.{at(1000, 1400)} });
    if (standing) try shot.s.apply(.{ .effect_added = .{ .unit = artanis, .effect = .{
        .source = .hierarchs_stand,
        .from_unit = artanis,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_activation,
    } } });
    for (@constCast(shot.s.view().units)) |*unit| {
        if (unit.id == artanis) unit.activated_in = .assault;
    }
    shot.attacker = stalker;
    return shot;
}

test "Lightning Dash: a second Charge while Engaged, with no IMPACT" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const dash = try dashReady(&s);
    try s.forceDice(&.{6});
    _ = (try s.command(0, try dashAt(&s, dash, dash.second))).accepted;
    try expectEqual(dash.artanis, s.view().decisionTop().?.charge_move.unit);
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1 });
    const moved = try s.command(0, .{ .charge_move = .{ .to = at(1500, 1400 - 126) } });
    try expectEqual(0, impactDice(moved.accepted));
    try expect(s.reader().engaged(dash.second));
}

test "R-134 Lightning Dash: against a different Enemy Unit only" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const dash = try dashReady(&s);
    for ([_]engine.UnitId{ dash.first, dash.artanis }) |target| {
        const sent = try dashAt(&s, dash, target);
        try expectEqual(.target_illegal, (try s.command(0, sent)).rejected);
    }
    const none: engine.Command = .{ .react = .{
        .unit = dash.artanis,
        .ability = .lightning_dash,
        .payment = &.{0},
    } };
    try expectEqual(.target_illegal, (try s.command(0, none)).rejected);
}

test "Lightning Dash: no window when no other Enemy Unit is in a Charge's reach" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const artanis = try s.put(0, .artanis, .{ .at = &.{at(1000, 1000)} });
    const first = try s.put(1, .marine, .{ .at = &.{at(1500, 1000)} });
    // Speed 7, a 6 and 1" of Engagement Range fall short of it.
    _ = try s.put(1, .marine, .{ .at = &.{at(1374 + 1400 + 2 * 63 + 1, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.assault, 0);
    try s.forceDice(&.{6});
    _ = (try s.command(0, try chargeAt(&s, artanis, first))).accepted;
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1 });
    _ = (try s.command(0, .{ .charge_move = .{ .to = at(1500 - 126, 1000) } })).accepted;
    try expect(s.view().decisionTop().? != .reaction_window);
}

test "FAQ Phase Prism: PLACE (0) from a Friendly Unit, which returns to Reserves" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(2000, 1200), at(2000, 1400) } });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const touching = 2000 - 2 * radius;
    const apart = try s.command(0, placedFrom(artanis, zealots, at(touching - 3, 1200)));
    try expectEqual(.target_out_of_range, apart.rejected);
    const result = try s.command(0, placedFrom(artanis, zealots, at(touching, 1200)));
    try expectEqual(.phase_prism, usedAbility(result.accepted).?);
    try expectEqual(at(touching, 1200), s.unitOf(artanis).models[0].position);
    try expect(!s.unitOf(zealots).onBattlefield());
    // Artanis's Activation ends; Photon Overcharge's window comes first.
    const window = s.view().decisionTop().?.reaction_window;
    try expectEqual(1, window.player);
    try expectEqual(artanis, window.trigger.entered_battlefield.unit);
}

test "Phase Prism is Artanis's own: no other Unit arrives by it" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    const artanis = try s.put(0, .artanis, .{ .at = &.{at(2000, 1200)} });
    const marines = try s.unit(0, .marine, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const sent: engine.Command = .{ .deploy = .{
        .unit = marines,
        .to = at(2000 - 2 * radius, 1200),
        .via = .{ .place_from = .{ .unit = artanis, .enabler = .{ .unit = artanis } } },
    } };
    try expectEqual(.not_eligible_now, (try s.command(0, sent)).rejected);
}

test "Hierarch's Stand: Artanis takes the attack and may Evade it" {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    defer shot.deinit();
    const artanis = try shot.s.put(0, .artanis, .{ .at = &.{at(1000, 1400)} });
    try shot.fire(0);
    try shot.declineUntil(.hierarchs_stand);
    try expect((try shot.send(0, .{ .react = .{
        .unit = artanis,
        .ability = .hierarchs_stand,
        .payment = &.{0},
    } })) == .accepted);
    try shot.declineAll();
    try expectEqual(0, shot.damageOf(Shot.target));
    try expect(shot.rolled(.evade) > 0);
}

test "Hierarch's Stand is not offered when Artanis is not a valid target" {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    defer shot.deinit();
    // Within 8 inches of the Zealot, beyond the C-14 Rifle's reach.
    const artanis = try shot.s.put(0, .artanis, .{ .at = &.{at(300, 1000)} });
    try shot.s.place(shot.attacker, &.{ at(2100, 1000), at(2200, 1000), at(2150, 1100) });
    try shot.fire(0);
    try expect(!try shot.offered(.hierarchs_stand));
    try shot.declineUntil(.ground_armor);
    const refused = try shot.react(artanis, .hierarchs_stand);
    try expectEqual(.not_eligible_now, refused.rejected);
}

test "Hierarch's Stand is not offered against an attack INSTANT against Artanis (R-117)" {
    var shot = try instantAgainstArtanis(false);
    defer shot.deinit();
    try shot.fire(0);
    // The window itself opens: the Zealot's own cards may still answer.
    try expect(shot.window() != null);
    try expect(!try shot.offered(.hierarchs_stand));
}

test "a standing Stand leaves an attack INSTANT against Artanis where it was (R-117)" {
    var shot = try instantAgainstArtanis(true);
    defer shot.deinit();
    try shot.fire(0);
    try shot.declineAll();
    const zealot = shot.s.unitOf(Shot.target);
    try expect(zealot.destroyed or zealot.damage > 0);
}

test "Hierarch's Stand redirects later attacks of the Activation without a Reaction (R-117)" {
    var shot = try Shot.init(.zealot, &.{}, .immortal);
    defer shot.deinit();
    const artanis = try shot.s.put(0, .artanis, .{ .at = &.{at(1000, 1400)} });
    try shot.fire(0);
    try shot.declineUntil(.hierarchs_stand);
    try expect((try shot.send(0, .{ .react = .{
        .unit = artanis,
        .ability = .hierarchs_stand,
        .payment = &.{0},
    } })) == .accepted);
    try shot.declineAll();
    const after_first = shot.damageOf(artanis);

    try shot.fire(1);
    try shot.declineAll();
    try expectEqual(0, shot.damageOf(Shot.target));
    // The second Disruptor's 8 Damage finishes what the first began.
    try expectEqual(8, after_first);
    try expect(shot.s.unitOf(artanis).destroyed);
}
