//! Game tests: the abilities of `abilities/zerg/arrival.zig`. No token has a size in the data yet
//! (D13), so Ventral Sacs is tried with a test's size.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

/// Acropolis: Red enters at the top from 0 to 18 inches and at the bottom from 36 to 54; the
/// left and right edges are no one's Entry Edge.
const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
const token_radius = 50;

const cards: []const engine.CardState = &.{
    .{ .card = .{ .tactical = .spawning_pool_six_pool } },
    .{ .card = .{ .tactical = .overlord } },
};
const pool = 0;
const overlord = 1;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn radiusOf(profile: data.UnitProfileId) i32 {
    const millimetres = data.units[@backingInt(profile)].base_diameter_mm;
    return engine.geometry.baseRadiusFromMillimetres(millimetres);
}

/// Player 0 on Red holding the two cards.
fn muster(s: *GameScenario) !void {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    s.state.public.players[0].cards = cards;
}

/// `muster`, player 0 activating in the Movement Phase.
fn begin(s: *GameScenario) !void {
    try muster(s);
    try s.phase(1, .movement);
    try s.decide(.{ .activation = .{ .player = 0 } });
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    position: Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, 1, &.{});
    try s.place(id, &.{position});
    return id;
}

fn ambush(unit: engine.UnitId, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .to = to,
        .via = .{ .place_from_entry_edge = .{ .enabler = .{ .unit = unit } } },
    } };
}

fn ambushThrough(unit: engine.UnitId, from: engine.UnitId, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .to = to,
        .via = .{ .entry_unit = .{ .unit = from, .enabler = .{ .unit = unit } } },
    } };
}

fn dropped(unit: engine.UnitId, zagara: engine.UnitId, to: Point) engine.Command {
    const contact = 1500 + radiusOf(.zagara) + radiusOf(.roach);
    return .{ .deploy = .{
        .unit = unit,
        .from = at(contact, 1500),
        .to = to,
        .via = .{ .entry_unit = .{ .unit = zagara, .enabler = .{ .unit = zagara } } },
    } };
}

test "Burrow Ambush: PLACE (18) from the Entry Edge, then the Activation ends" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    const edge_far = 1800 - radiusOf(.roach);
    const beyond = try s.command(0, ambush(roach, at(900, edge_far + 1)));
    try expectEqual(.target_out_of_range, beyond.rejected);
    try expect((try s.command(0, ambush(roach, at(900, edge_far)))) == .accepted);
    const deployed = s.state.public.findUnit(roach).?;
    try expectEqual(at(900, edge_far), deployed.models[0].position);
    try expectEqual(.movement, deployed.activated_in.?);
}

test "Burrow Ambush sets no Model within 10 inches of an Enemy Model" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    _ = try put(&s, 1, .marine, at(900 + 1000 + radiusOf(.marine) + radiusOf(.roach), 900));
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    const near = try s.command(0, ambush(roach, at(900, 900)));
    try expectEqual(.deploy_refused, near.rejected);
    try expect((try s.command(0, ambush(roach, at(899, 900)))) == .accepted);
}

test "Burrow Ambush goes through no Unit but one that serves as an Entry Edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const burrower = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    try s.place(burrower, &.{at(1500, 600)});
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    const through = try s.command(0, ambushThrough(roach, burrower, at(1500, 2200)));
    try expectEqual(.target_illegal, through.rejected);
}

test "FAQ Burrow Ambush from Zagara's Base uses Infested Drop's Supply for the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const zagara = try put(&s, 0, .zagara, at(1500, 1500));
    // Two Roaches are a Supply of 1.
    const roach = try s.unit(0, .roach, 2, &.{.burrow_ambush});
    const others = try s.unit(0, .roach, 2, &.{});
    const through = ambushThrough(roach, zagara, at(1500, 2200));
    try expect((try s.command(0, through)) == .accepted);
    try s.decide(.{ .activation = .{ .player = 0 } });
    const after = try s.command(0, dropped(others, zagara, at(1900, 1500)));
    try expectEqual(.not_enough_supply, after.rejected);
}

test "Infested Drop: Zagara's Base is an Entry Edge for a combined Supply of 1 each Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const zagara = try put(&s, 0, .zagara, at(1500, 1500));
    const first = try s.unit(0, .roach, 2, &.{});
    const second = try s.unit(0, .roach, 2, &.{});
    try expect((try s.command(0, dropped(first, zagara, at(1900, 1500)))) == .accepted);
    try expect(s.state.public.findUnit(first).?.onBattlefield());
    try s.decide(.{ .activation = .{ .player = 0 } });
    const again = dropped(second, zagara, at(1900, 1250));
    try expectEqual(.not_enough_supply, (try s.command(0, again)).rejected);
    try s.apply(.round_cleaned_up);
    try expect((try s.command(0, again)) == .accepted);
}

fn pushed(unit: engine.UnitId, to: Point) engine.Command {
    const edge: engine.EdgeRef = .{ .side = .left, .from = 1000, .to = 2000 };
    return .{ .deploy = .{
        .unit = unit,
        .from = at(-radiusOf(.zergling), 1500),
        .to = to,
        .via = .{ .table_edge = .{ .edge = edge, .enabler = .{ .card = pool } } },
    } };
}

test "R-153 Timing Push: a Zergling Unit, its variants too, deploys from a side edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const roach = try s.unit(0, .roach, 1, &.{});
    const raptor = try s.unit(0, .raptor, 1, &.{});
    const other = try s.command(0, pushed(roach, at(300, 1500)));
    try expectEqual(.target_illegal, other.rejected);
    try expect((try s.command(0, pushed(raptor, at(300, 1500)))) == .accepted);
    try expect(s.state.public.findUnit(raptor).?.onBattlefield());
    try expect(s.state.public.players[0].cards[pool].exhausted);
}

test "Timing Push ends more than 10 inches from every Enemy Model" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    _ = try put(&s, 1, .marine, at(300 + 1000 + radiusOf(.marine) + radiusOf(.zergling), 1500));
    const zergling = try s.unit(0, .zergling, 1, &.{});
    const near = try s.command(0, pushed(zergling, at(300, 1500)));
    try expectEqual(.deploy_refused, near.rejected);
    try expect((try s.command(0, pushed(zergling, at(299, 1500)))) == .accepted);
}

fn sacs(unit: engine.UnitId, where: Point) engine.Command {
    return .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = overlord },
        .ability = .ventral_sacs,
        .targets = &.{.{ .point = where }},
        .payment = &.{},
    } };
}

const spot = at(2000, 1800);

/// A Ventral Sacs indicator at `spot`, then the Round at its end, the player asked what deploys.
fn sacsAsked(s: *GameScenario) !void {
    try muster(s);
    _ = try put(s, 0, .roach, at(500, 500));
    _ = try put(s, 1, .marine, at(5000, 3000));
    try s.apply(.{ .token_added = .{
        .id = 0,
        .kind = .faction_indicator,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = spot, .radius = token_radius },
        .ability = .ventral_sacs,
    } });
    try s.phase(1, .combat);
    try s.decide(.{ .activation = .{ .player = 0 } });
    // With nothing Engaged, one pass ends the Combat Phase and the Round.
    try expect((try s.command(0, .pass)) == .accepted);
    try expect(s.state.public.decisionTop().? == .ability_input);
}

fn answer(s: *GameScenario, input: engine.Command.AbilityInput) !engine.StepResult {
    return s.command(0, .{ .ability_input = input });
}

test "Ventral Sacs: a Ground Unit deploys at the Faction Indicator at the End of the Round" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(table);
    defer s.deinit();
    const roach = try s.unit(0, .roach, 1, &.{});
    const raven = try s.unit(0, .raven, 1, &.{});
    try sacsAsked(&s);
    const beside = at(spot.x + token_radius + radiusOf(.roach), spot.y);
    const flying = try answer(&s, .{
        .targets = &.{.{ .unit = raven }},
        .path = .{ .to = at(spot.x + token_radius + radiusOf(.raven), spot.y) },
    });
    try expectEqual(.target_illegal, flying.rejected);
    const aimless = try answer(&s, .{ .targets = &.{.{ .unit = roach }} });
    try expectEqual(.end_illegal, aimless.rejected);
    const deployed = try answer(&s, .{
        .targets = &.{.{ .unit = roach }},
        .path = .{ .to = beside },
    });
    try expect(deployed == .accepted);
    try expectEqual(beside, s.state.public.findUnit(roach).?.models[0].position);
    try expectEqual(0, s.state.public.tokens.len);
}

test "Ventral Sacs refuses an answer with a point far off the battlefield" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(table);
    defer s.deinit();
    const roach = try s.unit(0, .roach, 2, &.{});
    try sacsAsked(&s);
    const far = at(std.math.maxInt(i32), std.math.minInt(i32));
    const beside = at(spot.x + token_radius + radiusOf(.roach), spot.y);
    const aimed = try answer(&s, .{
        .targets = &.{.{ .unit = roach }},
        .path = .{ .to = far },
    });
    try expectEqual(.end_illegal, aimed.rejected);
    const routed = try answer(&s, .{
        .targets = &.{.{ .unit = roach }},
        .path = .{ .to = beside, .waypoints = &.{far} },
    });
    try expectEqual(.path_blocked, routed.rejected);
    const followed = try answer(&s, .{
        .targets = &.{.{ .unit = roach }},
        .path = .{ .to = beside, .followers = &.{far} },
    });
    try expectEqual(.end_illegal, followed.rejected);
}

test "Ventral Sacs: declining wastes the Faction Indicator" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(table);
    defer s.deinit();
    const roach = try s.unit(0, .roach, 1, &.{});
    try sacsAsked(&s);
    try expect((try answer(&s, .{ .decline = true })) == .accepted);
    try expect(!s.state.public.findUnit(roach).?.onBattlefield());
    try expectEqual(0, s.state.public.tokens.len);
}

test "Ventral Sacs sets its indicator more than 10 inches from every Enemy Model" {
    engine.abilities.sizeTokensForTest(token_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s);
    const acting = try put(&s, 0, .roach, at(500, 500));
    const reach = 1000 + token_radius + radiusOf(.marine);
    _ = try put(&s, 1, .marine, at(spot.x + reach, spot.y));
    try expectEqual(.end_illegal, (try s.command(0, sacs(acting, spot))).rejected);
    const clear = sacs(acting, at(spot.x - 1, spot.y));
    try expect((try s.command(0, clear)) == .accepted);
    try expectEqual(.faction_indicator, s.state.public.tokens[0].kind);
}
