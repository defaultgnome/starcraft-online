//! Game tests: the abilities of `abilities/terran/reinforcement_and_transport.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

/// Acropolis: Red enters at the top from 0 to 18 inches and at the bottom from 36 to 54; Blue
/// the other way round. The left and right edges are no one's Entry Edge.
const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
/// A 32 mm Base.
const radius = 63;
const token_radius = 50;
const left_edge: engine.EdgeRef = .{ .side = .left, .from = 1000, .to = 2000 };

const proxy: engine.CardState = .{ .card = .{ .tactical = .barracks_proxy } };
const orbital: engine.CardState = .{ .card = .{ .tactical = .orbital_command } };
const dropship: engine.CardState = .{ .card = .{ .tactical = .dropship } };
const armed_forces: engine.CardState = .{ .card = .{ .faction = .terran_armed_forces } };

/// Player 0 on Red, player 1 on Blue, and `player`'s turn to Activate in the Movement Phase.
fn begin(s: *GameScenario, player: engine.PlayerId) !void {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    try s.activation(.movement, player);
}

fn fromLeft(unit: engine.UnitId, to: Point, enabler: engine.AbilityOwner) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .from = at(-radius, 1500),
        .to = to,
        .via = .{ .table_edge = .{ .edge = left_edge, .enabler = enabler } },
    } };
}

fn listed(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !bool {
    const usable = try engine.query.usableAbilities(s.arena.allocator(), s.view(), unit);
    for (usable) |option| {
        if (option.ability == ability) return true;
    }
    return false;
}

test "Armed and Ready: a Biological Unit from a side edge, no Model Within 10\" of an enemy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    try s.deal(0, &.{proxy});
    // 10 inches from the Base's edge at (300, 1500).
    _ = try s.put(1, .marine, .{ .at = &.{at(300 + 1000 + 2 * radius, 1500)} });
    const goliath = try s.unit(0, .goliath, 1, &.{});
    const marine = try s.unit(0, .marine, 1, &.{});
    const card: engine.AbilityOwner = .{ .card = 0 };
    const mechanical = try s.command(0, fromLeft(goliath, at(200, 1500), card));
    try expectEqual(.target_illegal, mechanical.rejected);
    const near = try s.command(0, fromLeft(marine, at(300, 1500), card));
    try expectEqual(.deploy_refused, near.rejected);
    try expect(try s.command(0, fromLeft(marine, at(299, 1500), card)) == .accepted);
    try expect(s.unitOf(marine).onBattlefield());
    try expect(s.view().players[0].cards[0].exhausted);
}

test "Armed and Ready: not after another Friendly Biological Unit has Deployed this Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    try s.deal(0, &.{proxy});
    _ = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    const marine = try s.unit(0, .marine, 1, &.{});
    const result = try s.command(0, fromLeft(marine, at(300, 1500), .{ .card = 0 }));
    try expectEqual(.ability_used_up, result.rejected);
}

test "Armed and Ready is no ability to use on the battlefield" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    try s.deal(0, &.{proxy});
    const marine = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    try expect(!try listed(&s, marine, .armed_and_ready));
}

test "Internal Tech Module: the Raven Deploys from a side edge, never Within 8\" of an enemy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    const raven = try s.unit(0, .raven, 1, &.{.internal_tech_module});
    const plain = try s.unit(0, .raven, 1, &.{});
    const raven_radius = engine.geometry.baseRadiusFromMillimetres(40);
    // 8 inches from the Raven's Base at (300, 1500).
    _ = try s.put(1, .marine, .{ .at = &.{at(300 + 800 + raven_radius + radius, 1500)} });
    var command = fromLeft(plain, at(299, 1500), .{ .unit = plain });
    command.deploy.from = at(-raven_radius, 1500);
    try expectEqual(.not_eligible_now, (try s.command(0, command)).rejected);
    command = fromLeft(raven, at(300, 1500), .{ .unit = raven });
    command.deploy.from = at(-raven_radius, 1500);
    try expectEqual(.deploy_refused, (try s.command(0, command)).rejected);
    command.deploy.to = at(299, 1500);
    try expect(try s.command(0, command) == .accepted);
    try expect(s.unitOf(raven).onBattlefield());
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

test "Raiders Roll: Stimpack in Reserves for 1 CP less, then the Deploy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    const marine = try s.unit(0, .marine, 1, &.{});
    const raiders = try s.unit(0, .raynors_raider, 1, &.{});
    const refused = try s.use(.{ .unit = marine, .ability = .stimpack });
    try expectEqual(.unit_in_reserves, refused.rejected);
    // No card pays: 1 CP less 1.
    try expect(try s.use(.{ .unit = raiders, .ability = .stimpack }) == .accepted);
    try expectEqual(2, s.unitOf(raiders).damage);
    const deploy: engine.Command = .{ .deploy = .{
        .unit = raiders,
        .from = at(900, -radius),
        .to = at(900, 700 - radius),
    } };
    try expect(try s.command(0, deploy) == .accepted);
}

test "Raiders Roll: on the battlefield Stimpack costs its CP" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    try s.deal(0, &.{armed_forces});
    const raiders = try s.put(0, .raynors_raider, .{ .at = &.{at(900, 900)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = raiders, .stage = .before_action } });
    const unpaid = try s.use(.{ .unit = raiders, .ability = .stimpack });
    try expectEqual(.cost_unpaid, unpaid.rejected);
}

fn comsat(unit: engine.UnitId, edge: *const [1]engine.Target) GameScenario.Use {
    return .{ .unit = unit, .ability = .comsat_station, .owner = .{ .card = 0 }, .targets = edge };
}

test "ComSat Station: the Enemy cannot Deploy from the selected edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 1);
    try s.deal(1, &.{orbital});
    try s.deal(0, &.{proxy});
    const watcher = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    const marine = try s.unit(0, .marine, 1, &.{});
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = watcher, .stage = .before_action } });
    try expect(try listed(&s, watcher, .comsat_station));
    const entry: [1]engine.Target = .{.{ .edge = .{ .side = .top, .from = 0, .to = 900 } }};
    try expectEqual(.target_illegal, (try s.use(comsat(watcher, &entry))).rejected);
    const outside: [1]engine.Target = .{.{ .edge = .{ .side = .left, .from = 0, .to = 3700 } }};
    try expectEqual(.target_illegal, (try s.use(comsat(watcher, &outside))).rejected);
    const left: [1]engine.Target = .{.{ .edge = .{ .side = .left, .from = 0, .to = 3600 } }};
    try expect(try s.use(comsat(watcher, &left)) == .accepted);
    try s.decide(.{ .activation = .{ .player = 0 } });
    const denied = try s.command(0, fromLeft(marine, at(299, 1500), .{ .card = 0 }));
    try expectEqual(.deploy_refused, denied.rejected);
}

fn dustOff(unit: engine.UnitId, point: *const [1]engine.Target) GameScenario.Use {
    return .{
        .unit = unit,
        .ability = .ready_for_dust_off,
        .owner = .{ .card = 0 },
        .targets = point,
    };
}

/// Both players Pass out of the Phases until the End of the Round asks for input.
fn passToRoundEnd(s: *GameScenario) !void {
    for (0..16) |_| {
        const top = s.view().decisionTop().?;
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

/// Player 0 sets the Dropship's indicator at (1500, 1500) and passes to the End of the Round.
fn awaitDustOff(s: *GameScenario) !void {
    try setIndicator(s);
    try passToRoundEnd(s);
}

/// Player 0 sets the Dropship's indicator at (1500, 1500) and ends its Activation.
fn setIndicator(s: *GameScenario) !void {
    try begin(s, 0);
    try s.deal(0, &.{dropship});
    const holder = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2500)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = holder, .stage = .before_action } });
    const point: [1]engine.Target = .{.{ .point = at(1500, 1500) }};
    try expect(try s.use(dustOff(holder, &point)) == .accepted);
    try expect(try s.command(0, .{ .hold = .{ .unit = holder } }) == .accepted);
}

test "FAQ Ready for Dust-Off: the opponent moves onto it; it stays to the End of the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const marine = try s.unit(0, .marine, 1, &.{});
    try setIndicator(&s);
    const blocker = try s.put(1, .marine, .{ .at = &.{at(1900, 1500)} });
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = blocker, .stage = .before_action } });
    const onto: engine.Command = .{ .move = .{ .unit = blocker, .to = at(1500, 1500) } };
    try expect(try s.command(1, onto) == .accepted);
    try passToRoundEnd(&s);
    try expectEqual(1, s.view().tokens.len);
    const wasted: engine.Command = .{ .ability_input = .{
        .targets = &.{.{ .unit = marine }},
        .path = .{ .to = at(1500 + token_radius + radius, 1500) },
    } };
    try expect(try s.command(0, wasted) == .rejected);
    const declined: engine.Command = .{ .ability_input = .{ .decline = true } };
    try expect(try s.command(0, declined) == .accepted);
    try expectEqual(2, s.view().round);
    try expectEqual(0, s.view().tokens.len);
    try expect(!s.unitOf(marine).onBattlefield());
}

test "Ready for Dust-Off: the indicator is set more than 10\" from every Enemy Model" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.sizeTokens(token_radius);
    try begin(&s, 0);
    try s.deal(0, &.{dropship});
    const holder = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1500)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = holder, .stage = .before_action } });
    const edge = 3000 - radius - 1000 - token_radius;
    const near: [1]engine.Target = .{.{ .point = at(edge, 1500) }};
    try expectEqual(.end_illegal, (try s.use(dustOff(holder, &near))).rejected);
    const clear: [1]engine.Target = .{.{ .point = at(edge - 1, 1500) }};
    try expect(try s.use(dustOff(holder, &clear)) == .accepted);
    try expectEqual(.faction_indicator, s.view().tokens[0].kind);
}

test "Ready for Dust-Off: at the End of the Round a Ground Unit Deploys at the indicator" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const marine = try s.unit(0, .marine, 1, &.{});
    const raven = try s.unit(0, .raven, 1, &.{});
    try awaitDustOff(&s);
    const path: engine.LeaderPath = .{ .to = at(1500 + token_radius + radius, 1500) };
    const flying: engine.Command = .{ .ability_input = .{
        .targets = &.{.{ .unit = raven }},
        .path = path,
    } };
    try expectEqual(.target_illegal, (try s.command(0, flying)).rejected);
    const aimless: engine.Command = .{ .ability_input = .{ .path = path } };
    try expectEqual(.target_illegal, (try s.command(0, aimless)).rejected);
    const nowhere: engine.Command = .{ .ability_input = .{ .targets = &.{.{ .unit = marine }} } };
    try expectEqual(.end_illegal, (try s.command(0, nowhere)).rejected);
    const answer: engine.Command = .{ .ability_input = .{
        .targets = &.{.{ .unit = marine }},
        .path = path,
    } };
    try expect(try s.command(0, answer) == .accepted);
    try expect(s.unitOf(marine).onBattlefield());
}

test "Ready for Dust-Off: the player may decline" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const marine = try s.unit(0, .marine, 1, &.{});
    try awaitDustOff(&s);
    const declined: engine.Command = .{ .ability_input = .{ .decline = true } };
    try expect(try s.command(0, declined) == .accepted);
    try expect(!s.unitOf(marine).onBattlefield());
}

fn wall(comptime left: i32, comptime right: i32) engine.geometry.Terrain {
    return .{
        .footprint = &.{ at(left, 1000), at(right, 1000), at(right, 1100), at(left, 1100) },
        .size = 3,
        .kind = .wall,
    };
}

const gap = [_]engine.geometry.Terrain{ wall(0, 1500), wall(1750, 5400) };

const low_wall = [_]engine.geometry.Terrain{.{
    .footprint = &.{ at(1200, 500), at(1250, 500), at(1250, 1500), at(1200, 1500) },
    .size = 1,
    .kind = .wall,
}};

test "Large: a Size 1 Impassable piece the Siege Tank crosses is removed" {
    var s = GameScenario.init(.{ .width = 5400, .height = 3600, .terrain = &low_wall });
    defer s.deinit();
    try begin(&s, 0);
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = tank, .stage = .before_action } });
    const over: engine.Command = .{ .move = .{ .unit = tank, .to = at(1500, 1000) } };
    try expect(try s.command(0, over) == .accepted);
    try expectEqual(0, s.view().present() & 1);
}

test "Large: the Siege Tank cannot pass a 2.5\" gap" {
    var s = GameScenario.init(.{ .width = 5400, .height = 3600, .terrain = &gap });
    defer s.deinit();
    try begin(&s, 0);
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1625, 800)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = tank, .stage = .before_action } });
    const through: engine.Command = .{ .move = .{ .unit = tank, .to = at(1625, 1300) } };
    try expectEqual(.path_blocked, (try s.command(0, through)).rejected);
}

test "the data's 150 mm Siege Tank deploys from its Entry Edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    try begin(&s, 0);
    const tank = try s.unit(0, .siege_tank, 1, &.{});
    const deploy: engine.Command = .{ .deploy = .{
        .unit = tank,
        .from = at(900, -295),
        .to = at(900, 295),
    } };
    try expect(try s.command(0, deploy) == .accepted);
    try expectEqual(295, s.unitOf(tank).models[0].base.circle.radius);
}

test "the data's 150 mm Siege Tank cannot end a Move over a Marine" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    try begin(&s, 0);
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(0, .marine, .{ .at = &.{at(1800, 1000)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = tank, .stage = .before_action } });
    // Radii of 295 and 63.
    const over: engine.Command = .{ .move = .{ .unit = tank, .to = at(1443, 1000) } };
    try expectEqual(.end_illegal, (try s.command(0, over)).rejected);
    const clear: engine.Command = .{ .move = .{ .unit = tank, .to = at(1440, 1000) } };
    try expect(try s.command(0, clear) == .accepted);
}

test "Marauders deploy with the Follower set clear of the data's 50 mm Base" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.dataBaseSizes();
    try begin(&s, 0);
    const marauders = try s.unit(0, .marauder, 2, &.{});
    const deploy: engine.Command = .{ .deploy = .{
        .unit = marauders,
        .from = at(900, -98),
        .to = at(900, 300),
    } };
    try expect(try s.command(0, deploy) == .accepted);
    const models = s.unitOf(marauders).models;
    const apart = engine.geometry.circlesOverlap(
        .{ .centre = models[0].position, .radius = models[0].base.circle.radius },
        .{ .centre = models[1].position, .radius = models[1].base.circle.radius },
    );
    try expect(!apart);
}

test "R-172 two Stalkers or two Ravagers deploy with Squadron's 4\" Coherency" {
    for ([_]data.UnitProfileId{ .stalker, .ravager }) |profile| {
        var s = GameScenario.init(table);
        defer s.deinit();
        s.dataBaseSizes();
        try begin(&s, 0);
        const unit = try s.unit(0, profile, 2, &.{});
        // 80 mm Bases: a radius of 157.
        const deploy: engine.Command = .{ .deploy = .{
            .unit = unit,
            .from = at(900, -157),
            .to = at(900, 157),
        } };
        try expect(try s.command(0, deploy) == .accepted);
        try expect(s.unitOf(unit).in_coherency);
        try expectEqual(2, s.unitOf(unit).models.len);
    }
}
