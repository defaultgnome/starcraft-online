//! Game tests: the abilities of `abilities/protoss/charge_and_warp.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Event = engine.Event;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

const templar_caste: engine.CardState = .{ .card = .{ .faction = .templar_caste } };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    upgrades: []const data.UpgradeId,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), upgrades);
    try s.place(id, positions);
    return id;
}

fn deal(s: *GameScenario, player: engine.PlayerId, cards: []const engine.CardState) !void {
    s.state.public.players[player].cards =
        try s.arena.allocator().dupe(engine.CardState, cards);
}

fn turn(s: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = player } });
}

/// A Unit's own ability, paid with the first card.
fn own(unit: engine.UnitId, ability: data.AbilityId) engine.Command.UseAbility {
    return .{
        .unit = unit,
        .owner = .{ .unit = unit },
        .ability = ability,
        .targets = &.{},
        .payment = &.{0},
    };
}

fn send(
    s: *GameScenario,
    player: engine.PlayerId,
    used: engine.Command.UseAbility,
) !engine.StepResult {
    return s.command(player, .{ .use_ability = used });
}

/// The Charge Rolls among `events`.
fn chargeDice(events: []const Event) ?[]const Event.DieFace {
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .charge) {
            return event.dice_rolled.results;
        }
    }
    return null;
}

/// Zealots of player 0 and a Marine of player 1 9 inches away, in player 0's Assault turn.
fn zealotsAndMarine(s: *GameScenario, upgrades: []const data.UpgradeId) ![2]engine.UnitId {
    const zealots = try put(s, 0, .zealot, upgrades, &.{ at(1000, 1000), at(1000, 1150) });
    const marine = try put(s, 1, .marine, &.{}, &.{at(2000, 1000)});
    try deal(s, 0, &.{templar_caste});
    try turn(s, .assault, 0);
    return .{ zealots, marine };
}

/// The command's slices live in the scenario's arena.
fn chargeAt(s: *GameScenario, unit: engine.UnitId, target: engine.UnitId) !engine.Command {
    const targets = try s.arena.allocator().dupe(engine.UnitId, &.{target});
    return .{ .declare_charge = .{ .unit = unit, .targets = targets } };
}

test "Charge: the Charge Roll is 2D6, the higher counting" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try zealotsAndMarine(&s, &.{});
    try expect((try send(&s, 0, own(units[0], .charge))) == .accepted);
    try s.forceDice(&.{ 2, 6 });
    const events = (try s.command(0, try chargeAt(&s, units[0], units[1]))).accepted;
    try std.testing.expectEqualSlices(Event.DieFace, &.{ 2, 6 }, chargeDice(events).?);
    // Speed 4 and the 6 rolled.
    const moving = s.state.public.decisionTop().?.charge_move;
    try expectEqual(1000, moving.distance);
}

test "Charge: without it the Charge Roll is one die" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try zealotsAndMarine(&s, &.{});
    try s.forceDice(&.{6});
    const events = (try s.command(0, try chargeAt(&s, units[0], units[1]))).accepted;
    try expectEqual(1, chargeDice(events).?.len);
}

/// The dice of the first IMPACT Hit Roll among `events`.
fn impactDice(events: []const Event) usize {
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .impact) {
            return event.dice_rolled.results.len;
        }
    }
    return 0;
}

/// One Zealot charges the Marine 10 inches away and ends in Base contact with it. Every die
/// rolled after the Charge Roll misses.
fn zealotCharges(upgrades: []const data.UpgradeId) !usize {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try put(&s, 0, .zealot, upgrades, &.{at(1000, 1000)});
    const marine = try put(&s, 1, .marine, &.{}, &.{at(2000, 1000)});
    try turn(&s, .assault, 0);
    try s.forceDice(&.{6});
    _ = (try s.command(0, try chargeAt(&s, zealot, marine))).accepted;
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1 });
    const moved = try s.command(0, .{ .charge_move = .{ .to = at(2000 - 126, 1000) } });
    return impactDice(moved.accepted);
}

test "My Life for Aiur: each eligible Model makes one more IMPACT die" {
    try expectEqual(3, try zealotCharges(&.{}));
    try expectEqual(4, try zealotCharges(&.{.my_life_for_aiur}));
}

const Dash = struct {
    artanis: engine.UnitId,
    first: engine.UnitId,
    second: engine.UnitId,
};

/// Artanis has charged the first of two Marines and the IMPACT dice have missed: the Lightning
/// Dash window is open.
fn dashReady(s: *GameScenario) !Dash {
    const artanis = try put(s, 0, .artanis, &.{}, &.{at(1000, 1000)});
    const first = try put(s, 1, .marine, &.{}, &.{at(1500, 1000)});
    const second = try put(s, 1, .marine, &.{}, &.{at(1500, 1400)});
    try deal(s, 0, &.{templar_caste});
    try turn(s, .assault, 0);
    try s.forceDice(&.{6});
    _ = (try s.command(0, try chargeAt(s, artanis, first))).accepted;
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1 });
    _ = (try s.command(0, .{ .charge_move = .{ .to = at(1500 - 126, 1000) } })).accepted;
    const window = s.state.public.decisionTop().?.reaction_window;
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

test "Lightning Dash: a second Charge while Engaged, with no IMPACT" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const dash = try dashReady(&s);
    try s.forceDice(&.{6});
    _ = (try s.command(0, try dashAt(&s, dash, dash.second))).accepted;
    try expectEqual(dash.artanis, s.state.public.decisionTop().?.charge_move.unit);
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1 });
    const moved = try s.command(0, .{ .charge_move = .{ .to = at(1500, 1400 - 126) } });
    try expectEqual(0, impactDice(moved.accepted));
    try expect(s.reader().engaged(dash.second));
}

test "R-134 Lightning Dash: against a different Enemy Unit only" {
    var s = GameScenario.init(open_ground);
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
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const artanis = try put(&s, 0, .artanis, &.{}, &.{at(1000, 1000)});
    const first = try put(&s, 1, .marine, &.{}, &.{at(1500, 1000)});
    // Speed 7, a 6 and 1" of Engagement Range fall short of it.
    _ = try put(&s, 1, .marine, &.{}, &.{at(1374 + 1400 + 2 * 63 + 1, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .assault, 0);
    try s.forceDice(&.{6});
    _ = (try s.command(0, try chargeAt(&s, artanis, first))).accepted;
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1 });
    _ = (try s.command(0, .{ .charge_move = .{ .to = at(1500 - 126, 1000) } })).accepted;
    try expect(s.state.public.decisionTop().? != .reaction_window);
}

/// A 32 mm Base.
const radius = 63;
const overcharged_nexus: engine.CardState = .{ .card = .{ .tactical = .overcharged_nexus } };

/// Acropolis: Red (player 0) enters at the top from 0 to 18 inches and at the bottom from 36 to
/// 54; the left and right edges are no one's Entry Edge. Player 1 holds Overcharged Nexus and
/// has a Marine far away to use it with.
fn acropolis(s: *GameScenario) !engine.UnitId {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    try deal(s, 1, &.{overcharged_nexus});
    return put(s, 1, .marine, &.{}, &.{at(4000, 3000)});
}

fn placedFrom(unit: engine.UnitId, from: engine.UnitId, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .to = to,
        .via = .{ .place_from = .{ .unit = from, .enabler = .{ .unit = unit } } },
    } };
}

fn usedAbility(events: []const Event) ?data.AbilityId {
    for (events) |event| {
        if (event == .ability_used) return event.ability_used.ability;
    }
    return null;
}

test "FAQ Phase Prism: PLACE (0) from a Friendly Unit, which returns to Reserves" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    const zealots = try put(&s, 0, .zealot, &.{}, &.{ at(2000, 1200), at(2000, 1400) });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const touching = 2000 - 2 * radius;
    const apart = try s.command(0, placedFrom(artanis, zealots, at(touching - 3, 1200)));
    try expectEqual(.target_out_of_range, apart.rejected);
    const result = try s.command(0, placedFrom(artanis, zealots, at(touching, 1200)));
    try expectEqual(.phase_prism, usedAbility(result.accepted).?);
    try expectEqual(at(touching, 1200), s.state.public.findUnit(artanis).?.models[0].position);
    try expect(!s.state.public.findUnit(zealots).?.onBattlefield());
    // Artanis's Activation ends; Photon Overcharge's window comes first.
    const window = s.state.public.decisionTop().?.reaction_window;
    try expectEqual(1, window.player);
    try expectEqual(artanis, window.trigger.entered_battlefield.unit);
}

test "Phase Prism is Artanis's own: no other Unit arrives by it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    const artanis = try put(&s, 0, .artanis, &.{}, &.{at(2000, 1200)});
    const marines = try s.unit(0, .marine, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const sent: engine.Command = .{ .deploy = .{
        .unit = marines,
        .to = at(2000 - 2 * radius, 1200),
        .via = .{ .place_from = .{ .unit = artanis, .enabler = .{ .unit = artanis } } },
    } };
    try expectEqual(.not_eligible_now, (try s.command(0, sent)).rejected);
}

/// The Armour Rolls among `events`.
fn armourDice(events: []const Event) usize {
    var count: usize = 0;
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .armour) {
            count += event.dice_rolled.results.len;
        }
    }
    return count;
}

test "Photon Overcharge: an enemy arriving other than from its Entry Edge suffers HITS 3 (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nexus_user = try acropolis(&s);
    const zealots = try put(&s, 0, .zealot, &.{}, &.{ at(2000, 1200), at(2000, 1400) });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    _ = (try s.command(0, placedFrom(artanis, zealots, at(2000 - 2 * radius, 1200)))).accepted;
    try s.forceDice(&.{ 1, 1, 1 });
    const used = try s.command(1, .{ .react = .{
        .unit = nexus_user,
        .ability = .photon_overcharge,
    } });
    try expectEqual(3, armourDice(used.accepted));
    try expect(s.state.public.players[1].cards[0].exhausted);
}

test "Photon Overcharge is not offered for a Deploy from the Unit's own Entry Edge" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    const marines = try s.unit(0, .marine, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    _ = (try s.command(0, .{ .deploy = .{
        .unit = marines,
        .from = at(900, -radius),
        .to = at(900, 300),
    } })).accepted;
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "Warp-In: the Twilight Templar resolves PLACE (6)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try put(&s, 0, .twilight_templar, &.{}, &.{at(1000, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    var used = own(templar, .warp_in);
    try expectEqual(.end_illegal, (try send(&s, 0, used)).rejected);
    used.path = .{ .to = at(1601, 1000) };
    try expectEqual(.target_out_of_range, (try send(&s, 0, used)).rejected);
    used.path = .{ .to = at(1600, 1000) };
    try expect((try send(&s, 0, used)) == .accepted);
    try expectEqual(at(1600, 1000), s.state.public.findUnit(templar).?.models[0].position);
}

const warp_gate: engine.CardState = .{ .card = .{ .tactical = .warp_gate } };
const left_edge: engine.EdgeRef = .{ .side = .left, .from = 1000, .to = 2000 };

fn warpedIn(unit: engine.UnitId, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .from = at(-radius, 1500),
        .to = to,
        .via = .{ .table_edge = .{ .edge = left_edge, .enabler = .{ .card = 0 } } },
    } };
}

test "Warp In: a Ground Unit Deploys from a table edge no player enters by" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try deal(&s, 0, &.{warp_gate});
    const zealots = try s.unit(0, .zealot, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const result = try s.command(0, warpedIn(zealots, at(300, 1500)));
    try expectEqual(.warp_in, usedAbility(result.accepted).?);
    try expect(s.state.public.findUnit(zealots).?.onBattlefield());
    try expect(s.state.public.players[0].cards[0].exhausted);
}

test "Warp In: more than 10 inches from every Enemy Model" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    _ = try put(&s, 1, .marine, &.{}, &.{at(300 + 1000 + 2 * radius, 1500)});
    try deal(&s, 0, &.{warp_gate});
    const zealots = try s.unit(0, .zealot, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.deploy_refused, (try s.command(0, warpedIn(zealots, at(300, 1500)))).rejected);
    _ = (try s.command(0, warpedIn(zealots, at(299, 1500)))).accepted;
}

test "Warp In: not after another Friendly Ground Unit Deployed this Round, nor for a flyer" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try deal(&s, 0, &.{warp_gate});
    const raven = try s.unit(0, .raven, 1, &.{});
    const zealots = try s.unit(0, .zealot, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const to = at(300, 1500);
    try expectEqual(.target_illegal, (try s.command(0, warpedIn(raven, to))).rejected);
    _ = try put(&s, 0, .marine, &.{}, &.{at(900, 300)});
    try expectEqual(.ability_used_up, (try s.command(0, warpedIn(zealots, to))).rejected);
}

test "R-125 Warp In by its owner: the card's is a Deploy, the Twilight Templar's a PLACE" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try deal(&s, 0, &.{warp_gate});
    const zealots = try put(&s, 0, .zealot, &.{}, &.{at(2000, 1000)});
    const templar = try s.unit(0, .twilight_templar, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    var from_card = own(zealots, .warp_in);
    from_card.owner = .{ .card = 0 };
    from_card.payment = &.{};
    from_card.path = .{ .to = at(2100, 1000) };
    try expectEqual(.not_eligible_now, (try send(&s, 0, from_card)).rejected);
    var sent = warpedIn(templar, at(300, 1500));
    sent.deploy.via.table_edge.enabler = .{ .unit = templar };
    try expect((try s.command(0, sent)) == .rejected);
}

const void_seeker: engine.CardState = .{ .card = .{ .tactical = .void_seeker } };

fn transported(unit: engine.UnitId) engine.Command.UseAbility {
    var used = own(unit, .personal_transport);
    used.owner = .{ .card = 0 };
    used.payment = &.{};
    return used;
}

fn fromEntryEdge(unit: engine.UnitId) engine.Command {
    return .{ .deploy = .{ .unit = unit, .from = at(900, -radius), .to = at(900, 300) } };
}

test "R-156 Personal Transport: back to Reserves, then the Deploy is the Unit's Action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try deal(&s, 0, &.{void_seeker});
    const zealots = try put(&s, 0, .zealot, &.{}, &.{ at(2000, 1500), at(2000, 1650) });
    try s.decide(.{ .activation = .{ .player = 0 } });
    var aimed = transported(zealots);
    aimed.targets = &.{.{ .unit = zealots }};
    try expectEqual(.target_illegal, (try send(&s, 0, aimed)).rejected);
    try expect((try send(&s, 0, transported(zealots))) == .accepted);
    try expect(!s.state.public.findUnit(zealots).?.onBattlefield());
    try expect(s.state.public.players[0].cards[0].exhausted);
    // It must Deploy: no Activation ends with the Unit taken off the battlefield.
    try expectEqual(.not_eligible_now, (try s.command(0, .end_activation)).rejected);
    _ = (try s.command(0, fromEntryEdge(zealots))).accepted;
    try expectEqual(at(900, 300), s.state.public.findUnit(zealots).?.models[0].position);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "Personal Transport: only for an Unengaged Ground Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try deal(&s, 0, &.{void_seeker});
    const zealots = try put(&s, 0, .zealot, &.{}, &.{at(2000, 1500)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(2130, 1500)});
    const raven = try put(&s, 0, .raven, &.{}, &.{at(1000, 1500)});
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.unit_engaged, (try send(&s, 0, transported(zealots))).rejected);
    try expectEqual(.target_illegal, (try send(&s, 0, transported(raven))).rejected);
}

const warp_prism: engine.CardState = .{ .card = .{ .tactical = .warp_prism } };
/// Stands in for the token sizes the data does not give (D13).
const token_radius = 50;

/// Warp Conduit used by the Stalker, at `point`.
fn conduitAt(s: *GameScenario, stalker: engine.UnitId, point: Point) !engine.StepResult {
    var used = own(stalker, .warp_conduit);
    used.owner = .{ .card = 0 };
    used.payment = &.{};
    used.targets = try s.arena.allocator().dupe(engine.Target, &.{.{ .point = point }});
    return send(s, 0, used);
}

test "Warp Conduit: refused while the data gives the indicator no size" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    try deal(&s, 0, &.{warp_prism});
    try turn(&s, .movement, 0);
    const result = try conduitAt(&s, stalker, at(2000, 1500));
    try expectEqual(.ability_not_implemented, result.rejected);
}

test "Warp Conduit: the indicator more than 10 inches from every Enemy Model" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1500)});
    try deal(&s, 0, &.{warp_prism});
    try turn(&s, .movement, 0);
    const near = 3000 - 1000 - token_radius - radius;
    try expectEqual(.end_illegal, (try conduitAt(&s, stalker, at(near, 1500))).rejected);
    try expect((try conduitAt(&s, stalker, at(near - 1, 1500))) == .accepted);
    const indicator = s.state.public.tokens[0];
    try expectEqual(.faction_indicator, indicator.kind);
    try expectEqual(null, indicator.from_unit);
}

/// Both players Pass out of the Phases until the End of the Round asks for input.
fn passToRoundEnd(s: *GameScenario) !void {
    for (0..16) |_| {
        const top = s.state.public.decisionTop().?;
        if (top == .ability_input) return;
        const command: engine.Command = switch (top) {
            .activation => .pass,
            .unit_turn => .end_activation,
            else => .timeout,
        };
        try expect((try s.command(top.player(), command)) == .accepted);
    }
    return error.TestUnexpectedResult;
}

/// The Stalker sets the Warp Conduit indicator at (2000, 1500) and Holds; Zealots wait in
/// Reserves; the End of the Round asks.
fn conduitAtRoundEnd(s: *GameScenario) !engine.UnitId {
    _ = try acropolis(s);
    const stalker = try put(s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    const zealots = try s.unit(0, .zealot, 2, &.{});
    try deal(s, 0, &.{warp_prism});
    try turn(s, .movement, 0);
    try expect((try conduitAt(s, stalker, at(2000, 1500))) == .accepted);
    try expect((try s.command(0, .{ .hold = .{ .unit = stalker } })) == .accepted);
    try passToRoundEnd(s);
    return zealots;
}

fn conduitAnswer(s: *GameScenario, unit: engine.UnitId, to: Point) !engine.Command {
    const targets = try s.arena.allocator().dupe(engine.Target, &.{.{ .unit = unit }});
    return .{ .ability_input = .{ .targets = targets, .path = .{ .to = to } } };
}

test "FAQ Warp Conduit: at the End of the Round a Ground Unit Deploys touching the indicator" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try conduitAtRoundEnd(&s);
    const touching = at(2000 + token_radius + radius, 1500);
    const apart = try conduitAnswer(&s, zealots, at(2000 + token_radius + radius + 3, 1500));
    try expectEqual(.end_illegal, (try s.command(0, apart)).rejected);
    _ = (try s.command(0, try conduitAnswer(&s, zealots, touching))).accepted;
    const deployed = s.state.public.findUnit(zealots).?;
    try expect(deployed.onBattlefield());
    try expectEqual(touching, deployed.models[0].position);
    // Not its own Entry Edge: Photon Overcharge is offered.
    const window = s.state.public.decisionTop().?.reaction_window;
    try expectEqual(zealots, window.trigger.entered_battlefield.unit);
}

test "Warp Conduit: only a Ground Unit of the player's own in Reserves, and it may be declined" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try conduitAtRoundEnd(&s);
    const touching = at(2000 + token_radius + radius, 1500);
    // The Stalker (id 2) is on the battlefield; the enemy Marine (id 1) is not the player's.
    for ([_]engine.UnitId{ 1, 2 }) |unit| {
        const answer = try conduitAnswer(&s, unit, touching);
        try expectEqual(.target_illegal, (try s.command(0, answer)).rejected);
    }
    _ = (try s.command(0, .{ .ability_input = .{ .decline = true } })).accepted;
    try expect(!s.state.public.findUnit(zealots).?.onBattlefield());
}

test "Warp Conduit: a Leading Model off the battlefield is refused, and may be answered again" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try conduitAtRoundEnd(&s);
    const off_board = try conduitAnswer(&s, zealots, at(-500, 1500));
    try expect((try s.command(0, off_board)) == .rejected);
    try expect(s.state.public.decisionTop().? == .ability_input);
    const touching = at(2000 + token_radius + radius, 1500);
    _ = (try s.command(0, try conduitAnswer(&s, zealots, touching))).accepted;
}

test "Charge: not offered once the Unit has taken its Action, so the Activation ends" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try zealotsAndMarine(&s, &.{});
    _ = (try s.command(0, .{ .hold = .{ .unit = units[0] } })).accepted;
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}
