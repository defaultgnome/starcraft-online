//! Game tests: the abilities of `abilities/zerg/ravager.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const zerg_support = @import("zerg_support.zig");
const beginBileTurn = zerg_support.beginBileTurn;
const open_ground = zerg_support.open_ground;
const rolls = zerg_support.rolls;
const setToken = zerg_support.setToken;

/// Both players pass, which ends the Phase.
fn passBoth(s: *GameScenario) ![]const engine.Event {
    const first = s.view().decisionTop().?.activation.player;
    try expect((try s.command(first, .pass)) == .accepted);
    const second = try s.command(1 - first, .pass);
    return second.accepted;
}

/// Two Ravagers asked whether they come up at their token at (1500, 500).
fn tunnelling(s: *GameScenario) !engine.UnitId {
    const ravager = try s.put(0, .ravager, .{ .at = &.{ at(500, 500), at(500, 800) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    _ = try setToken(s, .ravager_burrow, .deep_tunnel, 0, ravager, at(1500, 500));
    try beginBileTurn(s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    return ravager;
}

fn answer(s: *GameScenario, input: engine.Command.AbilityInput) !engine.StepResult {
    return s.command(0, .{ .ability_input = input });
}

test "Corrosive Bile: HITS 5 (1) within 1 inch at the End of the Assault Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.put(0, .ravager, .{ .at = &.{at(500, 500)} });
    const near = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    // 1.01 inches from the token's edge.
    _ = try s.put(1, .marine, .{ .at = &.{at(2000, 1214 + 1)} });
    _ = try setToken(&s, .corrosive_bile, .corrosive_bile, 0, ravager, at(2000, 1000));
    // The tokens outlast their Ravager.
    try s.destroy(ravager, &.{0}, false);
    _ = try s.put(0, .roach, .{ .at = &.{at(500, 2000)} });
    try beginBileTurn(&s, .assault, 0);
    const events = try passBoth(&s);
    try expectEqual(5, rolls(events, .armour).dice);
    try expectEqual(0, s.view().tokens.len);
    try expect(s.unitOf(near).damage > 0 or s.unitOf(near).destroyed);
}

test "Bloated Bile Ducts: 2 inches; Potent Bile: DEBUFF Armour (1) for the enemy" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const upgrades: []const data.UpgradeId = &.{ .bloated_bile_ducts, .potent_bile };
    const ravager = try s.put(0, .ravager, .{ .at = &.{at(500, 500)}, .upgrades = upgrades });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2000, 1300)} });
    _ = try setToken(&s, .corrosive_bile, .corrosive_bile, 0, ravager, at(2000, 1000));
    try beginBileTurn(&s, .assault, 0);
    const events = try passBoth(&s);
    const printed = s.reader().profile(enemy).armour;
    try expectEqual(5, rolls(events, .armour).dice);
    try expectEqual(printed + 1, rolls(events, .armour).target_number.?);
    // The DEBUFF is of those Armour Rolls alone.
    try expectEqual(printed, engine.rules.characteristics.armour(&s.reader(), enemy));
}

test "Corrosive Bile: both of a Ravager Unit's tokens hit every Unit, none dropped" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.put(0, .ravager, .{ .at = &.{ at(500, 500), at(700, 500) } });
    // 41 Units reached by both tokens: 82 HITS, more than one for each Unit of two lists.
    for (0..41) |_| _ = try s.put(1, .bile_launcher, .{ .at = &.{at(2100, 1000)} });
    for (0..2) |_| {
        _ = try setToken(&s, .corrosive_bile, .corrosive_bile, 0, ravager, at(2100, 1000));
    }
    try beginBileTurn(&s, .assault, 0);
    const events = try passBoth(&s);
    var attacks: usize = 0;
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .armour) attacks += 1;
    }
    try expectEqual(82, attacks);
}

test "Deep Tunnel: at the End of the Round the Unit may come up at its token" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.put(0, .ravager, .{ .at = &.{at(500, 500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    _ = try setToken(&s, .ravager_burrow, .deep_tunnel, 0, ravager, at(1500, 500));
    try beginBileTurn(&s, .combat, 0);
    // With nothing Engaged, one pass ends the Combat Phase and the Round.
    try expect((try s.command(0, .pass)) == .accepted);
    try expect(s.view().decisionTop().? == .ability_input);
    const answered = try s.command(0, .{ .ability_input = .{} });
    try expect(answered == .accepted);
    try expectEqual(at(1500, 500), s.unitOf(ravager).models[0].position);
    try expectEqual(0, s.view().tokens.len);
}

test "R-145 Deep Tunnel: the player sets the Models, one of them on the token" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try tunnelling(&s);
    const centre = at(1500, 500);
    const placed = try answer(&s, .{ .path = .{
        .leader = 1,
        .to = centre,
        .followers = &.{at(1500, 800)},
    } });
    try expect(placed == .accepted);
    try expectEqual(centre, s.unitOf(ravager).models[1].position);
    try expectEqual(at(1500, 800), s.unitOf(ravager).models[0].position);
}

test "R-145 Deep Tunnel: a Model off the token's centre but in Coherency is set" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try tunnelling(&s);
    const placed = try answer(&s, .{ .path = .{
        .to = at(1500, 310),
        .followers = &.{at(1500, 690)},
    } });
    try expect(placed == .accepted);
    try expectEqual(at(1500, 310), s.unitOf(ravager).models[0].position);
    try expectEqual(at(1500, 690), s.unitOf(ravager).models[1].position);
    try expectEqual(0, s.view().tokens.len);
}

test "R-145 Deep Tunnel: Models on opposite sides of the token are each measured from it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try tunnelling(&s);
    const placed = try answer(&s, .{ .path = .{
        .to = at(1310, 500),
        .followers = &.{at(1690, 500)},
    } });
    try expect(placed == .accepted);
    try expectEqual(at(1690, 500), s.unitOf(ravager).models[1].position);
}

test "R-145 Deep Tunnel: Models out of Coherency of the token, or overlapping, are refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try tunnelling(&s);
    // The Leading Model is near the token, its Follower is beyond 3" of the token.
    const chained = try answer(&s, .{ .path = .{
        .to = at(1800, 500),
        .followers = &.{at(2090, 500)},
    } });
    try expectEqual(.not_in_coherency, chained.rejected);
    const far = try answer(&s, .{ .path = .{
        .to = at(2200, 500),
        .followers = &.{at(2200, 800)},
    } });
    try expectEqual(.not_in_coherency, far.rejected);
    const stacked = try answer(&s, .{ .path = .{
        .to = at(1500, 500),
        .followers = &.{at(1500, 550)},
    } });
    try expectEqual(.end_illegal, stacked.rejected);
    // Left to the engine, the Models are set around the Leading Model, which then stands on the
    // token.
    const off = try answer(&s, .{ .path = .{ .to = at(1700, 500) } });
    try expectEqual(.end_illegal, off.rejected);
    try expectEqual(1, s.view().tokens.len);
    try expect((try answer(&s, .{ .decline = true })) == .accepted);
    try expectEqual(0, s.view().tokens.len);
}

test "R-145 Deep Tunnel: a Link to the token that a wall blocks is refused" {
    var map = open_ground;
    const wall: []const engine.geometry.Point = &.{
        at(1525, 100), at(1530, 100), at(1530, 2900), at(1525, 2900),
    };
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    _ = try tunnelling(&s);
    const blocked = try answer(&s, .{ .path = .{
        .to = at(1310, 500),
        .followers = &.{at(1690, 500)},
    } });
    try expectEqual(.not_in_coherency, blocked.rejected);
}

test "R-145 Deep Tunnel refuses an answer it would not read" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try tunnelling(&s);
    const centre = at(1500, 500);
    const aimed = try answer(&s, .{ .targets = &.{.{ .unit = ravager }} });
    try expectEqual(.target_illegal, aimed.rejected);
    const walked = try answer(&s, .{ .path = .{ .to = centre, .waypoints = &.{centre} } });
    try expectEqual(.end_illegal, walked.rejected);
    const both = try answer(&s, .{ .decline = true, .path = .{ .to = centre } });
    try expectEqual(.end_illegal, both.rejected);
    // Declining leaves the Unit and its token as they were.
    try expect((try answer(&s, .{ .decline = true })) == .accepted);
    try expectEqual(at(500, 500), s.unitOf(ravager).models[0].position);
}

test "Deep Tunnel refuses an answer with a point far off the battlefield" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try tunnelling(&s);
    const centre = at(1500, 500);
    const far = at(std.math.maxInt(i32), std.math.minInt(i32));
    const aimed = try answer(&s, .{ .path = .{ .to = far } });
    try expectEqual(.end_illegal, aimed.rejected);
    const routed = try answer(&s, .{ .path = .{ .to = centre, .waypoints = &.{far} } });
    try expectEqual(.end_illegal, routed.rejected);
    const followed = try answer(&s, .{ .path = .{ .to = centre, .followers = &.{far} } });
    try expectEqual(.end_illegal, followed.rejected);
}

/// Deep Tunnel from `unit`, the token at `point`, paying the first card.
fn tunnel(unit: engine.UnitId, point: engine.geometry.Point) engine.Command {
    return .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .unit = unit },
        .ability = .deep_tunnel,
        .targets = &.{.{ .point = point }},
        .payment = &.{0},
    } };
}

test "Deep Tunnel sets a 28 mm burrow token Wholly Within 12 inches, with DISPLACEMENT" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.put(0, .ravager, .{ .at = &.{ at(500, 500), at(500, 3000) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try beginBileTurn(&s, .movement, 0);
    const base = s.unitOf(ravager).models[1].base.circle.radius;
    // Edge to edge from the second Model, which is the only one in range: the far edge of the
    // token is 12 inches from its edge, so the centre may be 1200 + base - 55 away.
    const limit: i32 = 3000 - (1200 + base - 55);
    const out = try s.command(0, tunnel(ravager, at(500, limit - 1)));
    try expectEqual(.target_out_of_range, out.rejected);
    try expect((try s.command(0, tunnel(ravager, at(500, limit)))) == .accepted);
    const token = s.view().tokens[0];
    try expectEqual(.ravager_burrow, token.kind);
    try expectEqual(55, token.circle.radius);
    try expect(token.displacement);
}

test "Deep Tunnel: declining removes the token, and the next Round's use leaves one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.put(0, .ravager, .{ .at = &.{at(500, 500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    try beginBileTurn(&s, .movement, 0);
    try expect((try s.command(0, tunnel(ravager, at(1500, 500)))) == .accepted);
    s.clearPending();
    try beginBileTurn(&s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    try expect((try answer(&s, .{ .decline = true })) == .accepted);
    try expectEqual(0, s.view().tokens.len);
    try expectEqual(at(500, 500), s.unitOf(ravager).models[0].position);
    try beginBileTurn(&s, .movement, 0);
    try expect((try s.command(0, tunnel(ravager, at(1600, 500)))) == .accepted);
    s.clearPending();
    try expectEqual(1, s.view().tokens.len);
}

test "Deep Tunnel: a destroyed Unit takes its token and nothing is asked" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.put(0, .ravager, .{ .at = &.{at(500, 500)} });
    _ = try s.put(0, .roach, .{ .at = &.{at(500, 2000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    try beginBileTurn(&s, .movement, 0);
    try expect((try s.command(0, tunnel(ravager, at(1500, 500)))) == .accepted);
    s.clearPending();
    try s.destroy(ravager, &.{0}, false);
    try expectEqual(0, s.view().tokens.len);
    try beginBileTurn(&s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    try expect(s.view().decisionTop().? != .ability_input);
}

test "Deep Tunnel: a Unit back in Reserves has no token and nothing is asked" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.put(0, .ravager, .{ .at = &.{at(500, 500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    try beginBileTurn(&s, .movement, 0);
    try expect((try s.command(0, tunnel(ravager, at(1500, 500)))) == .accepted);
    s.clearPending();
    var ctx = s.ctx(0, .deep_tunnel);
    try ctx.returnToReserves(ravager);
    try expectEqual(0, s.view().tokens.len);
    try beginBileTurn(&s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    try expect(s.view().decisionTop().? != .ability_input);
}

test "Deep Tunnel: after an enemy displaces the token, the Ravager comes up beside it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.put(0, .ravager, .{ .at = &.{at(500, 500)} });
    const marine = try s.put(1, .marine, .{ .at = &.{at(1500, 900)} });
    try beginBileTurn(&s, .movement, 0);
    try expect((try s.command(0, tunnel(ravager, at(1500, 500)))) == .accepted);
    s.clearPending();
    try s.activation(.movement, 1);
    const onto: engine.Command = .{ .move = .{ .unit = marine, .to = at(1500, 550) } };
    try expect((try s.command(1, onto)) == .accepted);
    // The Marine's player says where the token goes: the clock's spot.
    try expectEqual(1, s.view().decisionTop().?.displacement.player);
    try expect((try s.command(1, .timeout)) == .accepted);
    s.clearPending();
    const moved = s.view().tokens[0].circle.centre;
    try expect(!std.meta.eql(moved, at(1500, 500)));
    try beginBileTurn(&s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    const old = try answer(&s, .{ .path = .{ .to = at(1500, 500) } });
    try expectEqual(.end_illegal, old.rejected);
    // The token is in Base contact with the Marine, so the Ravager comes up beside it, in
    // Coherency of the token's new spot, not on it.
    const beside = at(1310, 431);
    const placed = try answer(&s, .{ .path = .{ .to = beside } });
    try expect(placed == .accepted);
    try expectEqual(beside, s.unitOf(ravager).models[0].position);
    try expectEqual(0, s.view().tokens.len);
}

test "R-145 Deep Tunnel: a token over a Model is set; coming up on it is refused, declining works" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.put(0, .ravager, .{ .at = &.{at(500, 500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1500, 500)} });
    try beginBileTurn(&s, .movement, 0);
    try expect((try s.command(0, tunnel(ravager, at(1500, 500)))) == .accepted);
    s.clearPending();
    try expectEqual(1, s.view().tokens.len);
    try beginBileTurn(&s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    try expect((try answer(&s, .{})) != .accepted);
    try expect((try answer(&s, .{ .decline = true })) == .accepted);
    try expectEqual(0, s.view().tokens.len);
    try expectEqual(at(500, 500), s.unitOf(ravager).models[0].position);
}
