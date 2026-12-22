//! The ways a Unit arrives from Reserves other than from its own Entry Edge. The
//! abilities here are the tests' own, standing in for the cards'.

const std = @import("std");
const movement = @import("../actions/movement.zig");
const engine = @import("../root.zig");
const arrival_file = @import("arrival.zig");
const game = @import("../game.zig");
const tokens = @import("tokens.zig");
const deploy_query = @import("../query/deploy.zig");
const deploy_reach = @import("../query/deploy_reach.zig");
const preview_query = @import("../query/preview.zig");
const query_movement = @import("../query/movement.zig");
const run = GameScenario.refusal;
const data = @import("data");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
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

/// Player 0 on Red holding Barracks (Proxy), and an enemy Marine far from the left edge.
fn begin(s: *GameScenario) !engine.UnitId {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    try s.deal(0, &.{.{ .card = .{ .tactical = .barracks_proxy } }});
    const enemy = try s.unit(1, .marine, 1, &.{});
    try s.place(enemy, &.{at(3000, 2000)});
    return enemy;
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
        .ventral_sacs => indicator_deploy,
        else => engine.abilities.ability(id),
    };
}

/// Raiders Roll: nominated to deploy, the Unit may resolve its Stimpack for 1 CP less.
const raiders_roll: Ability = .{ .kind = .passive, .answer = raidersAnswer };

fn raidersAnswer(
    reader: *const engine.rules.Reader,
    holder: engine.abilities.Holder,
    question: *engine.rules.question.Question,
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

/// Stands in for Photon Overcharge, as a passive that only listens; it hears PLACEs (Veil of
/// Shadows) and ended Moves too.
const hearing_arrivals: Ability = .{
    .kind = .passive,
    .triggers = &.{ .entered_battlefield, .place_resolved, .move_ended },
    .on = hearArrival,
};

fn hearArrival(_: *engine.Ctx, occasion: engine.abilities.Occasion) engine.Ctx.Error!void {
    switch (occasion.trigger) {
        .entered_battlefield => |entered| {
            heard_via = entered.via;
            if (arrival_file.otherThanOwnEdge(entered.via)) overcharged += 1;
        },
        .place_resolved => places_heard += 1,
        .move_ended => moves_heard += 1,
        else => {},
    }
}

/// How often the stand-in would have offered Photon Overcharge.
var overcharged: u8 = 0;
var places_heard: u8 = 0;
var moves_heard: u8 = 0;

/// Stands in for Ventral Sacs at the End of the Round: asks which Unit, then deploys it at
/// `indicator_token`.
const indicator_deploy: Ability = .{
    .kind = .active,
    .check = allowUse,
    .resolve = askWhich,
};

var indicator_token: u16 = 0;

fn allowUse(_: *const engine.rules.Reader, _: engine.abilities.Use) ?engine.Rejection {
    return null;
}

fn askWhich(ctx: *engine.Ctx, use: engine.abilities.Use) engine.Ctx.Error!void {
    try ctx.askInput(.{ .player = use.player, .kind = .targets }, deployWhich);
}

fn deployWhich(
    ctx: *engine.Ctx,
    _: engine.Ctx.Waiting,
    answer: engine.Command.AbilityInput,
) engine.Ctx.Error!void {
    const unit = answer.targets[0].unit;
    try arrival_file.deployAtIndicator(ctx, unit, indicator_token, answer.path.?);
}

/// Infested Drop: Zagara's Base counts as an Entry Edge for a combined Supply of 1 each Round.
const infested_drop: Ability = .{ .kind = .passive, .arrive = dropArrive };

fn dropArrive(_: *const engine.rules.Reader, arrival: Arrival) Permit {
    if (arrival.via != .entry_unit) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .supply_per_round_max = 1 } };
}

/// Phase Prism: PLACE (0) from another friendly Unit, which goes back to Reserves; the
/// Activation ends.
const phase_prism: Ability = .{ .kind = .passive, .arrive = prismArrive };

fn prismArrive(_: *const engine.rules.Reader, arrival: Arrival) Permit {
    if (arrival.via != .place_from) return .{ .refused = .not_eligible_now };
    return .{ .allowed = .{ .place = 0, .returns_from_unit = true, .ends_activation = true } };
}

/// Rapid Reinforcements: PLACE (10) from another friendly Unit, not within 8 inches of enemies.
const rapid_reinforcements: Ability = .{ .kind = .passive, .arrive = reinforcementsArrive };

fn reinforcementsArrive(_: *const engine.rules.Reader, arrival: Arrival) Permit {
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

fn burrowArrive(_: *const engine.rules.Reader, arrival: Arrival) Permit {
    // The engine asks the Unit `entry_unit` names whether it serves as an Entry Edge.
    switch (arrival.via) {
        .place_from_entry_edge, .entry_unit => {},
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

fn armedArrive(reader: *const engine.rules.Reader, arrival: Arrival) Permit {
    if (arrival.via != .table_edge) return .{ .refused = .not_eligible_now };
    if (!reader.hasTag(arrival.unit, .biological)) return .{ .refused = .target_illegal };
    if (arrival_file.anotherDeployedThisRound(reader, arrival.unit, .biological)) {
        return .{ .refused = .ability_used_up };
    }
    return .{ .allowed = .{ .enemy_distance_more_than = 1000 } };
}

fn refuseUse(_: *const engine.rules.Reader, _: engine.abilities.Use) ?engine.Rejection {
    return .not_eligible_now;
}

fn resolveNothing(_: *engine.Ctx, _: engine.abilities.Use) engine.Ctx.Error!void {}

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
    s.useAbilities(&lookup);
    const result = try s.command(0, fromLeft(marines, at(300, 1500), left_edge));
    const used = usedEvent(result.accepted).?;
    try expectEqual(.armed_and_ready, used.ability);
    try expectEqual(marines, used.unit.?);
    const deployed = s.unitOf(marines);
    try expect(deployed.onBattlefield());
    try expectEqual(at(300, 1500), deployed.models[0].position);
    try expect(s.view().players[0].cards[0].exhausted);
}

test "Armed and Ready is refused after another Biological Unit deployed this Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    _ = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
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
    s.useAbilities(&lookup);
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
fn comsat(s: *GameScenario) engine.Ctx {
    s.useAbilities(&lookup);
    return s.ctx(1, .comsat_station);
}

test "ComSat Station denies an edge to the enemy until the End of the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
    var ctx = comsat(&s);
    // An Entry Edge cannot be selected.
    const entry: engine.EdgeRef = .{ .side = .top, .from = 0, .to = 900 };
    try expectEqual(.target_illegal, (try run(&ctx, arrival_file.denyEdge(&ctx, 0, entry))).?);
    const whole_left: engine.EdgeRef = .{ .side = .left, .from = 0, .to = 3600 };
    try expectEqual(null, try run(&ctx, arrival_file.denyEdge(&ctx, 0, whole_left)));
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
    s.useAbilities(&lookup);
    // Red's top Entry Edge runs from 0 to 18 inches along y = 0.
    const far = try s.command(0, ambush(roaches, at(900, 1800 - radius + 1)));
    try expectEqual(.target_out_of_range, far.rejected);
    try expectEqual(.not_eligible_now, (try s.command(0, ambush(plain, at(900, 900)))).rejected);
    const result = try s.command(0, ambush(roaches, at(900, 1800 - radius)));
    try expectEqual(.burrow_ambush, usedEvent(result.accepted).?.ability);
    const deployed = s.unitOf(roaches);
    try expectEqual(at(900, 1800 - radius), deployed.models[0].position);
    try expect(deployed.in_coherency);
    try expectEqual(.movement, deployed.activated_in.?);
    try expectEqual(1, s.view().decisionTop().?.activation.player);
}

test "Burrow Ambush sets no Model within 10 inches of an enemy Model" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    _ = try s.put(1, .marine, .{ .at = &.{at(900 + 1000 + 2 * radius, 900)} });
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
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
    s.useAbilities(&lookup);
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
    try expectEqual(to, s.unitOf(roach).models[0].position);
}

fn placedFrom(unit: engine.UnitId, from: engine.UnitId, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .to = to,
        .via = .{ .place_from = .{ .unit = from, .enabler = .{ .unit = unit } } },
    } };
}

fn radiusOf(profile: data.UnitProfileId) i32 {
    return engine.base_size.fixtureRadius(profile);
}

test "FAQ Phase Prism sets Artanis in Base-to-Base contact and returns the other Unit" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    try s.deal(1, &.{.{ .card = .{ .tactical = .overcharged_nexus } }});
    const zealots = try s.unit(0, .zealot, 2, &.{});
    try s.place(zealots, &.{ at(2000, 1200), at(2000, 1400) });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
    places_heard = 0;
    const touching = 2000 - radiusOf(.zealot) - radiusOf(.artanis);
    const apart = try s.command(0, placedFrom(artanis, zealots, at(touching - 3, 1200)));
    try expectEqual(.target_out_of_range, apart.rejected);
    const result = try s.command(0, placedFrom(artanis, zealots, at(touching, 1200)));
    try expectEqual(.phase_prism, usedEvent(result.accepted).?.ability);
    try expectEqual(at(touching, 1200), s.unitOf(artanis).models[0].position);
    const returned = s.unitOf(zealots);
    try expect(!returned.onBattlefield());
    // Photon Overcharge is the passive stand-in, so no Reaction window waits for player 1.
    try expectEqual(1, s.view().decisionTop().?.activation.player);
    // Veil of Shadows hears a PLACE.
    try expectEqual(1, places_heard);
}

/// `lookup`, but with the engine's own Photon Overcharge, a Reaction that opens a window.
fn withRealPhotonOvercharge(id: data.AbilityId) Ability {
    if (id == .photon_overcharge) return engine.abilities.ability(id);
    return lookup(id);
}

test "FAQ Phase Prism opens the enemy's Photon Overcharge window, which it may decline" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    try s.deal(1, &.{.{ .card = .{ .tactical = .overcharged_nexus } }});
    const zealots = try s.unit(0, .zealot, 2, &.{});
    try s.place(zealots, &.{ at(2000, 1200), at(2000, 1400) });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&withRealPhotonOvercharge);
    const touching = 2000 - radiusOf(.zealot) - radiusOf(.artanis);
    const result = try s.command(0, placedFrom(artanis, zealots, at(touching, 1200)));
    try expectEqual(.phase_prism, usedEvent(result.accepted).?.ability);
    // Player 1 declines Photon Overcharge, the engine's own Reaction.
    _ = (try s.command(1, .decline_reaction)).accepted;
    try expectEqual(1, s.view().decisionTop().?.activation.player);
}

test "Rapid Reinforcements: PLACE (10) from another Unit, never within 8 inches of an enemy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.put(0, .marine, .{ .at = &.{at(1500, 1500)} });
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
    const beyond = try s.command(0, placedFrom(raiders, marines, at(1500, 499)));
    try expectEqual(.target_out_of_range, beyond.rejected);
    // 8 inches from the Base's edge at (1500, 2500).
    const near = try s.put(1, .marine, .{ .at = &.{at(1500 + 800 + 2 * radius, 2500)} });
    const close = try s.command(0, placedFrom(raiders, marines, at(1500, 2500)));
    try expectEqual(.deploy_refused, close.rejected);
    _ = near;
    _ = (try s.command(0, placedFrom(raiders, marines, at(1500, 500)))).accepted;
    try expect(s.unitOf(raiders).onBattlefield());
}

test "FAQ Rapid Reinforcements never PLACE from a Structure" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const launcher = try s.unit(0, .bile_launcher, 1, &.{});
    try s.place(launcher, &.{at(1500, 1500)});
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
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
    s.useAbilities(&lookup);
    const contact = 1500 + radiusOf(.zagara) + radius;
    const gap = try s.command(0, dropped(first, zagara, at(contact + 3, 1500), at(1900, 1500)));
    try expectEqual(.deploy_refused, gap.rejected);
    // Beyond the Roaches' 4 inch Speed from the Base.
    const too_far = dropped(first, zagara, at(contact, 1500), at(contact + 401, 1500));
    try expectEqual(.path_too_long, (try s.command(0, too_far)).rejected);
    const result = try s.command(0, dropped(first, zagara, at(contact, 1500), at(1900, 1500)));
    try expectEqual(.infested_drop, usedEvent(result.accepted).?.ability);
    try expect(s.unitOf(first).onBattlefield());
    try s.decide(.{ .activation = .{ .player = 0 } });
    const again = dropped(second, zagara, at(contact, 1500), at(1900, 1250));
    try expectEqual(.not_enough_supply, (try s.command(0, again)).rejected);
    try s.apply(.round_cleaned_up);
    _ = (try s.command(0, again)).accepted;
}

/// A Ctx as player 0's indicator ability has one at the End of the Round.
fn indicatorUser(s: *GameScenario) engine.Ctx {
    s.useAbilities(&lookup);
    return s.ctx(0, .ventral_sacs);
}

fn indicator(s: *GameScenario, centre: Point) !u16 {
    const id = tokens.nextId(s.view());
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
    try s.deal(1, &.{.{ .card = .{ .tactical = .overcharged_nexus } }});
    const token = try indicator(&s, at(1500, 1500));
    const marines = try s.unit(0, .marine, 4, &.{});
    var ctx = indicatorUser(&s);
    const apart = try run(&ctx, arrival_file.deployAtIndicator(&ctx, marines, token, .{
        .to = at(1500 + 50 + radius + 3, 1500),
    }));
    try expectEqual(.end_illegal, apart.?);
    try expectEqual(.end_illegal, ctx.rejected.?);
    try expectEqual(0, s.emitted().len);
    ctx.rejected = null;
    heard_via = null;
    moves_heard = 0;
    places_heard = 0;
    const to = at(1500 + 50 + radius, 1500);
    const touching = try run(
        &ctx,
        arrival_file.deployAtIndicator(&ctx, marines, token, .{ .to = to }),
    );
    try expectEqual(null, touching);
    const deployed = s.unitOf(marines);
    try expectEqual(to, deployed.models[0].position);
    try expect(deployed.in_coherency);
    try expectEqual(token, heard_via.?.faction_indicator.token);
    // A Deploy, not a PLACE.
    try expectEqual(1, moves_heard);
    try expectEqual(0, places_heard);
}

test "checkDeploy at a Faction Indicator says when the spot is in the enemy's Zone of Influence" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    const clear = try indicator(&s, at(1500, 1500));
    var ctx = indicatorUser(&s);
    const reader = ctx.reader;
    const view = s.view();
    const enemy = (try movement.enemyZones(reader.arena, view, 0)).?;
    const box = enemy[0].box;
    const middle = at(@divTrunc(box.min.x + box.max.x, 2), @divTrunc(box.min.y + box.max.y, 2));
    const blocked = try indicator(&s, middle);
    ctx = indicatorUser(&s);
    const out: DeployVia = .{ .faction_indicator = .{ .token = clear } };
    const open = try deploy_query.checkDeployOf(&ctx.reader, marines, at(1600, 1500), out, null);
    try expect(!open.in_zone);
    const in: DeployVia = .{ .faction_indicator = .{ .token = blocked } };
    const shut = try deploy_query.checkDeployOf(&ctx.reader, marines, middle, in, null);
    try expect(shut.in_zone);
}

test "previewMove of a Faction Indicator Deploy refuses a spot in the enemy's Zone of Influence" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    var ctx = indicatorUser(&s);
    const enemy = (try movement.enemyZones(ctx.reader.arena, s.view(), 0)).?;
    const box = enemy[0].box;
    const middle = at(@divTrunc(box.min.x + box.max.x, 2), @divTrunc(box.min.y + box.max.y, 2));
    const token = try indicator(&s, middle);
    ctx = indicatorUser(&s);
    const via: DeployVia = .{ .faction_indicator = .{ .token = token } };
    const move: query_movement.Move = .{ .unit = marines, .leader = 0, .to = middle };
    const arena = ctx.reader.arena;
    const found = try preview_query.previewMove(arena, s.view(), move, &.{}, .{ .via = via });
    try expect(found.check.problem != null);
}

test "checkDeploy at a Faction Indicator gives the range its Leading Model is set within" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    const token = try indicator(&s, at(1500, 1500));
    var ctx = indicatorUser(&s);
    const via: DeployVia = .{ .faction_indicator = .{ .token = token } };
    const found = try deploy_query.checkDeployOf(&ctx.reader, marines, at(4000, 1500), via, null);
    try expectEqual(1, found.starts.len);
    try expectEqual(at(1500, 1500), found.starts[0].a);
    try expectEqual(at(1500, 1500), found.starts[0].b);
    // The farthest centre still in contact: both radii and the contact gap.
    const range: u32 = 50 + radius + engine.geometry.limits.base_contact_gap_max;
    try expectEqual(range, found.range);
    // Where the check itself sets it is inside that range.
    try expect(found.to.x > 1500 + 50 and found.to.x <= 1500 + @as(i32, @intCast(range)));
}

test "DISPLACEMENT: a deploy at an indicator sets a token under the Leading Model beside it" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    try s.deal(1, &.{.{ .card = .{ .tactical = .overcharged_nexus } }});
    const token = try indicator(&s, at(1500, 1500));
    const marines = try s.unit(0, .marine, 1, &.{});
    try s.apply(.{ .token_added = .{
        .id = tokens.nextId(s.view()),
        .kind = .shade,
        .owner = 1,
        .from_unit = null,
        .circle = .{ .centre = at(1700, 1500), .radius = 100 },
        .displacement = true,
    } });
    var ctx = indicatorUser(&s);
    heard_via = null;
    moves_heard = 0;
    const to = at(1500 + 50 + radius, 1500);
    const deploying = arrival_file.deployAtIndicator(&ctx, marines, token, .{ .to = to });
    const deployed = try run(&ctx, deploying);
    try expectEqual(null, deployed);
    // The Leading Model's player is asked; the clock's answer is the spot nearest where it lay.
    try expectEqual(0, s.view().decisionTop().?.displacement.player);
    // Nothing heard of the arrival until the token is set.
    try expectEqual(0, moves_heard);
    try expect(heard_via == null);
    try expect((try s.command(0, .timeout)) == .accepted);
    try expectEqual(1, moves_heard);
    try expectEqual(token, heard_via.?.faction_indicator.token);
    const lead = s.unitOf(marines).models[0];
    const shade = s.view().tokens[s.view().tokens.len - 1].circle;
    try expect(!engine.geometry.circlesOverlap(shade, .{
        .centre = lead.position,
        .radius = lead.base.circle.radius,
    }));
    try expect(engine.geometry.inBaseContact(shade, .{
        .centre = lead.position,
        .radius = lead.base.circle.radius,
    }));
}

test "DISPLACEMENT: the Reaction to an indicator deploy opens once the token is set, once" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    try s.deal(1, &.{.{ .card = .{ .tactical = .overcharged_nexus } }});
    const token = try indicator(&s, at(1500, 1500));
    const marines = try s.unit(0, .marine, 1, &.{});
    try s.apply(.{ .token_added = .{
        .id = tokens.nextId(s.view()),
        .kind = .shade,
        .owner = 1,
        .from_unit = null,
        .circle = .{ .centre = at(1700, 1500), .radius = 100 },
        .displacement = true,
    } });
    s.useAbilities(&withRealPhotonOvercharge);
    var ctx = s.ctx(0, .ventral_sacs);
    const to = at(1500 + 50 + radius, 1500);
    const deploying = arrival_file.deployAtIndicator(&ctx, marines, token, .{ .to = to });
    try expectEqual(null, try run(&ctx, deploying));
    for (s.view().decisions) |pending| try expect(pending != .reaction_window);
    try expect((try s.command(0, .timeout)) == .accepted);
    try expectEqual(1, s.view().decisionTop().?.reaction_window.player);
    _ = (try s.command(1, .decline_reaction)).accepted;
    for (s.view().decisions) |pending| try expect(pending != .reaction_window);
}

test "FAQ an indicator an enemy blocks wastes the deploy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const token = try indicator(&s, at(1500, 1500));
    // Within an inch of every spot touching the indicator.
    _ = try s.put(1, .marine, .{ .at = &.{at(1500, 1500 - 50 - radius)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1500, 1500 + 50 + radius)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1500 - 50 - radius, 1500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1500 + 50 + radius, 1500)} });
    const marines = try s.unit(0, .marine, 4, &.{});
    var ctx = indicatorUser(&s);
    const diagonal = 50 + radius;
    const blocked = try run(&ctx, arrival_file.deployAtIndicator(&ctx, marines, token, .{
        .to = at(1500 + diagonal * 7 / 10, 1500 + diagonal * 7 / 10 + 1),
    }));
    try expectEqual(.end_illegal, blocked.?);
    try expect(!s.unitOf(marines).onBattlefield());
}

test "entered_battlefield names how the Unit came in" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    try s.deal(1, &.{.{ .card = .{ .tactical = .overcharged_nexus } }});
    const marines = try s.unit(0, .marine, 4, &.{});
    const others = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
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
    s.useAbilities(&lookup);
    // FAQ: abilities do not work in Reserves unless one says so.
    try expectEqual(.unit_in_reserves, (try s.command(0, stimpack(marines))).rejected);
    const used = try s.command(0, stimpack(raiders));
    try expectEqual(.stimpack, usedEvent(used.accepted).?.ability);
    try expectEqual(2, s.unitOf(raiders).damage);
    try expectEqual(.not_eligible_now, (try s.command(0, .end_activation)).rejected);
    // The printed 4 inches and Stimpack's BUFF Speed (3).
    const deploy: engine.Command = .{ .deploy = .{
        .unit = raiders,
        .from = at(900, -radius),
        .to = at(900, 700 - radius),
    } };
    _ = (try s.command(0, deploy)).accepted;
    try expect(s.unitOf(raiders).onBattlefield());
}

test "FAQ Photon Overcharge is not offered for a Deploy from Zagara, an own Entry Edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    try s.deal(1, &.{.{ .card = .{ .tactical = .overcharged_nexus } }});
    const zagara = try s.unit(0, .zagara, 1, &.{});
    try s.place(zagara, &.{at(1500, 1500)});
    const roaches = try s.unit(0, .roach, 2, &.{});
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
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
    _ = try s.put(1, .marine, .{ .at = &.{at(300 + 1000 + 2 * radius, 1500)} });
    const marines = try s.unit(0, .marine, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
    const near = try s.command(0, fromLeft(marines, at(300, 1500), left_edge));
    try expectEqual(.deploy_refused, near.rejected);
    _ = (try s.command(0, fromLeft(marines, at(299, 1500), left_edge))).accepted;
}

test "FAQ Burrow Ambush through Zagara uses Infested Drop's Supply for the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const zagara = try s.unit(0, .zagara, 1, &.{});
    try s.place(zagara, &.{at(1500, 1500)});
    // Two Roaches are a Supply of 1.
    const roach = try s.unit(0, .roach, 2, &.{.burrow_ambush});
    const others = try s.unit(0, .roach, 2, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
    const through: engine.Command = .{ .deploy = .{
        .unit = roach,
        .to = at(1500, 2200),
        .via = .{ .entry_unit = .{ .unit = zagara, .enabler = .{ .unit = roach } } },
    } };
    _ = (try s.command(0, through)).accepted;
    try s.decide(.{ .activation = .{ .player = 0 } });
    const contact = 1500 + radiusOf(.zagara) + radius;
    const after = dropped(others, zagara, at(contact, 1500), at(1900, 1500));
    try expectEqual(.not_enough_supply, (try s.command(0, after)).rejected);
}

test "a Unit Deployed this Round and back in Reserves still counts as having Deployed" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const first = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    try s.apply(.{ .unit_returned_to_reserves = .{ .unit = first } });
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
    const result = try s.command(0, fromLeft(marines, at(300, 1500), left_edge));
    try expectEqual(.ability_used_up, result.rejected);
}

/// A platform of Size 2 touching Zagara's Base, at (1500, 1500), on its right.
const raised: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &platform };
const platform_left = 1500 + radiusOf(.zagara);
const platform = [_]engine.geometry.Terrain{.{
    .footprint = &.{
        at(platform_left, 1300),
        at(platform_left + 400, 1300),
        at(platform_left + 400, 1700),
        at(platform_left, 1700),
    },
    .size = 2,
    .kind = .platform,
    .access_points = &.{.{
        .a = at(platform_left + 400, 1300),
        .b = at(platform_left + 400, 1700),
    }},
}};

test "FAQ a Unit deploys from Zagara's Base only at her own elevation" {
    var s = GameScenario.init(raised);
    defer s.deinit();
    _ = try begin(&s);
    const zagara = try s.unit(0, .zagara, 1, &.{});
    try s.place(zagara, &.{at(1500, 1500)});
    const roaches = try s.unit(0, .roach, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
    const touching = radiusOf(.zagara) + radius;
    const onto = dropped(roaches, zagara, at(1500 + touching, 1500), at(1500 + touching, 1500));
    try expectEqual(.deploy_refused, (try s.command(0, onto)).rejected);
    const level = dropped(roaches, zagara, at(1500 - touching, 1500), at(1100, 1500));
    _ = (try s.command(0, level)).accepted;
}

/// A Unit that has never been on the battlefield: no Models yet, so Closed Lists hide it.
fn hiddenUnit(s: *GameScenario, profile: data.UnitProfileId, count: u8) !engine.UnitId {
    const id = try s.unit(0, profile, count, &.{});
    var unit = s.unitOf(id).*;
    unit.models = &.{};
    unit.model_count_starting = count;
    try s.replaceUnit(unit);
    return id;
}

test "Raiders Roll under Closed Lists reveals the Unit before its Stimpack" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    s.roster(.closed);
    const raiders = try hiddenUnit(&s, .raynors_raider, 1);
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
    const hidden = try game.view(s.arena.allocator(), &s.state, 1);
    try expectEqual(null, hidden.findUnit(raiders));
    const events = (try s.command(0, stimpack(raiders))).accepted;
    var revealed: ?usize = null;
    var used: ?usize = null;
    for (events, 0..) |event, index| switch (event) {
        .unit_revealed => |unit| if (unit.id == raiders) {
            revealed = index;
        },
        .ability_used => used = used orelse index,
        else => {},
    };
    try expect(revealed.? < used.?);
    const seen = try game.view(s.arena.allocator(), &s.state, 1);
    try expect(seen.findUnit(raiders) != null);
    try expect(!seen.findUnit(raiders).?.onBattlefield());
    const deploy: engine.Command = .{ .deploy = .{
        .unit = raiders,
        .from = at(900, -radius),
        .to = at(900, 300),
    } };
    _ = (try s.command(0, deploy)).accepted;
}

test "Closed Lists: an indicator Deploy names the player's own Unit hidden in Reserves" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    s.roster(.closed);
    try s.deal(0, &.{.{ .card = .{ .tactical = .overlord } }});
    const acting = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    indicator_token = try indicator(&s, at(1500, 1500));
    const hidden = try hiddenUnit(&s, .marine, 4);
    try s.decide(.{ .activation = .{ .player = 0 } });
    s.useAbilities(&lookup);
    try expectEqual(null, try s.useNow(.{
        .unit = acting,
        .owner = .{ .card = 0 },
        .ability = .ventral_sacs,
        .targets = &.{},
        .payment = &.{},
    }));
    const answer: engine.Command.AbilityInput = .{
        .targets = &.{.{ .unit = hidden }},
        .path = .{ .to = at(1500 + 50 + radius, 1500) },
    };
    try expectEqual(null, try s.input(0, answer));
    try expect(s.unitOf(hidden).onBattlefield());
}

test "ComSat denials stop at the most one Round holds" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    var ctx = comsat(&s);
    for (0..engine.edges_denied_max) |index| {
        const from: i32 = @intCast(index * 400);
        const edge: engine.EdgeRef = .{ .side = .left, .from = from, .to = from + 300 };
        try expectEqual(null, try run(&ctx, arrival_file.denyEdge(&ctx, 0, edge)));
    }
    const more: engine.EdgeRef = .{ .side = .right, .from = 0, .to = 300 };
    try expectEqual(.target_illegal, (try run(&ctx, arrival_file.denyEdge(&ctx, 0, more))).?);
    try expectEqual(engine.edges_denied_max, s.view().players[0].edges_denied.len);
}

/// The ways of `unit`, asked as the client does, with the tests' abilities.
fn waysOf(s: *GameScenario, unit: engine.UnitId) ![]const deploy_query.DeployWay {
    s.useAbilities(&lookup);
    var ctx = s.ctx(0, .burrow_ambush);
    return deploy_query.deployWaysOf(&ctx.reader, unit);
}

/// The Command a client sends for `to`, as the check of `via` resolves it.
fn checkedDeploy(
    s: *GameScenario,
    unit: engine.UnitId,
    to: Point,
    via: DeployVia,
) !struct { check: deploy_query.DeployCheck, command: engine.Command } {
    s.useAbilities(&lookup);
    var ctx = s.ctx(0, .burrow_ambush);
    const check = try deploy_query.checkDeployOf(&ctx.reader, unit, to, via, null);
    return .{ .check = check, .command = .{ .deploy = .{
        .unit = unit,
        .from = check.from,
        .to = check.to,
        .via = check.via,
    } } };
}

test "the ways to Deploy are the own Entry Edge and every arrival an ability allows" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    const plain = try s.unit(0, .roach, 1, &.{});
    const zagara = try s.unit(0, .zagara, 1, &.{});
    try s.place(zagara, &.{at(1500, 600)});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const found = try waysOf(&s, roach);
    const Tag = std.meta.Tag(DeployVia);
    // A Roach is not Biological: the card gives it no table edge.
    // Through Zagara twice: by the Unit's own Burrow Ambush, and by her Infested Drop.
    const tags = [_]Tag{ .entry_edge, .place_from_entry_edge, .entry_unit, .entry_unit };
    try expectEqual(tags.len, found.len);
    for (tags, found) |tag, way| try expectEqual(tag, std.meta.activeTag(way.via));
    try expectEqual(null, found[0].ability);
    try expectEqual(.burrow_ambush, found[1].ability.?);
    // Without the upgrade: the Edge and Zagara.
    try expectEqual(2, (try waysOf(&s, plain)).len);
}

test "checkDeploy pulls a PLACE spot back into range of the Entry Edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .place_from_entry_edge = .{ .enabler = .{ .unit = roach } } };
    const far = try checkedDeploy(&s, roach, at(900, 2500), via);
    try expect(far.check.placed);
    try expect(far.check.within);
    try expectEqual(at(900, 1800 - radius), far.check.to);
    try expectEqual(null, far.check.from);
    _ = (try s.command(0, far.command)).accepted;
}

test "checkDeploy keeps a pulled PLACE spot wholly on the table" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .place_from_entry_edge = .{ .enabler = .{ .unit = roach } } };
    // On the table's left side, past the end of the reach from the top Entry Edge.
    const found = try checkedDeploy(&s, roach, at(0, 2000), via);
    try expect(found.check.within);
    try expectEqual(at(radius, 1800 - radius), found.check.to);
    _ = (try s.command(0, found.command)).accepted;
}

test "checkDeploy pulls a PLACE spot back into range of the Unit it is set from" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    try s.place(raiders, &.{at(2000, 1200)});
    const marines = try s.unit(0, .marine, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .place_from = .{
        .unit = raiders,
        .enabler = .{ .unit = raiders },
    } };
    const found = try checkedDeploy(&s, marines, at(0, 1200), via);
    try expect(found.check.within);
    // PLACE (10): Wholly Within 10 inches of the Raider's Base.
    const west = 2000 - (radiusOf(.raynors_raider) + 1000 - radius);
    try expectEqual(at(west, 1200), found.check.to);
    _ = (try s.command(0, found.command)).accepted;
}

test "checkDeploy says how far from where a PLACE may set the Leading Model" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const raiders = try s.unit(0, .raynors_raider, 2, &.{});
    try s.place(raiders, &.{ at(2000, 1200), at(2000, 1400) });
    const marines = try s.unit(0, .marine, 1, &.{});
    const roach = try s.unit(0, .roach, 1, &.{.burrow_ambush});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const from: DeployVia = .{ .place_from = .{
        .unit = raiders,
        .enabler = .{ .unit = raiders },
    } };
    const near = (try checkedDeploy(&s, marines, at(0, 0), from)).check;
    // PLACE (10) from either Raider's Base: a circle round each.
    try expectEqual(2, near.starts.len);
    try expectEqual(at(2000, 1400), near.starts[1].a);
    try expectEqual(at(2000, 1400), near.starts[1].b);
    try expectEqual(1000 - radius + radiusOf(.raynors_raider), @as(i32, @intCast(near.range)));
    const burrow: DeployVia = .{ .place_from_entry_edge = .{ .enabler = .{ .unit = roach } } };
    const edge = (try checkedDeploy(&s, roach, at(0, 0), burrow)).check;
    try std.testing.expectEqualSlices(engine.geometry.Segment, edge.edges, edge.starts);
    try expectEqual(1800 - radius, @as(i32, @intCast(edge.range)));
}

test "a table edge Deploy starts on the free stretch nearest the spot" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    // The card offers a Biological Unit a table edge.
    try expectEqual(.table_edge, std.meta.activeTag((try waysOf(&s, marines))[1].via));
    const asked: DeployVia = .{ .table_edge = .{ .edge = left_edge, .enabler = .{ .card = 0 } } };
    const found = try checkedDeploy(&s, marines, at(300, 1500), asked);
    try expectEqual(.left, found.check.via.table_edge.edge.side);
    try expectEqual(at(-radius, 1500), found.check.from.?);
    try expect(found.check.within);
    _ = (try s.command(0, found.command)).accepted;
}

test "a Deploy from a Unit is snapped into Base-to-Base contact with it" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const zealots = try s.unit(0, .zealot, 2, &.{});
    try s.place(zealots, &.{ at(2000, 1200), at(2000, 1400) });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    // Phase Prism: PLACE (0).
    const via: DeployVia = .{ .place_from = .{
        .unit = zealots,
        .enabler = .{ .unit = artanis },
    } };
    const found = try checkedDeploy(&s, artanis, at(1500, 900), via);
    try expect(found.check.within);
    _ = (try s.command(0, found.command)).accepted;
}

test "a Deploy through a Unit starts at its Base, towards the spot" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const zagara = try s.unit(0, .zagara, 1, &.{});
    try s.place(zagara, &.{at(1500, 600)});
    const roach = try s.unit(0, .roach, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .entry_unit = .{ .unit = zagara, .enabler = .{ .unit = zagara } } };
    const found = try checkedDeploy(&s, roach, at(1500, 900), via);
    try expect(!found.check.placed);
    try expect(found.check.within);
    _ = (try s.command(0, found.command)).accepted;
}

test "a Deploy from a Unit is never snapped onto another of its Models" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const zealots = try s.unit(0, .zealot, 2, &.{});
    const apart = 2 * radiusOf(.zealot);
    try s.place(zealots, &.{ at(2000, 1200), at(2000, 1200 + apart) });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .place_from = .{
        .unit = zealots,
        .enabler = .{ .unit = artanis },
    } };
    // The first Model's contact point towards this spot lies on the second.
    const found = try checkedDeploy(&s, artanis, at(2100, 1300), via);
    try expect(found.check.within);
    _ = (try s.command(0, found.command)).accepted;
}

test "R-113 a table edge Deploy starts beside a denied stretch, not on it" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    try s.apply(.{ .edge_denied = .{ .player = 0, .side = .left, .from = 1000, .to = 2000 } });
    const asked: DeployVia = .{ .table_edge = .{ .edge = left_edge, .enabler = .{ .card = 0 } } };
    // Level with the denied stretch: the start is its end, on the free edge above it.
    const beside = try checkedDeploy(&s, marines, at(300, 1400), asked);
    try expectEqual(at(-radius, 1000), beside.check.from.?);
    const found = try checkedDeploy(&s, marines, at(300, 900), asked);
    const edge = found.check.via.table_edge.edge;
    try expectEqual(.left, edge.side);
    try expectEqual(0, edge.from);
    try expectEqual(1000, edge.to);
    _ = (try s.command(0, found.command)).accepted;
}

/// Where `via` lets the Leading Model of `unit` end, asked as the client does.
fn shadeOf(s: *GameScenario, unit: engine.UnitId, via: DeployVia) !engine.query.Shading {
    s.useAbilities(&lookup);
    var ctx = s.ctx(0, .burrow_ambush);
    return deploy_reach.deployReachOf(&ctx.reader, .{ .unit = unit, .via = via });
}

/// The shading's cell nearest `point`: '#' where the Deploy may end, '.' elsewhere.
fn shaded(shading: engine.query.Shading, point: Point) u8 {
    const step: i32 = @intCast(shading.step);
    const across = @divFloor(point.x - shading.first.x + @divTrunc(step, 2), step);
    const down = @divFloor(point.y - shading.first.y + @divTrunc(step, 2), step);
    if (across < 0 or down < 0 or across >= shading.columns or down >= shading.rows) return '.';
    const index = @as(usize, @intCast(down)) * shading.columns + @as(usize, @intCast(across));
    return shading.cells[index];
}

fn anyOpen(shading: engine.query.Shading) bool {
    return std.mem.findScalar(u8, shading.cells, '#') != null;
}

test "deployReach Burrow Ambush: '#' within 18 inches of the Entry Edge, and Confirm agrees" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const roaches = try s.unit(0, .roach, 2, &.{.burrow_ambush});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .place_from_entry_edge = .{ .enabler = .{ .unit = roaches } } };
    const shading = try shadeOf(&s, roaches, via);
    try expectEqual('#', shaded(shading, at(900, 1725)));
    try expectEqual('.', shaded(shading, at(900, 1775)));
    _ = (try s.command(0, ambush(roaches, at(900, 1725)))).accepted;
}

test "deployReach Rapid Reinforcements: not within 8 inches of an enemy, nor out of range" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.put(0, .marine, .{ .at = &.{at(1500, 1500)} });
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    _ = try s.put(1, .marine, .{ .at = &.{at(1500 + 800 + 2 * radius, 2500)} });
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .place_from = .{ .unit = marines, .enabler = .{ .unit = raiders } } };
    const shading = try shadeOf(&s, raiders, via);
    try expectEqual('#', shaded(shading, at(1500, 500)));
    const beyond = try s.command(0, placedFrom(raiders, marines, at(1500, 475)));
    try expectEqual(.target_out_of_range, beyond.rejected);
    try expectEqual('.', shaded(shading, at(1500, 475)));
    try expectEqual('.', shaded(shading, at(1500, 2500)));
    _ = (try s.command(0, placedFrom(raiders, marines, at(1500, 500)))).accepted;
}

test "deployReach Zagara: no '#' from a start off her elevation" {
    var s = GameScenario.init(raised);
    defer s.deinit();
    _ = try begin(&s);
    const zagara = try s.unit(0, .zagara, 1, &.{});
    try s.place(zagara, &.{at(1500, 1500)});
    const roaches = try s.unit(0, .roach, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .entry_unit = .{ .unit = zagara, .enabler = .{ .unit = zagara } } };
    const shading = try shadeOf(&s, roaches, via);
    const touching = radiusOf(.zagara) + radius;
    try expectEqual('.', shaded(shading, at(1500 + touching, 1500)));
    try expectEqual('.', shaded(shading, at(1500 + touching + 100, 1500)));
    try expectEqual('#', shaded(shading, at(1100, 1500)));
    const level = dropped(roaches, zagara, at(1500 - touching, 1500), at(1100, 1500));
    _ = (try s.command(0, level)).accepted;
}

test "deployReach Phase Prism: the contact ring, and Confirm accepts a '#' cell" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const zealots = try s.unit(0, .zealot, 2, &.{});
    try s.place(zealots, &.{ at(2000, 1200), at(2000, 1400) });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .place_from = .{ .unit = zealots, .enabler = .{ .unit = artanis } } };
    const shading = try shadeOf(&s, artanis, via);
    const touching = 2000 - radiusOf(.zealot) - radiusOf(.artanis);
    try expectEqual('#', shaded(shading, at(touching, 1200)));
    try expectEqual('.', shaded(shading, at(touching - 200, 1200)));
    const found = try checkedDeploy(&s, artanis, at(touching, 1200), via);
    _ = (try s.command(0, found.command)).accepted;
}

/// The Phase Prism ring's cell at the zealots' left, with a platform from `left` to `right`.
fn prismCell(left: i32, right: i32) !u8 {
    const raised_ring: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{.{
        .footprint = &.{ at(left, 1100), at(right, 1100), at(right, 1300), at(left, 1300) },
        .size = 3,
        .kind = .platform,
        .access_points = &.{.{ .a = at(right, 1100), .b = at(right, 1300) }},
    }} };
    var s = GameScenario.init(raised_ring);
    defer s.deinit();
    _ = try begin(&s);
    const zealots = try s.unit(0, .zealot, 1, &.{});
    try s.place(zealots, &.{at(2000, 1200)});
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .place_from = .{ .unit = zealots, .enabler = .{ .unit = artanis } } };
    const shading = try shadeOf(&s, artanis, via);
    return shaded(shading, at(2000 - radiusOf(.zealot) - radiusOf(.artanis), 1200));
}

test "deployReach Phase Prism: no '#' where the Base would hang over a platform's edge" {
    const touching = 2000 - radiusOf(.zealot) - radiusOf(.artanis);
    // A platform that holds the whole Base, and one too small for it.
    try expectEqual('#', try prismCell(touching - 400, touching + 400));
    try expectEqual('.', try prismCell(touching - 20, touching + 20));
}

test "deployReach Faction Indicator: the ring is shaded, and blocked by enemies it is not" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const token = try indicator(&s, at(1500, 1500));
    const marines = try s.unit(0, .marine, 4, &.{});
    const via: DeployVia = .{ .faction_indicator = .{ .token = token } };
    const open = try shadeOf(&s, marines, via);
    try expectEqual('#', shaded(open, at(1500 + 50 + radius, 1500)));
    try expectEqual('.', shaded(open, at(1500 + 50 + radius + 100, 1500)));
    _ = try s.put(1, .marine, .{ .at = &.{at(1500, 1500 - 50 - radius)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1500, 1500 + 50 + radius)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1500 - 50 - radius, 1500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1500 + 50 + radius, 1500)} });
    const blocked = try shadeOf(&s, marines, via);
    try expect(!anyOpen(blocked));
}

test "deployReach Armed and Ready: the side edge is shaded, Entry Edge stretches are not" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .table_edge = .{ .edge = left_edge, .enabler = .{ .card = 0 } } };
    const shading = try shadeOf(&s, marines, via);
    try expectEqual('#', shaded(shading, at(300, 1500)));
    try expectEqual('.', shaded(shading, at(30, 1500)));
    const found = try checkedDeploy(&s, marines, at(300, 2500), via);
    try expectEqual('#', shaded(shading, at(300, 2500)));
    _ = (try s.command(0, found.command)).accepted;
}

test "deployReach of a refused way is all '.'" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    _ = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .table_edge = .{ .edge = left_edge, .enabler = .{ .card = 0 } } };
    try expect(!anyOpen(try shadeOf(&s, marines, via)));
    const result = try s.command(0, fromLeft(marines, at(300, 1500), left_edge));
    try expectEqual(.ability_used_up, result.rejected);
}

test "deployReach Armed and Ready leaves out the Entry Edge's own stretch" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const own: engine.EdgeRef = .{ .side = .top, .from = 1700, .to = 2200 };
    const via: DeployVia = .{ .table_edge = .{ .edge = own, .enabler = .{ .card = 0 } } };
    const shading = try shadeOf(&s, marines, via);
    try expectEqual('.', shaded(shading, at(1000, 300)));
    try expectEqual('#', shaded(shading, at(2500, 300)));
    try expectEqual(.deploy_refused, (try s.command(0, fromTop(marines, own, 2000))).rejected);
}

test "deployReach Armed and Ready: not within 10 inches of an enemy, as Confirm refuses" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    _ = try s.put(1, .marine, .{ .at = &.{at(900, 1500)} });
    const marines = try s.unit(0, .marine, 4, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .table_edge = .{ .edge = left_edge, .enabler = .{ .card = 0 } } };
    const shading = try shadeOf(&s, marines, via);
    try expectEqual('.', shaded(shading, at(300, 1500)));
    try expectEqual('#', shaded(shading, at(300, 2800)));
    const near = try s.command(0, fromLeft(marines, at(300, 1500), left_edge));
    try expectEqual(.deploy_refused, near.rejected);
    const far: engine.EdgeRef = .{ .side = .left, .from = 2500, .to = 3000 };
    _ = (try s.command(0, fromLeft(marines, at(300, 2800), far))).accepted;
}

test "deployReach Rapid Reinforcements from a big Base reaches as far as Confirm accepts" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try begin(&s);
    const zagara = try s.put(0, .zagara, .{ .at = &.{at(2500, 1500)} });
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const via: DeployVia = .{ .place_from = .{ .unit = zagara, .enabler = .{ .unit = raiders } } };
    const shading = try shadeOf(&s, raiders, via);
    const out = 2500 - radiusOf(.zagara) - 1000 + radiusOf(.raynors_raider);
    const end = at(out + 25 - @mod(out, 25), 1500);
    try expectEqual('#', shaded(shading, end));
    _ = (try s.command(0, placedFrom(raiders, zagara, end))).accepted;
}
