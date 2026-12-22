//! Game tests: the shading of where a SUMMON, a MORPH, a card-set Unit or an answer's Unit may
//! arrive. Each asserts that a cell is '#' exactly where Confirm accepts it (a ring thinner than
//! a cell goes through `previewMove`'s `snapped`, as the web does).

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const terran_support = @import("terran_support.zig");
const protoss_support = @import("protoss_support.zig");
const zerg_support = @import("zerg_support.zig");

/// One arrival: how the scenario stands, the Reach asked, and what Confirm says to a point.
const Case = struct {
    setup: *const fn (*GameScenario) anyerror!engine.UnitId,
    ability: data.AbilityId,
    /// Given the Followers' spots the preview found, as the web sends them.
    accepts: *const fn (*GameScenario, engine.UnitId, Point, []const Point) anyerror!bool,
    /// Only the token's centre is allowed, and any tap snaps to it: closed cells confirm too.
    centre_only: bool = false,
};

fn cellCentre(shading: engine.query.Shading, index: usize) Point {
    const columns: usize = shading.columns;
    const step: i32 = @intCast(shading.step);
    return .{
        .x = shading.first.x + step * @as(i32, @intCast(index % columns)),
        .y = shading.first.y + step * @as(i32, @intCast(index / columns)),
    };
}

fn shadingOf(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !engine.query.Shading {
    return engine.query.moveReach(s.arena.allocator(), s.view(), .{
        .unit = unit,
        .leader = 0,
        .ability = ability,
    });
}

/// What Confirm says to the cell: the snapped end where the ring is thinner than a cell.
fn confirms(case: Case, index: usize, shading: engine.query.Shading) !bool {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const unit = try case.setup(&s);
    var to = cellCentre(shading, index);
    const preview = try engine.query.previewMove(s.arena.allocator(), s.view(), .{
        .unit = unit,
        .leader = 0,
        .to = to,
        .ability = case.ability,
    }, &.{}, null);
    if (preview.snapped) |snapped| to = snapped;
    if (preview.check.problem != null) return false;
    const arena = s.arena.allocator();
    var followers: std.ArrayList(Point) = .empty;
    for (preview.spots) |spot| try followers.append(arena, spot.at orelse return false);
    return case.accepts(&s, unit, to, followers.items);
}

/// Every Nth cell of each kind, so a test costs a few scenarios.
fn agree(case: Case) !void {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const unit = try case.setup(&s);
    const shading = try shadingOf(&s, unit, case.ability);
    var open: usize = 0;
    var seen: usize = 0;
    for (shading.cells, 0..) |cell, index| {
        const is_open = cell == '#';
        if (is_open) open += 1;
        seen += 1;
        // Open cells are rare in a ring; check a spread of them, and a spread of the closed.
        if (is_open and open % 7 != 1) continue;
        if (!is_open and (case.centre_only or seen % 211 != 0)) continue;
        try std.testing.expectEqual(is_open, try confirms(case, index, shading));
    }
    try expect(open > 0);
}

/// Red and Blue sit where the Deployment Zones tell the engine whom a Unit may be set near.
fn zones(s: *GameScenario) !void {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
}

fn infestSetup(s: *GameScenario) !engine.UnitId {
    try zones(s);
    try s.deal(0, &.{
        .{ .card = .{ .faction = .zerg_swarm } },
        .{ .card = .{ .tactical = .lair } },
    });
    const corpser = try s.put(0, .corpser, .{ .at = &.{at(2000, 1500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try terran_support.beginHeroTurn(s, corpser, .movement);
    return corpser;
}

fn infestAccepts(s: *GameScenario, corpser: engine.UnitId, to: Point, _: []const Point) !bool {
    const r = try s.use(.{
        .unit = corpser,
        .ability = .roachling_infestation,
        .payment = &.{ 0, 1 },
        .path = .{ .to = to },
    });
    return r == .accepted;
}

test "Roachling Infestation: '#' only in Base contact with the Corpser, as Confirm accepts" {
    try agree(.{
        .setup = infestSetup,
        .ability = .roachling_infestation,
        .accepts = infestAccepts,
    });
}

fn morphSetup(s: *GameScenario) !engine.UnitId {
    try zones(s);
    const roach = try s.put(0, .roach, .{ .at = &.{at(2000, 1500)} });
    try zerg_support.beginCocoonTurn(s);
    return roach;
}

fn morphAccepts(s: *GameScenario, roach: engine.UnitId, to: Point, _: []const Point) !bool {
    return (try zerg_support.morph(s, roach, 0, to)) == .accepted;
}

test "Ravager Morph: '#' only in Base contact and 1\" from an enemy, as Confirm accepts" {
    try agree(.{ .setup = morphSetup, .ability = .ravager_morph, .accepts = morphAccepts });
}

fn turretSetup(s: *GameScenario) !engine.UnitId {
    try zones(s);
    try s.deal(0, &.{terran_support.armed_forces});
    const raven = try s.put(0, .raven, .{ .at = &.{at(2000, 1500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2900, 1500)} });
    try terran_support.beginHeroTurn(s, raven, .movement);
    return raven;
}

fn turretAccepts(s: *GameScenario, raven: engine.UnitId, to: Point, _: []const Point) !bool {
    return (try s.use(.{
        .unit = raven,
        .ability = .deploy_auto_turret,
        .payment = &.{0},
        .path = .{ .to = to },
    })) == .accepted;
}

test "Deploy Auto-Turret: '#' within 6\" of the Raven, not near an enemy, as Confirm accepts" {
    try agree(.{
        .setup = turretSetup,
        .ability = .deploy_auto_turret,
        .accepts = turretAccepts,
    });
}

/// A Ravager asked whether they come up at their token at (1500, 500).
fn tunnelSetup(s: *GameScenario) !engine.UnitId {
    const ravager = try s.put(0, .ravager, .{ .at = &.{at(500, 500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    _ = try zerg_support.setToken(s, .ravager_burrow, .deep_tunnel, 0, ravager, at(1500, 500));
    try zerg_support.beginBileTurn(s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    return ravager;
}

fn answerAccepts(s: *GameScenario, _: engine.UnitId, to: Point, followers: []const Point) !bool {
    const answer: engine.Command.AbilityInput = .{ .path = .{ .to = to, .followers = followers } };
    const r = try s.command(0, .{ .ability_input = answer });
    return r == .accepted;
}

test "Deep Tunnel: '#' only round the token, as the answer is accepted" {
    try agree(.{ .setup = tunnelSetup, .ability = .deep_tunnel, .accepts = answerAccepts });
}

fn transferSetup(s: *GameScenario) !engine.UnitId {
    s.sizeTokens(protoss_support.token_radius);
    const adept = try s.put(0, .adept, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2500)} });
    try s.deal(0, &.{protoss_support.templar_caste});
    try s.activation(.movement, 0);
    const aimed = try protoss_support.aimed(s, .{
        .unit = adept,
        .ability = .psionic_transfer,
        .payment = &.{0},
    }, &.{at(2000, 1000)});
    try expect((try s.use(aimed)) == .accepted);
    try expect((try s.command(0, .{ .hold = .{ .unit = adept } })) == .accepted);
    for (0..16) |_| {
        const top = s.view().decisionTop().?;
        if (top == .ability_input) return adept;
        const command: engine.Command = switch (top) {
            .activation => .pass,
            .unit_turn => .end_activation,
            else => .timeout,
        };
        try expect((try s.command(top.player(), command)) == .accepted);
    }
    return error.TestUnexpectedResult;
}

test "Psionic Transfer: '#' only on the Shade's centre, as the answer is accepted" {
    try agree(.{ .setup = transferSetup, .ability = .psionic_transfer, .accepts = answerAccepts });
}

/// Two Ravagers asked whether they come up at their token at `token`.
fn tunnelTwoAt(s: *GameScenario, token: Point) !engine.UnitId {
    const ravager = try s.put(0, .ravager, .{ .at = &.{ at(500, 500), at(500, 800) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    _ = try zerg_support.setToken(s, .ravager_burrow, .deep_tunnel, 0, ravager, token);
    try zerg_support.beginBileTurn(s, .combat, 0);
    try expect((try s.command(0, .pass)) == .accepted);
    return ravager;
}

fn tunnelTwoSetup(s: *GameScenario) !engine.UnitId {
    return tunnelTwoAt(s, at(1500, 500));
}

/// Off every cell's centre: only a snap reaches the token's centre.
const off_grid = at(1517, 503);

fn tunnelTwoOffGridSetup(s: *GameScenario) !engine.UnitId {
    return tunnelTwoAt(s, off_grid);
}

test "Deep Tunnel: two Models, '#' round the token, answered with the previewed Followers" {
    try agree(.{
        .setup = tunnelTwoSetup,
        .ability = .deep_tunnel,
        .accepts = answerAccepts,
        .centre_only = true,
    });
}

test "Deep Tunnel: two Models at a token off the grid, a tap snaps to its centre" {
    try agree(.{
        .setup = tunnelTwoOffGridSetup,
        .ability = .deep_tunnel,
        .accepts = answerAccepts,
        .centre_only = true,
    });
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const unit = try tunnelTwoOffGridSetup(&s);
    const preview = try engine.query.previewMove(s.arena.allocator(), s.view(), .{
        .unit = unit,
        .leader = 0,
        .to = at(1540, 480),
        .ability = .deep_tunnel,
    }, &.{}, null);
    try expectEqual(off_grid, preview.snapped.?);
}

const khalai: engine.CardState = .{ .card = .{ .faction = .khalai } };

fn pylonSetup(s: *GameScenario) !engine.UnitId {
    try zones(s);
    try s.deal(0, &.{khalai});
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(500, 500)} });
    _ = try s.put(1, .zergling, .{ .at = &.{at(2500, 1500)} });
    try terran_support.beginHeroTurn(s, zealot, .movement);
    return zealot;
}

fn pylonAccepts(s: *GameScenario, zealot: engine.UnitId, to: Point, _: []const Point) !bool {
    return (try s.use(.{
        .unit = zealot,
        .ability = .pylon_warp_in,
        .owner = .{ .card = 0 },
        .path = .{ .to = to },
    })) == .accepted;
}

test "Pylon Warp-In: '#' where Confirm accepts, none within 10\" of an enemy" {
    try agree(.{ .setup = pylonSetup, .ability = .pylon_warp_in, .accepts = pylonAccepts });
}

/// Nova and her Holo Decoy at the End of the Round, with Surprise! chosen.
fn surpriseSetup(s: *GameScenario) !engine.UnitId {
    const nova = try s.put(0, .nova_stealth, .{ .at = &.{at(1000, 1000)} });
    const decoy = try s.put(0, .holo_decoy, .{ .at = &.{at(2000, 1500)} });
    var summoned = s.unitOf(decoy).*;
    summoned.summoned_by = nova;
    try s.replaceUnit(summoned);
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try s.activation(.combat, 0);
    try expect(try s.command(0, .pass) == .accepted);
    try expect(try s.command(0, .{ .choose = .{ .option = 1 } }) == .accepted);
    return decoy;
}

test "Surprise!: '#' within 3\" of the Holo Decoy, as the answer is accepted" {
    try agree(.{ .setup = surpriseSetup, .ability = .surprise, .accepts = answerAccepts });
}

test "Roachling Infestation: a six-Model parent's far point snaps into contact" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    try zones(&s);
    const spots: []const Point = &.{
        at(2000, 1500), at(2200, 1500), at(2400, 1500),
        at(2000, 1700), at(2200, 1700), at(2400, 1700),
    };
    const parent = try s.put(0, .marine, .{ .at = spots });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    const preview = try engine.query.previewMove(s.arena.allocator(), s.view(), .{
        .unit = parent,
        .leader = 0,
        .to = at(3000, 1000),
        .ability = .roachling_infestation,
    }, &.{}, null);
    try expect(preview.snapped != null);
    try expectEqual(null, preview.check.problem);
}

test "Roachling Infestation: a full board is an error, not a crash" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    try zones(&s);
    const parent = try s.put(0, .marine, .{ .at = &.{at(2700, 3400)} });
    // 511 more Models on the board of 512, in rows of 32 well clear of the parent.
    var row: [32]Point = undefined;
    for (0..16) |line| {
        for (&row, 0..) |*point, column| {
            const x: i32 = @intCast(column);
            const y: i32 = @intCast(line);
            point.* = at(300 + 150 * x, 200 + 150 * y);
        }
        const count: usize = if (line == 15) 31 else 32;
        _ = try s.put(1, .marine, .{ .at = row[0..count] });
    }
    // The preview has no room to stage the Roachlings on; Confirm says `board_full`.
    try std.testing.expectError(
        error.TooManyModels,
        shadingOf(&s, parent, .roachling_infestation),
    );
}

test "Roachling Infestation: the three Roachlings' Followers are previewed, shaded and accepted" {
    var s = GameScenario.init(terran_support.table);
    defer s.deinit();
    const corpser = try infestSetup(&s);
    const contact = at(2000 + 150, 1500);
    const arena = s.arena.allocator();
    const move: engine.query.Move = .{
        .unit = corpser,
        .leader = 0,
        .to = contact,
        .ability = .roachling_infestation,
    };
    const preview = try engine.query.previewMove(arena, s.view(), move, &.{}, null);
    const snapped = preview.snapped orelse contact;
    try expectEqual(null, preview.check.problem);
    // The Roachlings are 3 Models: 2 Followers, each given a place.
    try expectEqual(2, preview.spots.len);
    for (preview.spots) |spot| try expect(spot.at != null and spot.in_coherency);
    var there = move;
    there.to = snapped;
    const reach = try engine.query.followerReach(arena, s.view(), there, &.{}, 1, null);
    try expect(std.mem.indexOfScalar(u8, reach.cells, '#') != null);
    const coherent = try engine.query.autoCoherency(arena, s.view(), there, &.{}, null);
    try expect(coherent.in_coherency);
    // Confirm takes the Followers the preview found.
    var followers: [2]Point = undefined;
    for (preview.spots, &followers) |spot, *point| point.* = spot.at.?;
    try expect((try s.use(.{
        .unit = corpser,
        .ability = .roachling_infestation,
        .payment = &.{ 0, 1 },
        .path = .{ .to = snapped, .followers = &followers },
    })) == .accepted);
}

test "R-217 Roachling Infestation shades no ground cell while the Leading Model is on a platform" {
    var map = terran_support.table;
    map.terrain = &.{
        .{
            .kind = .ramp,
            .size = 1,
            .footprint = &.{ at(1620, 1000), at(1760, 1000), at(1760, 2000), at(1620, 2000) },
            .access_points = &.{
                .{ .a = at(1620, 1400), .b = at(1620, 1600) },
                .{ .a = at(1760, 1400), .b = at(1760, 1600) },
            },
        },
        .{
            .kind = .platform,
            .size = 3,
            .footprint = &.{ at(1760, 1000), at(2600, 1000), at(2600, 2000), at(1760, 2000) },
            .access_points = &.{.{ .a = at(1760, 1400), .b = at(1760, 1600) }},
        },
    };
    var s = GameScenario.init(map);
    defer s.deinit();
    try zones(&s);
    try s.deal(0, &.{
        .{ .card = .{ .faction = .zerg_swarm } },
        .{ .card = .{ .tactical = .lair } },
    });
    const corpser = try s.put(0, .corpser, .{ .at = &.{at(1960, 1500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try terran_support.beginHeroTurn(&s, corpser, .movement);
    const arena = s.arena.allocator();
    const move: engine.query.Move = .{
        .unit = corpser,
        .leader = 0,
        .to = at(1830, 1500),
        .ability = .roachling_infestation,
    };
    const found = try engine.query.previewMove(arena, s.view(), move, &.{}, null);
    var there = move;
    there.to = found.snapped orelse move.to;
    const reach = try engine.query.followerReach(arena, s.view(), there, &.{}, 1, null);
    var shaded: usize = 0;
    for (reach.cells, 0..) |cell, index| {
        if (cell != '#') continue;
        shaded += 1;
        const column: i32 = @intCast(index % reach.columns);
        const x = reach.first.x + column * @as(i32, @intCast(reach.step));
        try expect(x >= 1620);
    }
    try expect(shaded > 0);
}
