//! Game tests: the ways a Unit arrives from Reserves other than from its own Entry Edge. The
//! abilities here are the tests' own, standing in for the cards' (M3 batches write those).

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Ability = engine.abilities.Ability;
const Arrival = engine.abilities.Arrival;
const Permit = engine.abilities.Permit;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

/// Acropolis: Red enters at the top from 0 to 18 inches and at the bottom from 36 to 54; Blue
/// the other way round. The left and right edges are no one's Entry Edge.
const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
/// A 32 mm Base.
const radius = 63;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

/// Player 0 on Red holding Barracks (Proxy), and an enemy Marine far from the left edge.
fn begin(s: *GameScenario) !engine.UnitId {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    s.state.public.players[0].cards = &.{.{ .card = .{ .tactical = .barracks_proxy } }};
    const enemy = try s.unit(1, .marine, 1, &.{});
    try s.place(enemy, &.{at(3000, 2000)});
    return enemy;
}

fn put(s: *GameScenario, owner: engine.PlayerId, positions: []const Point) !engine.UnitId {
    const id = try s.unit(owner, .marine, @intCast(positions.len), &.{});
    try s.place(id, positions);
    return id;
}

const left_edge: engine.EdgeRef = .{ .side = .left, .from = 1000, .to = 2000 };

fn fromLeft(unit: engine.UnitId, to: Point, edge: engine.EdgeRef) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .from = at(-radius, @divTrunc(edge.from + edge.to, 2)),
        .to = to,
        .via = .{ .table_edge = .{ .edge = edge, .enabler = .{ .card = 0 } } },
    } };
}

fn lookup(id: data.AbilityId) Ability {
    return switch (id) {
        .armed_and_ready => armed_and_ready,
        .burrow_ambush => burrow_ambush,
        .phase_prism => phase_prism,
        .rapid_reinforcements => rapid_reinforcements,
        .infested_drop => infested_drop,
        .photon_overcharge => hearing_arrivals,
        .raiders_roll => raiders_roll,
        else => engine.abilities.ability(id),
    };
}

/// Raiders Roll: nominated to deploy, the Unit may resolve its Stimpack for 1 CP less.
const raiders_roll: Ability = .{ .kind = .passive, .answer = raidersAnswer };

fn raidersAnswer(
    reader: *const engine.Reader,
    holder: engine.abilities.Holder,
    question: *engine.characteristics.Question,
) void {
    const own = holder.owner.owner.unit;
    if (reader.onBattlefield(own)) return;
    switch (question.*) {
        .usable_in_reserves => |*asked| {
            if (asked.unit == own and asked.ability == .stimpack) asked.allowed = true;
        },
        .ability_cost => |*asked| {
            if (asked.unit == own and asked.ability == .stimpack) asked.reduction += 1;
        },
        else => {},
    }
}

const DeployVia = @FieldType(engine.Command.UnitPath, "via");

/// How the last Unit heard of came in, for the test that listens.
var heard_via: ?DeployVia = null;

/// Stands in for Photon Overcharge, as a passive that only listens.
const hearing_arrivals: Ability = .{
    .kind = .passive,
    .triggers = &.{.entered_battlefield},
    .on = hearArrival,
};

fn hearArrival(_: *engine.Ctx, occasion: engine.abilities.Occasion) engine.Exec.Error!void {
    const via = occasion.trigger.entered_battlefield.via;
    heard_via = via;
    if (engine.arrival.otherThanOwnEdge(via)) overcharged += 1;
}

/// How often the stand-in would have offered Photon Overcharge.
var overcharged: u8 = 0;

/// Infested Drop: Zagara's Base counts as an Entry Edge for a combined Supply of 1 each Round.
const infested_drop: Ability = .{ .kind = .passive, .arrive = dropArrive };

fn dropArrive(_: *const engine.Reader, arrival: Arrival) Permit {
    if (arrival.via != .entry_unit) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .supply_per_round_max = 1 } };
}

/// Phase Prism: PLACE (0) from another friendly Unit, which goes back to Reserves; the
/// Activation ends.
const phase_prism: Ability = .{ .kind = .passive, .arrive = prismArrive };

fn prismArrive(_: *const engine.Reader, arrival: Arrival) Permit {
    if (arrival.via != .place_from) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .place = 0, .returns_from_unit = true, .ends_activation = true } };
}

/// Rapid Reinforcements: PLACE (10) from another friendly Unit, not within 8 inches of enemies.
const rapid_reinforcements: Ability = .{ .kind = .passive, .arrive = reinforcementsArrive };

fn reinforcementsArrive(_: *const engine.Reader, arrival: Arrival) Permit {
    if (arrival.via != .place_from) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{
        .place = 1000,
        .enemy_distance_more_than = 800,
        .ends_activation = true,
    } };
}

/// Burrow Ambush: PLACE (18) from the player's Entry Edge, or from a Unit serving as one (FAQ
/// Zagara), more than 10 inches from enemies; the Activation ends.
const burrow_ambush: Ability = .{ .kind = .passive, .arrive = burrowArrive };

fn burrowArrive(reader: *const engine.Reader, arrival: Arrival) Permit {
    switch (arrival.via) {
        .place_from_entry_edge => {},
        .entry_unit => |from| {
            const profile = reader.profile(from.unit);
            for (profile.abilities) |printed| {
                if (printed.id == .infested_drop) break;
            } else return .{ .refused = .target_illegal };
        },
        else => return .{ .refused = .not_eligible_now },
    }
    return .{ .allowed = .{
        .place = 1800,
        .enemy_distance_more_than = 1000,
        .ends_activation = true,
    } };
}

/// Armed and Ready: a Biological Unit from a table edge, more than 10 inches from enemies, when
/// no other friendly Biological Unit has deployed this Round.
const armed_and_ready: Ability = .{
    .kind = .active,
    .check = refuseUse,
    .resolve = resolveNothing,
    .arrive = armedArrive,
};

fn armedArrive(reader: *const engine.Reader, arrival: Arrival) Permit {
    if (arrival.via != .table_edge) return .{ .refused = .not_eligible_now };
    if (!reader.hasTag(arrival.unit, .biological)) return .{ .refused = .target_illegal };
    if (engine.arrival.anotherDeployedThisRound(reader, arrival.unit, .biological)) {
        return .{ .refused = .ability_used_up };
    }
    return .{ .allowed = .{ .enemy_distance_more_than = 1000 } };
}

fn refuseUse(_: *const engine.Reader, _: engine.abilities.Use) ?engine.Rejection {
    return .not_eligible_now;
}

fn resolveNothing(_: *engine.Ctx, _: engine.abilities.Use) engine.Exec.Error!void {}

fn usedEvent(events: []const engine.Event) ?engine.Event.AbilityUsed {
    for (events) |event| {
        if (event == .ability_used) return event.ability_used;
    }
    return null;
}

test "Armed and Ready deploys from a side edge, exhausting the card" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    const result = try s.command(0, fromLeft(marines, at(300, 1500), left_edge));
    const used = usedEvent(result.accepted).?;
    try expectEqual(.armed_and_ready, used.ability);
    try expectEqual(marines, used.unit.?);
    const deployed = s.state.public.findUnit(marines).?;
    try expect(deployed.onBattlefield());
    try expectEqual(at(300, 1500), deployed.models[0].position);
    try expect(s.state.public.players[0].cards[0].exhausted);
}

test "Armed and Ready is refused after another Biological Unit deployed this Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    _ = try put(&s, 0, &.{at(900, 300)});
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    const result = try s.command(0, fromLeft(marines, at(300, 1500), left_edge));
    try expectEqual(.ability_used_up, result.rejected);
}

fn fromTop(unit: engine.UnitId, edge: engine.EdgeRef, x: i32) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .from = at(x, -radius),
        .to = at(x, 300),
        .via = .{ .table_edge = .{ .edge = edge, .enabler = .{ .card = 0 } } },
    } };
}

test "R-113 a table edge Deploy is refused where it overlaps any player's Entry Edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    // Red's own top stretch ends at 18 inches; Blue's starts at 36.
    const own: engine.EdgeRef = .{ .side = .top, .from = 1700, .to = 2200 };
    const theirs: engine.EdgeRef = .{ .side = .top, .from = 3000, .to = 3601 };
    try expectEqual(.deploy_refused, (try s.command(0, fromTop(marines, own, 2000))).rejected);
    try expectEqual(.deploy_refused, (try s.command(0, fromTop(marines, theirs, 3100))).rejected);
    // Between the two, sharing only their ends, is no one's.
    const between: engine.EdgeRef = .{ .side = .top, .from = 1800, .to = 3600 };
    _ = (try s.command(0, fromTop(marines, between, 2500))).accepted;
}

/// A Ctx as player 1's ComSat Station has one.
fn comsat(s: *GameScenario, exec: *engine.Exec) engine.Ctx {
    exec.* = .{ .arena = s.arena.allocator(), .state = &s.state };
    return .{
        .exec = exec,
        .reader = s.reader(),
        .player = 1,
        .ability = .comsat_station,
        .resolving_floor = s.state.resolving.len,
    };
}

test "ComSat Station denies an edge to the enemy until the End of the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    var exec: engine.Exec = undefined;
    var ctx = comsat(&s, &exec);
    // An Entry Edge cannot be selected.
    const entry: engine.EdgeRef = .{ .side = .top, .from = 0, .to = 900 };
    try expectEqual(.target_illegal, (try engine.arrival.denyEdge(&ctx, 0, entry)).?);
    const whole_left: engine.EdgeRef = .{ .side = .left, .from = 0, .to = 3600 };
    try expectEqual(null, try engine.arrival.denyEdge(&ctx, 0, whole_left));
    const denied = try s.command(0, fromLeft(marines, at(300, 1500), left_edge));
    try expectEqual(.deploy_refused, denied.rejected);
    try s.apply(.round_cleaned_up);
    _ = (try s.command(0, fromLeft(marines, at(300, 1500), left_edge))).accepted;
}

fn ambush(unit: engine.UnitId, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .to = to,
        .via = .{ .place_from_entry_edge = .{ .enabler = .{ .unit = unit } } },
    } };
}

test "Burrow Ambush sets the Unit Wholly Within 18 inches of its Entry Edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const roaches = try s.unit(0, .roach, 2, &.{.burrow_ambush});
    const plain = try s.unit(0, .roach, 2, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    // Red's top Entry Edge runs from 0 to 18 inches along y = 0.
    const far = try s.command(0, ambush(roaches, at(900, 1800 - radius + 1)));
    try expectEqual(.target_out_of_range, far.rejected);
    try expectEqual(.not_eligible_now, (try s.command(0, ambush(plain, at(900, 900)))).rejected);
    const result = try s.command(0, ambush(roaches, at(900, 1800 - radius)));
    try expectEqual(.burrow_ambush, usedEvent(result.accepted).?.ability);
    const deployed = s.state.public.findUnit(roaches).?;
    try expectEqual(at(900, 1800 - radius), deployed.models[0].position);
    try expect(deployed.in_coherency);
    try expectEqual(.movement, deployed.activated_in.?);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "Burrow Ambush sets no Model within 10 inches of an enemy Model" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    _ = try put(&s, 1, &.{at(900 + 1000 + 2 * radius, 900)});
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    try expectEqual(.deploy_refused, (try s.command(0, ambush(roach, at(900, 900)))).rejected);
    _ = (try s.command(0, ambush(roach, at(899, 900)))).accepted;
}

test "FAQ Burrow Ambush from Zagara's Base, which counts as an Entry Edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const zagara = try s.unit(0, .zagara, 1, &.{});
    try s.place(zagara, &.{at(1500, 600)});
    const queen = try s.unit(0, .queen, 1, &.{});
    try s.place(queen, &.{at(1500, 900)});
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    const through = struct {
        fn command(unit: engine.UnitId, from: engine.UnitId, to: Point) engine.Command {
            return .{ .deploy = .{
                .unit = unit,
                .to = to,
                .via = .{ .entry_unit = .{ .unit = from, .enabler = .{ .unit = unit } } },
            } };
        }
    };
    // Far beyond 18 inches of Red's Entry Edges, within 18 of Zagara.
    const to = at(1500, 2200);
    const queen_refused = try s.command(0, through.command(roach, queen, to));
    try expectEqual(.target_illegal, queen_refused.rejected);
    const result = try s.command(0, through.command(roach, zagara, to));
    try expectEqual(.burrow_ambush, usedEvent(result.accepted).?.ability);
    try expectEqual(to, s.state.public.findUnit(roach).?.models[0].position);
}

fn placedFrom(unit: engine.UnitId, from: engine.UnitId, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .to = to,
        .via = .{ .place_from = .{ .unit = from, .enabler = .{ .unit = unit } } },
    } };
}

fn radiusOf(profile: data.UnitProfileId) i32 {
    const millimetres = data.units[@backingInt(profile)].base_diameter_mm;
    return engine.geometry.baseRadiusFromMillimetres(millimetres);
}

test "FAQ Phase Prism sets Artanis in Base-to-Base contact and returns the other Unit" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const zealots = try s.unit(0, .zealot, 2, &.{});
    try s.place(zealots, &.{ at(2000, 1200), at(2000, 1400) });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    const touching = 2000 - radiusOf(.zealot) - radiusOf(.artanis);
    const apart = try s.command(0, placedFrom(artanis, zealots, at(touching - 3, 1200)));
    try expectEqual(.target_out_of_range, apart.rejected);
    const result = try s.command(0, placedFrom(artanis, zealots, at(touching, 1200)));
    try expectEqual(.phase_prism, usedEvent(result.accepted).?.ability);
    try expectEqual(at(touching, 1200), s.state.public.findUnit(artanis).?.models[0].position);
    const returned = s.state.public.findUnit(zealots).?;
    try expect(!returned.onBattlefield());
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "Rapid Reinforcements: PLACE (10) from another Unit, never within 8 inches of an enemy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try put(&s, 0, &.{at(1500, 1500)});
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    const beyond = try s.command(0, placedFrom(raiders, marines, at(1500, 499)));
    try expectEqual(.target_out_of_range, beyond.rejected);
    // 8 inches from the Base's edge at (1500, 2500).
    const near = try put(&s, 1, &.{at(1500 + 800 + 2 * radius, 2500)});
    const close = try s.command(0, placedFrom(raiders, marines, at(1500, 2500)));
    try expectEqual(.deploy_refused, close.rejected);
    _ = near;
    _ = (try s.command(0, placedFrom(raiders, marines, at(1500, 500)))).accepted;
    try expect(s.state.public.findUnit(raiders).?.onBattlefield());
}

test "FAQ Rapid Reinforcements never PLACE from a Structure" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const launcher = try s.unit(0, .bile_launcher, 1, &.{});
    try s.place(launcher, &.{at(1500, 1500)});
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    const result = try s.command(0, placedFrom(raiders, launcher, at(1500, 1000)));
    try expectEqual(.target_illegal, result.rejected);
}

fn dropped(unit: engine.UnitId, zagara: engine.UnitId, from: Point, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .from = from,
        .to = to,
        .via = .{ .entry_unit = .{ .unit = zagara, .enabler = .{ .unit = zagara } } },
    } };
}

test "Infested Drop: a Deploy from Zagara's Base, a combined Supply of 1 each Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const zagara = try s.unit(0, .zagara, 1, &.{});
    try s.place(zagara, &.{at(1500, 1500)});
    const first = try s.unit(0, .roach, 2, &.{});
    const second = try s.unit(0, .roach, 2, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    const contact = 1500 + radiusOf(.zagara) + radius;
    const gap = try s.command(0, dropped(first, zagara, at(contact + 3, 1500), at(1900, 1500)));
    try expectEqual(.deploy_refused, gap.rejected);
    // Beyond the Roaches' 4 inch Speed from the Base.
    const too_far = dropped(first, zagara, at(contact, 1500), at(contact + 401, 1500));
    try expectEqual(.path_too_long, (try s.command(0, too_far)).rejected);
    const result = try s.command(0, dropped(first, zagara, at(contact, 1500), at(1900, 1500)));
    try expectEqual(.infested_drop, usedEvent(result.accepted).?.ability);
    try expect(s.state.public.findUnit(first).?.onBattlefield());
    try s.decide(.{ .activation = .{ .player = 0 } });
    const again = dropped(second, zagara, at(contact, 1500), at(1900, 1250));
    try expectEqual(.not_enough_supply, (try s.command(0, again)).rejected);
    try s.apply(.round_cleaned_up);
    _ = (try s.command(0, again)).accepted;
}

/// A Ctx as player 0's indicator ability has one at the End of the Round.
fn indicatorUser(s: *GameScenario, exec: *engine.Exec) engine.Ctx {
    exec.* = .{ .arena = s.arena.allocator(), .state = &s.state };
    return .{
        .exec = exec,
        .reader = s.reader(),
        .player = 0,
        .ability = .ventral_sacs,
        .resolving_floor = s.state.resolving.len,
        .lookup = &lookup,
    };
}

fn indicator(s: *GameScenario, centre: Point) !u16 {
    const id = engine.tokens.nextId(&s.state.public);
    try s.apply(.{ .token_added = .{
        .id = id,
        .kind = .faction_indicator,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = centre, .radius = 50 },
    } });
    return id;
}

test "FAQ a Faction Indicator deploy: the Leading Model in Base-to-Base contact with it" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    s.state.public.players[1].cards = &.{.{ .card = .{ .tactical = .overcharged_nexus } }};
    const token = try indicator(&s, at(1500, 1500));
    const marines = try s.unit(0, .marine, 4, &.{});
    var exec: engine.Exec = undefined;
    var ctx = indicatorUser(&s, &exec);
    const apart = try engine.arrival.deployAtIndicator(&ctx, marines, token, .{
        .to = at(1500 + 50 + radius + 3, 1500),
    });
    try expectEqual(.end_illegal, apart.?);
    try expectEqual(.end_illegal, ctx.rejected.?);
    try expectEqual(0, exec.events.items.len);
    ctx.rejected = null;
    heard_via = null;
    const to = at(1500 + 50 + radius, 1500);
    const touching = try engine.arrival.deployAtIndicator(&ctx, marines, token, .{ .to = to });
    try expectEqual(null, touching);
    const deployed = s.state.public.findUnit(marines).?;
    try expectEqual(to, deployed.models[0].position);
    try expect(deployed.in_coherency);
    try expectEqual(token, heard_via.?.faction_indicator.token);
}

test "FAQ an indicator an enemy blocks wastes the deploy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const token = try indicator(&s, at(1500, 1500));
    // Within an inch of every spot touching the indicator.
    _ = try put(&s, 1, &.{at(1500, 1500 - 50 - radius)});
    _ = try put(&s, 1, &.{at(1500, 1500 + 50 + radius)});
    _ = try put(&s, 1, &.{at(1500 - 50 - radius, 1500)});
    _ = try put(&s, 1, &.{at(1500 + 50 + radius, 1500)});
    const marines = try s.unit(0, .marine, 4, &.{});
    var exec: engine.Exec = undefined;
    var ctx = indicatorUser(&s, &exec);
    const diagonal = 50 + radius;
    const blocked = try engine.arrival.deployAtIndicator(&ctx, marines, token, .{
        .to = at(1500 + diagonal * 7 / 10, 1500 + diagonal * 7 / 10 + 1),
    });
    try expectEqual(.end_illegal, blocked.?);
    try expect(!s.state.public.findUnit(marines).?.onBattlefield());
}

test "entered_battlefield names how the Unit came in" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    s.state.public.players[1].cards = &.{.{ .card = .{ .tactical = .overcharged_nexus } }};
    const marines = try s.unit(0, .marine, 4, &.{});
    const others = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    heard_via = null;
    const plain: engine.Command = .{ .deploy = .{
        .unit = others,
        .from = at(900, -radius),
        .to = at(900, 300),
    } };
    _ = (try s.command(0, plain)).accepted;
    try expect(heard_via.? == .entry_edge);
    // Next Round, when Armed and Ready may be used again.
    try s.phase(2, .movement);
    try s.decide(.{ .activation = .{ .player = 0 } });
    _ = (try s.command(0, fromLeft(marines, at(300, 1500), left_edge))).accepted;
    try expectEqual(left_edge, heard_via.?.table_edge.edge);
}

fn stimpack(unit: engine.UnitId) engine.Command {
    return .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .unit = unit },
        .ability = .stimpack,
        .targets = &.{},
        .payment = &.{},
    } };
}

test "Raiders Roll: Stimpack in Reserves at 0 CP, then the Unit must Deploy, and faster" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    // FAQ: abilities do not work in Reserves unless one says so.
    try expectEqual(.unit_in_reserves, (try s.command(0, stimpack(marines))).rejected);
    const used = try s.command(0, stimpack(raiders));
    try expectEqual(.stimpack, usedEvent(used.accepted).?.ability);
    try expectEqual(2, s.state.public.findUnit(raiders).?.damage);
    try expectEqual(.not_eligible_now, (try s.command(0, .end_activation)).rejected);
    // The printed 4 inches and Stimpack's BUFF Speed (3).
    const deploy: engine.Command = .{ .deploy = .{
        .unit = raiders,
        .from = at(900, -radius),
        .to = at(900, 700 - radius),
    } };
    _ = (try s.command(0, deploy)).accepted;
    try expect(s.state.public.findUnit(raiders).?.onBattlefield());
}

test "FAQ Photon Overcharge is not offered for a Deploy from Zagara, an own Entry Edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    s.state.public.players[1].cards = &.{.{ .card = .{ .tactical = .overcharged_nexus } }};
    const zagara = try s.unit(0, .zagara, 1, &.{});
    try s.place(zagara, &.{at(1500, 1500)});
    const roaches = try s.unit(0, .roach, 2, &.{});
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    overcharged = 0;
    heard_via = null;
    const contact = 1500 + radiusOf(.zagara) + radius;
    _ = (try s.command(0, dropped(roaches, zagara, at(contact, 1500), at(1900, 1500)))).accepted;
    try expect(heard_via.? == .entry_unit);
    try expectEqual(0, overcharged);
    // Next Round: Armed and Ready refuses after the Roaches, which are Biological.
    try s.phase(2, .movement);
    try s.decide(.{ .activation = .{ .player = 0 } });
    _ = (try s.command(0, fromLeft(marines, at(300, 1500), left_edge))).accepted;
    try expectEqual(1, overcharged);
}

test "a table edge Deploy ends more than 10 inches from every enemy Model" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    // 10 inches from the Base's edge at (300, 1500), less the two Base radii.
    _ = try put(&s, 1, &.{at(300 + 1000 + 2 * radius, 1500)});
    const marines = try s.unit(0, .marine, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    engine.notify.test_lookup = &lookup;
    defer engine.notify.test_lookup = null;
    const near = try s.command(0, fromLeft(marines, at(300, 1500), left_edge));
    try expectEqual(.deploy_refused, near.rejected);
    _ = (try s.command(0, fromLeft(marines, at(299, 1500), left_edge))).accepted;
}
