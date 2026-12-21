//! Game tests: the Scoring Phase.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Point = engine.geometry.Point;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
const centre: Point = .{ .x = 2700, .y = 1800 };

/// Player 0 is Red (Markers 1 and 3), player 1 Blue (2 and 4). No Marker is on the battlefield.
fn begin(map: engine.Battlefield, mission: data.MissionCardId, round: u8) !GameScenario {
    var s = GameScenario.init(map);
    errdefer s.deinit();
    try s.apply(.{ .mission_set = mission });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    for (0..s.view().markers.len) |index| {
        try marker(&s, @intCast(index), .{ .on_battlefield = false });
    }
    try s.phase(round, .combat);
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

/// Nobody is Engaged, so one Pass runs the Combat Phase out and the Scoring Phase resolves.
fn score(s: *GameScenario) !void {
    try s.decide(.{ .activation = .{ .player = 0 } });
    const result = try s.command(0, .pass);
    try expect(result == .accepted);
}

fn controller(s: *GameScenario, index: u8) ?engine.PlayerId {
    return s.view().markers[index].controller;
}

fn points(s: *GameScenario) [2]u16 {
    const players = s.view().players;
    return .{ players[0].victory_points, players[1].victory_points };
}

fn control(s: *GameScenario) engine.rules.marker_control.Control {
    const reader = s.reader();
    return engine.rules.marker_control.markerControl(&reader, 0);
}

test "p69 Supply outvotes numbers: Ravagers at Supply 1 beat Marines at Supply 0" {
    var s = try begin(open_ground, .frontlines, 1);
    defer s.deinit();
    try marker(&s, 0, .{ .position = centre });
    _ = try deployed(&s, 0, .marine, 3, .{ .x = 3076, .y = 1800 });
    _ = try deployed(&s, 1, .ravager, 1, .{ .x = 2400, .y = 1800 });
    const found = control(&s);
    try expectEqual(1, found.controller.?);
    try expectEqual(0, found.supply[0]);
    try expect(found.supply[1] > 0);
    try score(&s);
    try expectEqual(1, controller(&s, 0).?);
}

test "a tie keeps control, and a Supply 0 Unit controls an uncontested Marker" {
    var s = try begin(open_ground, .frontlines, 1);
    defer s.deinit();
    try marker(&s, 0, .{ .position = centre, .controller = 1 });
    try marker(&s, 1, .{ .position = .{ .x = 1000, .y = 1800 } });
    _ = try deployed(&s, 0, .marine, 6, .{ .x = 3000, .y = 1800 });
    _ = try deployed(&s, 1, .marine, 6, .{ .x = 2400, .y = 1800 });
    _ = try deployed(&s, 0, .marine, 1, .{ .x = 1200, .y = 1800 });
    try score(&s);
    try expectEqual(1, controller(&s, 0).?);
    try expectEqual(0, controller(&s, 1).?);
}

test "R-069 Reserves, Out of Coherency, Flying, BURROWED and distant Units cannot contest" {
    var s = try begin(open_ground, .frontlines, 1);
    defer s.deinit();
    try marker(&s, 0, .{ .position = centre });
    const apart = try deployed(&s, 0, .marine, 6, .{ .x = 3000, .y = 1800 });
    try s.apply(.{ .coherency_set = .{ .unit = apart, .in_coherency = false } });
    const buried = try deployed(&s, 0, .marine, 6, .{ .x = 2400, .y = 1800 });
    try s.apply(.{ .status_changed = .{ .unit = buried, .status = .burrowed, .on = true } });
    _ = try deployed(&s, 1, .raven, 1, .{ .x = 2700, .y = 1900 });
    _ = try s.unit(1, .marine, 6, &.{});
    _ = try deployed(&s, 1, .marine, 6, .{ .x = 2700, .y = 700 });
    const found = control(&s);
    try expectEqual(null, found.controller);
    try expectEqual(0, found.supply[0]);
    try expectEqual(0, found.supply[1]);
}

test "R-070 a Marker on high ground is not contested from the ground" {
    const footprint: []const Point = &.{
        .{ .x = 2600, .y = 1700 }, .{ .x = 2800, .y = 1700 },
        .{ .x = 2800, .y = 1900 }, .{ .x = 2600, .y = 1900 },
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .platform, .size = 3, .footprint = footprint }};
    var s = try begin(map, .frontlines, 1);
    defer s.deinit();
    try marker(&s, 0, .{ .position = centre });
    _ = try deployed(&s, 0, .marine, 6, .{ .x = 3000, .y = 1800 });
    try expectEqual(null, control(&s).controller);
}

test "p27 Round 2: a Marker and destroyed Supply make it 2 to 1" {
    var s = try begin(open_ground, .frontlines, 2);
    defer s.deinit();
    try marker(&s, 4, .{ .position = centre });
    const marines = try deployed(&s, 0, .marine, 6, .{ .x = 3000, .y = 1800 });
    _ = try deployed(&s, 0, .medic, 2, .{ .x = 2700, .y = 2000 });
    const queen = try deployed(&s, 1, .queen, 1, .{ .x = 2400, .y = 1800 });
    try s.apply(.{ .supply_reduced = .{ .unit = marines, .owner = 0, .amount = 1 } });
    try s.apply(.{ .supply_reduced = .{ .unit = queen, .owner = 1, .amount = 1 } });
    try score(&s);
    try expectEqual(.{ 2, 1 }, points(&s));
    try expectEqual(1, s.view().players[0].victory_points_supply);
    // 8.9.6 and cleanup: fewer Victory Points goes first in the next Round.
    try expectEqual(3, s.view().round);
    try expectEqual(.movement, s.view().phase);
    try expectEqual(1, s.view().first_player);
    try expectEqual(0, s.view().players[0].supply_lost_round);
}

test "Markers score nothing in Round 1 and tied Victory Points are rolled off" {
    var s = try begin(open_ground, .frontlines, 1);
    defer s.deinit();
    try bystanders(&s);
    try marker(&s, 0, .{ .position = centre, .controller = 0 });
    try s.forceDice(&.{ 1, 1, 6, 6 });
    try score(&s);
    try expectEqual(.{ 0, 0 }, points(&s));
    try expectEqual(1, s.view().first_player);
}

test "Frontlines gives 2 more for a Marker taken from the Opponent this Round" {
    var s = try begin(open_ground, .frontlines, 2);
    defer s.deinit();
    try bystanders(&s);
    try marker(&s, 0, .{ .position = centre, .controller = 1, .controller_round_start = 1 });
    _ = try deployed(&s, 0, .marine, 6, .{ .x = 3000, .y = 1800 });
    try score(&s);
    try expectEqual(.{ 3, 0 }, points(&s));
}

/// Markers 1 (Red), 2 (Blue) and 5 (Neutral), all held by player 0.
fn heldByRed(mission: data.MissionCardId) !GameScenario {
    var s = try begin(open_ground, mission, 2);
    errdefer s.deinit();
    try bystanders(&s);
    try marker(&s, 0, .{ .position = .{ .x = 1000, .y = 1500 }, .controller = 0 });
    try marker(&s, 1, .{
        .position = .{ .x = 2000, .y = 1500 },
        .controller = 0,
        .controller_round_start = 0,
        .sabotage_level = 3,
    });
    try marker(&s, 4, .{ .position = centre, .controller = 0, .sabotage_level = 2 });
    return s;
}

test "Hold Position, Gather the Resources and Fire in the Sky score by Marker colour" {
    const expected = [_]struct { data.MissionCardId, u16 }{
        .{ .hold_position, 4 },
        .{ .gather_the_resources, 2 },
        .{ .fire_in_the_sky, 5 },
    };
    for (expected) |case| {
        var s = try heldByRed(case[0]);
        defer s.deinit();
        try score(&s);
        try expectEqual([2]u16{ case[1], 0 }, points(&s));
    }
}

test "Mission VP is logged per Marker" {
    var s = try heldByRed(.hold_position);
    defer s.deinit();
    try score(&s);
    const log = s.view().players[0].score_log;
    try expectEqual(3, log.len);
    for (log, [_]struct { u8, u16 }{ .{ 0, 1 }, .{ 1, 2 }, .{ 4, 1 } }) |entry, want| {
        try expectEqual(want[0], entry.marker.?);
        try expectEqual(want[1], entry.amount);
    }
}

test "R-071 a lead of 10 Victory Points wins at once" {
    var s = try begin(open_ground, .frontlines, 2);
    defer s.deinit();
    try bystanders(&s);
    try s.apply(.{ .victory_points_scored = .{ .player = 1, .amount = 9, .supply = false } });
    try marker(&s, 0, .{ .position = centre, .controller = 1 });
    try score(&s);
    try expectEqual(.ended, s.view().stage);
    try expectEqual(1, s.view().result.?.winner.?);
    try expectEqual(.instant_win, s.view().result.?.reason);
}

test "R-079 a wiped out player gives the survivor 10 Victory Points and the game ends" {
    var s = try begin(open_ground, .frontlines, 1);
    defer s.deinit();
    _ = try deployed(&s, 0, .marine, 1, .{ .x = 200, .y = 200 });
    try score(&s);
    try expectEqual(.{ 10, 0 }, points(&s));
    try expectEqual(.final_score, s.view().result.?.reason);
    try expectEqual(0, s.view().result.?.winner.?);
    const bonus = s.view().players[0].score_log[0];
    try expectEqual(10, bonus.amount);
    try expectEqual(null, bonus.marker);
}

test "the last Round ends the game, Units still in Reserves counting as destroyed" {
    var s = try begin(open_ground, .frontlines, 5);
    defer s.deinit();
    s.roster(.closed);
    try bystanders(&s);
    // Never deployed: no Models yet, as `newGame` leaves it.
    const waiting = try s.unit(1, .marine, 0, &.{});
    var never_deployed = s.unitOf(waiting).*;
    never_deployed.model_count_starting = 9;
    try s.replaceUnit(never_deployed);
    try score(&s);
    try expectEqual(.{ 2, 0 }, points(&s));
    try expectEqual(.ended, s.view().stage);
    try expectEqual(.final_score, s.view().result.?.reason);
    try expectEqual(0, s.view().result.?.winner.?);
}

test "equal Victory Points after the last Round are a draw" {
    var s = try begin(open_ground, .frontlines, 5);
    defer s.deinit();
    try bystanders(&s);
    try score(&s);
    try expectEqual(null, s.view().result.?.winner);
    try expectEqual(5, s.view().round);
}

test "R-070 a platform that clips the Marker's disc but not its centre leaves it on the ground" {
    const footprint: []const Point = &.{
        .{ .x = 2740, .y = 1700 }, .{ .x = 2900, .y = 1700 },
        .{ .x = 2900, .y = 1900 }, .{ .x = 2740, .y = 1900 },
    };
    // A MID platform, then HIGH GROUND.
    for ([_]u8{ 2, 3 }) |size| {
        var map = open_ground;
        map.terrain = &.{.{ .kind = .platform, .size = size, .footprint = footprint }};
        var s = try begin(map, .frontlines, 1);
        defer s.deinit();
        try marker(&s, 0, .{ .position = centre });
        _ = try deployed(&s, 0, .marine, 6, .{ .x = 2400, .y = 1800 });
        try expectEqual(0, control(&s).controller);
    }
}

/// A Unit of 6 Marines (Supply 1) that never left Reserves.
fn reserve(s: *GameScenario, owner: engine.PlayerId) !engine.UnitId {
    return s.unit(owner, .marine, 6, &.{});
}

test "a side with only Reserves survives a Round that is not the last" {
    var s = try begin(open_ground, .frontlines, 4);
    defer s.deinit();
    _ = try deployed(&s, 0, .marine, 1, .{ .x = 200, .y = 200 });
    _ = try reserve(&s, 1);
    try score(&s);
    try expectEqual(.playing, s.view().stage);
    try expectEqual([2]u16{ 0, 0 }, points(&s));
    try expectEqual(5, s.view().round);
}

test "R-088 in the last Round a side with only Reserves is wiped out" {
    var s = try begin(open_ground, .frontlines, 5);
    defer s.deinit();
    _ = try deployed(&s, 0, .marine, 1, .{ .x = 200, .y = 200 });
    _ = try reserve(&s, 1);
    try score(&s);
    // 1 for the destroyed Supply and 10 for the wipeout.
    try expectEqual([2]u16{ 11, 0 }, points(&s));
    try expectEqual(.final_score, s.view().result.?.reason);
}

test "R-088 neither side gets the bonus when both are wiped out" {
    var s = try begin(open_ground, .frontlines, 5);
    defer s.deinit();
    _ = try reserve(&s, 0);
    _ = try reserve(&s, 1);
    try score(&s);
    try expectEqual([2]u16{ 1, 1 }, points(&s));
    try expectEqual(null, s.view().result.?.winner);
}

test "a wiped out player leading by 10 wins before the wipeout is looked at" {
    var s = try begin(open_ground, .frontlines, 2);
    defer s.deinit();
    _ = try deployed(&s, 0, .marine, 1, .{ .x = 200, .y = 200 });
    try s.apply(.{ .victory_points_scored = .{ .player = 1, .amount = 10, .supply = false } });
    try score(&s);
    try expectEqual([2]u16{ 0, 10 }, points(&s));
    try expectEqual(1, s.view().result.?.winner.?);
    try expectEqual(.instant_win, s.view().result.?.reason);
}

test "a Unit returned to Reserves counts as destroyed at the end" {
    var s = try begin(open_ground, .frontlines, 5);
    defer s.deinit();
    try bystanders(&s);
    const back = try deployed(&s, 1, .marine, 6, .{ .x = 3000, .y = 1800 });
    try s.apply(.{ .unit_returned_to_reserves = .{ .unit = back } });
    try score(&s);
    try expectEqual([2]u16{ 1, 0 }, points(&s));
}

test "Media Blitz pays own, opponent and neutral Markers by Round, and nothing in Round 1" {
    // Red holds Marker 1 (red), 2 (blue) and 5 (neutral): 1 + 2 + 3, then 0 + 1 + 2, then none.
    const expected = [_]struct { round: u8, vp: u16 }{
        .{ .round = 3, .vp = 6 },
        .{ .round = 4, .vp = 3 },
        .{ .round = 1, .vp = 0 },
    };
    for (expected) |row| {
        var s = try begin(open_ground, .media_blitz, row.round);
        defer s.deinit();
        try marker(&s, 0, .{ .position = .{ .x = 1000, .y = 1800 }, .controller = 0 });
        try marker(&s, 1, .{ .position = .{ .x = 2000, .y = 1800 }, .controller = 0 });
        try marker(&s, 4, .{ .position = .{ .x = 3000, .y = 1800 }, .controller = 0 });
        try bystanders(&s);
        try score(&s);
        try expectEqual([2]u16{ row.vp, 0 }, points(&s));
    }
}
