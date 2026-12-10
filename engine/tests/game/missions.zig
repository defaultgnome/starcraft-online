//! Game tests: the complex Missions and the Mission Actions.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Point = engine.geometry.Point;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
const centre: Point = .{ .x = 2200, .y = 1500 };

/// Player 0 is Red (Markers 1 and 3), player 1 Blue (2 and 4). No Marker is on the battlefield.
fn begin(mission: data.MissionCardId, round: u8, phase: engine.Phase) !GameScenario {
    var s = GameScenario.init(open_ground);
    errdefer s.deinit();
    try s.apply(.{ .mission_set = mission });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    for (0..s.view().markers.len) |index| {
        try marker(&s, @intCast(index), .{ .on_battlefield = false });
    }
    try s.phase(round, phase);
    return s;
}

fn marker(s: *GameScenario, index: u8, value: engine.MissionMarker) !void {
    try s.apply(.{ .marker_changed = .{ .marker = index, .value = value } });
}

/// `count` Models in a column, the first at `at`.
fn deployed(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    count: u8,
    at: Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, count, &.{});
    var positions: [12]Point = undefined;
    for (positions[0..count], 0..) |*position, index| {
        position.* = .{ .x = at.x, .y = at.y + @as(i32, @intCast(index)) * 130 };
    }
    try s.place(id, positions[0..count]);
    return id;
}

/// Both sides alive, far from every Marker the tests use.
fn bystanders(s: *GameScenario) !void {
    _ = try deployed(s, 0, .marine, 1, .{ .x = 200, .y = 200 });
    _ = try deployed(s, 1, .marine, 1, .{ .x = 4200, .y = 200 });
}

fn points(s: *GameScenario) [2]u16 {
    const players = s.view().players;
    return .{ players[0].victory_points, players[1].victory_points };
}

/// Nobody is Engaged, so one Pass runs the Combat Phase out and the Scoring Phase resolves.
fn score(s: *GameScenario) !void {
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect(try s.command(0, .pass) == .accepted);
}

const Kind = engine.Command.MissionAction.Kind;

fn act(s: *GameScenario, unit: engine.UnitId, index: u8, kind: Kind) !engine.StepResult {
    return s.command(0, .{ .mission_action = .{ .unit = unit, .marker = index, .kind = kind } });
}

fn rejected(result: engine.StepResult) !engine.Rejection {
    try expect(result == .rejected);
    return result.rejected;
}

test "Sabotage moves a Controlled Marker's level by 1, between 1 and 3" {
    var s = try begin(.fire_in_the_sky, 2, .assault);
    defer s.deinit();
    try marker(&s, 0, .{ .position = centre, .controller = 0 });
    const first = try deployed(&s, 0, .marine, 1, .{ .x = 2500, .y = 1500 });
    const second = try deployed(&s, 0, .marine, 1, .{ .x = 1900, .y = 1500 });
    try bystanders(&s);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.target_illegal, try rejected(try act(&s, first, 0, .sabotage_down)));
    try expectEqual(.not_eligible_now, try rejected(try act(&s, first, 0, .gather)));
    try expect(try act(&s, first, 0, .sabotage_up) == .accepted);
    try expectEqual(2, s.view().markers[0].sabotage_level);
    try expectEqual(.assault, s.unitOf(first).activated_in.?);
    try expect(try s.command(1, .pass) == .accepted);
    try expect(try act(&s, second, 0, .sabotage_down) == .accepted);
    try expectEqual(1, s.view().markers[0].sabotage_level);
}

test "R-077 a Mission Action needs an Unengaged Unit within 3 inches of its player's Marker" {
    var s = try begin(.fire_in_the_sky, 2, .assault);
    defer s.deinit();
    try marker(&s, 0, .{ .position = centre, .controller = 1 });
    try marker(&s, 1, .{ .position = .{ .x = 3500, .y = 1500 }, .controller = 0 });
    const unit = try deployed(&s, 0, .marine, 1, .{ .x = 2500, .y = 1500 });
    try bystanders(&s);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.target_illegal, try rejected(try act(&s, unit, 0, .sabotage_up)));
    try expectEqual(.target_out_of_range, try rejected(try act(&s, unit, 1, .sabotage_up)));
    try expectEqual(.target_illegal, try rejected(try act(&s, unit, 9, .sabotage_up)));
    try marker(&s, 0, .{ .position = centre, .controller = 0 });
    _ = try deployed(&s, 1, .marine, 1, .{ .x = 2640, .y = 1500 });
    try expectEqual(.unit_engaged, try rejected(try act(&s, unit, 0, .sabotage_up)));
}

test "Gather scores 1 VP at once, at a Neutral or enemy-coloured Marker" {
    var s = try begin(.gather_the_resources, 2, .assault);
    defer s.deinit();
    // Marker 1 is Red, the actor's own; Marker 2 is Blue.
    try marker(&s, 0, .{ .position = centre, .controller = 0 });
    try marker(&s, 1, .{ .position = .{ .x = 2800, .y = 1500 }, .controller = 0 });
    const unit = try deployed(&s, 0, .marine, 1, .{ .x = 2500, .y = 1500 });
    try bystanders(&s);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.target_illegal, try rejected(try act(&s, unit, 0, .gather)));
    try expect(try act(&s, unit, 1, .gather) == .accepted);
    try expectEqual([2]u16{ 1, 0 }, points(&s));
    try expectEqual(1, s.view().players[0].score_log[0].marker.?);
}

test "R-071 a Gather that makes the lead 10 wins at once" {
    var s = try begin(.gather_the_resources, 2, .assault);
    defer s.deinit();
    try marker(&s, 1, .{ .position = centre, .controller = 0 });
    const unit = try deployed(&s, 0, .marine, 1, .{ .x = 2500, .y = 1500 });
    try bystanders(&s);
    try s.apply(.{ .victory_points_scored = .{ .player = 0, .amount = 9, .supply = false } });
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect(try act(&s, unit, 1, .gather) == .accepted);
    try expectEqual(.instant_win, s.view().result.?.reason);
}

test "legalActions lists a Mission's Action only where it can be performed" {
    var s = try begin(.gather_the_resources, 2, .assault);
    defer s.deinit();
    try marker(&s, 1, .{ .position = centre, .controller = 0 });
    const near = try deployed(&s, 0, .marine, 1, .{ .x = 2500, .y = 1500 });
    const far = try deployed(&s, 0, .marine, 1, .{ .x = 200, .y = 2500 });
    try s.decide(.{ .activation = .{ .player = 0 } });
    const view = s.view();
    const offered = engine.query.legalActions(view, near);
    try expect(std.mem.findScalar(engine.ActionKind, offered, .gather) != null);
    const without = engine.query.legalActions(view, far);
    try expect(std.mem.findScalar(engine.ActionKind, without, .gather) == null);
}

fn activated(s: *GameScenario) [5]bool {
    var found: [5]bool = undefined;
    for (&found, s.view().markers) |*one, held| one.* = held.activated;
    return found;
}

/// A Supply Drop game with every Marker on the battlefield, Deactivated.
fn drop(round: u8) !GameScenario {
    var s = try begin(.supply_drop, round, .combat);
    errdefer s.deinit();
    try bystanders(&s);
    for (0..5) |index| {
        const x: i32 = 600 + 800 * @as(i32, @intCast(index));
        const at: Point = .{ .x = x, .y = 2600 };
        try marker(&s, @intCast(index), .{ .position = at, .activated = false });
    }
    return s;
}

test "R-075 FAQ Supply Drop activates a Marker before the Roll-Off for initiative" {
    var s = try drop(1);
    defer s.deinit();
    // 5 and 6 name no Marker; 3 does. Then the tied players roll off.
    try s.forceDice(&.{ 5, 6, 3, 1, 1, 6, 6 });
    try score(&s);
    try expectEqual([5]bool{ false, false, true, false, false }, activated(&s));
    try expectEqual(2, s.view().markers[2].activated_round);
    try expectEqual(1, s.view().first_player);
}

test "R-075 FAQ Supply Drop rolls for priority only when Victory Points are equal" {
    var s = try drop(1);
    defer s.deinit();
    try s.apply(.{ .victory_points_scored = .{ .player = 0, .amount = 5, .supply = false } });
    // 3 names Marker 3; unequal Victory Points leave no Roll-Off, so no more dice are used.
    try s.forceDice(&.{3});
    try score(&s);
    try expect(s.view().markers[2].activated);
    try expectEqual(1, s.view().first_player);
    try expectEqual(0, s.forcedDiceLeft());
}

test "Supply Drop activates Marker 5 at the start of Round 5 without a roll" {
    var s = try drop(4);
    defer s.deinit();
    try s.forceDice(&.{ 1, 1, 6, 6 });
    try score(&s);
    try expectEqual([5]bool{ false, false, false, false, true }, activated(&s));
    try expectEqual(5, s.view().markers[4].activated_round);
    try expectEqual(0, s.forcedDiceLeft());
}

test "Supply Drop scores a Controlled Marker the Round it was activated, then removes it" {
    var s = try drop(3);
    defer s.deinit();
    try marker(&s, 0, .{ .position = centre, .controller = 0, .activated_round = 2 });
    try marker(&s, 1, .{ .position = centre, .controller = 1, .activated = false });
    try score(&s);
    try expectEqual([2]u16{ 2, 0 }, points(&s));
    try expectEqual(0, s.view().players[0].score_log[0].marker.?);
    try expect(!s.view().markers[0].on_battlefield);
    try expect(s.view().markers[1].on_battlefield);
}

test "R-072 Divide and Conquer gives 1 VP a quarter, counting only Units wholly in it" {
    var s = try begin(.divide_and_conquer, 1, .combat);
    defer s.deinit();
    // Top left: 1 Supply against 0. Top right: 1 against 1.
    _ = try deployed(&s, 0, .marine, 6, .{ .x = 500, .y = 200 });
    _ = try deployed(&s, 1, .marine, 3, .{ .x = 900, .y = 200 });
    _ = try deployed(&s, 0, .marine, 6, .{ .x = 2700, .y = 200 });
    _ = try deployed(&s, 1, .marine, 6, .{ .x = 3100, .y = 200 });
    // 2 Supply across the centre line, in neither bottom quarter.
    _ = try deployed(&s, 1, .marine, 9, .{ .x = 2200, .y = 1700 });
    try score(&s);
    try expectEqual([2]u16{ 1, 0 }, points(&s));
    try expectEqual(null, s.view().players[0].score_log[0].marker);
    try expectEqual(1, s.view().players[0].score_log[0].amount);
}

test "Divide and Conquer counts a Unit controlling a Marker as 1 more Supply" {
    var s = try begin(.divide_and_conquer, 1, .combat);
    defer s.deinit();
    try marker(&s, 0, .{ .position = .{ .x = 1100, .y = 700 }, .controller = 1 });
    _ = try deployed(&s, 0, .marine, 6, .{ .x = 300, .y = 200 });
    _ = try deployed(&s, 1, .marine, 6, .{ .x = 1000, .y = 600 });
    try score(&s);
    try expectEqual([2]u16{ 0, 1 }, points(&s));
}

test "Divide and Conquer gives 2 VP for Controlling Marker 5" {
    var s = try begin(.divide_and_conquer, 1, .combat);
    defer s.deinit();
    try bystanders(&s);
    try marker(&s, 4, .{ .position = centre, .controller = 0 });
    try s.forceDice(&.{ 6, 6, 1, 1 });
    try score(&s);
    try expectEqual([2]u16{ 2, 0 }, points(&s));
    try expectEqual(4, s.view().players[0].score_log[0].marker.?);
}

const typhoon_ground: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
const spot: Point = .{ .x = 2700, .y = 1800 };

/// Artefact Hunt on Typhoon, with every Marker taken off the battlefield.
fn hunt(round: u8, phase: engine.Phase) !GameScenario {
    var s = GameScenario.init(typhoon_ground);
    errdefer s.deinit();
    try s.apply(.{ .mission_set = .artefact_hunt });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    try s.apply(.{ .deployment_set = .typhoon });
    for (0..s.view().markers.len) |index| {
        try marker(&s, @intCast(index), .{ .on_battlefield = false });
    }
    try s.phase(round, phase);
    return s;
}

fn carried(s: *GameScenario, unit: engine.UnitId) ?u8 {
    return s.unitOf(unit).carrying_marker;
}

/// Both sides alive, in corners away from the Markers.
fn watchers(s: *GameScenario) !void {
    _ = try deployed(s, 0, .marine, 1, .{ .x = 200, .y = 200 });
    _ = try deployed(s, 1, .marine, 1, .{ .x = 5200, .y = 3400 });
}

fn answer(s: *GameScenario, player: engine.PlayerId, option: u8) !void {
    try expect(try s.command(player, .{ .choose = .{ .option = option } }) == .accepted);
}

test "R-073 each eligible Unit is asked to claim, the First Player's first" {
    var s = try hunt(2, .combat);
    defer s.deinit();
    try watchers(&s);
    // Marker 2 is Blue's, Marker 1 Red's.
    try marker(&s, 1, .{ .position = spot, .controller = 0 });
    try marker(&s, 0, .{ .position = .{ .x = 1000, .y = 1800 }, .controller = 1 });
    const mine = try deployed(&s, 0, .marine, 6, .{ .x = 3000, .y = 1800 });
    const theirs = try deployed(&s, 1, .marine, 6, .{ .x = 1300, .y = 1800 });
    try s.apply(.{ .first_player_set = .{ .player = 1 } });
    try score(&s);
    const asked = s.view().decisionTop().?.choice;
    try expectEqual(.claim_marker, asked.kind);
    try expectEqual(1, asked.player);
    try expectEqual(theirs, asked.unit.?);
    try expectEqual(0, asked.marker.?);
    try expectEqual(0, asked.option_default);
    // Option 1 declines.
    try answer(&s, 1, 1);
    try expectEqual(null, carried(&s, theirs));
    try expectEqual(mine, s.view().decisionTop().?.choice.unit.?);
    try answer(&s, 0, 0);
    try expectEqual(1, carried(&s, mine).?);
    try expect(!s.view().markers[1].on_battlefield);
    try expectEqual(3, s.view().round);
}

test "nothing is claimed in Round 1, nor a Marker of one's own colour" {
    const cases = [_]struct { round: u8, index: u8 }{
        .{ .round = 1, .index = 1 },
        .{ .round = 2, .index = 0 },
    };
    for (cases) |case| {
        var s = try hunt(case.round, .combat);
        defer s.deinit();
        try watchers(&s);
        try marker(&s, case.index, .{ .position = spot, .controller = 0 });
        _ = try deployed(&s, 0, .marine, 6, .{ .x = 3000, .y = 1800 });
        try score(&s);
        try expectEqual(case.round + 1, s.view().round);
    }
}

test "R-096 a Unit Engaged with more enemy Supply than its own is not asked to claim" {
    for ([_]u8{ 6, 12 }) |enemies| {
        var s = try hunt(2, .combat);
        defer s.deinit();
        try watchers(&s);
        try marker(&s, 4, .{ .position = spot, .controller = 0 });
        // The enemy stands more than 3 inches from the Marker, so it does not take Control.
        const unit = try deployed(&s, 0, .marine, 6, .{ .x = 2470, .y = 1800 });
        _ = try deployed(&s, 1, .marine, enemies, .{ .x = 2250, .y = 1800 });
        // Engaged Units must act in the Combat Phase before it can end: they have.
        for (s.view().units) |each| {
            try s.apply(.{ .activation_marked = .{ .unit = each.id, .phase = .combat } });
        }
        try score(&s);
        // 6 Marines are Supply 1, 12 Supply 2: they claim against Supply 1 and not against 2.
        if (enemies == 6) {
            try expectEqual(unit, s.view().decisionTop().?.choice.unit.?);
        } else {
            try expectEqual(3, s.view().round);
        }
    }
}

test "FAQ a BURROWED or Flying Unit may claim a Neutral Marker" {
    for ([_]bool{ true, false }) |burrowed| {
        var s = try hunt(2, .combat);
        defer s.deinit();
        try watchers(&s);
        try marker(&s, 4, .{ .position = spot, .controller = 0 });
        const unit = if (burrowed)
            try deployed(&s, 0, .marine, 6, .{ .x = 3000, .y = 1800 })
        else
            try deployed(&s, 0, .raven, 1, .{ .x = 3000, .y = 1800 });
        if (burrowed) {
            try s.apply(.{ .status_changed = .{ .unit = unit, .status = .burrowed, .on = true } });
        }
        try score(&s);
        try expectEqual(unit, s.view().decisionTop().?.choice.unit.?);
    }
}

/// A Unit of `count` Marines carrying Marker 2, which player 0 Controls.
fn carrier(s: *GameScenario, count: u8) !engine.UnitId {
    const unit = try deployed(s, 0, .marine, count, spot);
    try marker(s, 1, .{ .position = spot, .controller = 0, .on_battlefield = false });
    try s.apply(.{ .marker_carried = .{ .unit = unit, .marker = 1 } });
    return unit;
}

fn expectDropped(s: *GameScenario, unit: engine.UnitId) !void {
    try expectEqual(null, carried(s, unit));
    const held = s.view().markers[1];
    try expect(held.on_battlefield);
    try expectEqual(0, held.controller.?);
}

fn destroy(s: *GameScenario, unit: engine.UnitId, models: []const engine.ModelIndex) !void {
    try s.destroy(unit, models, true);
}

test "a carrier drops the Marker when its Current Supply is reduced" {
    var s = try hunt(2, .combat);
    defer s.deinit();
    try watchers(&s);
    const unit = try carrier(&s, 6);
    try destroy(&s, unit, &.{ 0, 1, 2 });
    try expectDropped(&s, unit);
    // R-095: where its first remaining Model stands.
    const first = s.unitOf(unit).models[0].position;
    try expectEqual(first, s.view().markers[1].position);
}

test "R-095 a Destroyed carrier of Supply 0 leaves the Marker where it fell" {
    var s = try hunt(2, .combat);
    defer s.deinit();
    try watchers(&s);
    const unit = try carrier(&s, 1);
    try destroy(&s, unit, &.{0});
    try expectDropped(&s, unit);
    try expectEqual(spot, s.view().markers[1].position);
}

test "R-097 a carrier Engaged with more enemy Supply drops the Marker" {
    for ([_]u8{ 3, 6 }) |enemies| {
        var s = try hunt(2, .assault);
        defer s.deinit();
        try watchers(&s);
        const unit = try carrier(&s, 3);
        _ = try deployed(&s, 1, .marine, enemies, .{ .x = 2840, .y = 1800 });
        try s.decide(.{ .activation = .{ .player = 0 } });
        try expect(try s.command(0, .pass) == .accepted);
        // 3 Marines are Supply 0: they hold against Supply 0 and not against Supply 1.
        if (enemies == 3) {
            try expectEqual(1, carried(&s, unit).?);
        } else {
            try expectDropped(&s, unit);
        }
    }
}

test "Artefact Hunt scores claimed and unclaimed Markers at the end of Round 5" {
    var s = try hunt(5, .combat);
    defer s.deinit();
    // Red's Zone of Influence along the top edge, from 30 inches.
    const home = try deployed(&s, 0, .marine, 1, .{ .x = 4000, .y = 300 });
    const away = try deployed(&s, 1, .marine, 1, spot);
    try s.apply(.{ .marker_carried = .{ .unit = home, .marker = 1 } });
    try s.apply(.{ .marker_carried = .{ .unit = away, .marker = 2 } });
    try score(&s);
    // Red: 4 for the claim at home and 2 for Marker 1; Marker 3 is claimed by Blue. Blue: 2
    // for Marker 4; Marker 2 is claimed by Red, and its own claim is not at home.
    try expectEqual([2]u16{ 6, 2 }, points(&s));
    const red = s.view().players[0].score_log;
    try expectEqual(2, red.len);
    try expectEqual(0, red[0].marker.?);
    try expectEqual(2, red[0].amount);
    try expectEqual(1, red[1].marker.?);
    try expectEqual(4, red[1].amount);
    const blue = s.view().players[1].score_log;
    try expectEqual(1, blue.len);
    try expectEqual(3, blue[0].marker.?);
    try expectEqual(2, blue[0].amount);
}

test "a carrier returned to Reserves drops the Marker where it stood" {
    var s = try hunt(2, .combat);
    defer s.deinit();
    const unit = try carrier(&s, 3);
    try s.apply(.{ .unit_returned_to_reserves = .{ .unit = unit } });
    try expectDropped(&s, unit);
    try expectEqual(spot, s.view().markers[1].position);
}

test "R-075 after 64 faces that name nothing, Supply Drop takes the first Marker left" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var s = try drop(1);
    defer s.deinit();
    try marker(&s, 0, .{ .position = centre, .on_battlefield = false, .activated = true });
    // 64 sixes, then the Roll-Off.
    const faces: [68]engine.Event.DieFace = @as([64]engine.Event.DieFace, @splat(6)) ++
        [4]engine.Event.DieFace{ 6, 6, 1, 1 };
    try s.forceDice(&faces);
    try score(&s);
    try expect(s.view().markers[1].activated);
    try expectEqual(0, s.forcedDiceLeft());
}
