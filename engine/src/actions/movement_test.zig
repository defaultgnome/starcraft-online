//! The movement Actions called as the activation flow calls them, on hand-set battlefields.

const std = @import("std");
const base_size = @import("../base_size.zig");
const data = @import("data");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const deploy_reach = @import("../query/deploy_reach.zig");
const movement = @import("movement.zig");
const query = @import("../query.zig");
const preview = @import("../query/preview.zig");
const applying = @import("../apply.zig");
const Command = @import("../command.zig").Command;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;
const Model = @import("../unit.zig").Model;
const Unit = @import("../unit.zig").Unit;
const Point = geometry.Point;

const grass: []const Point = &.{
    .{ .x = 2400, .y = 900 },  .{ .x = 2500, .y = 900 },
    .{ .x = 2500, .y = 1100 }, .{ .x = 2400, .y = 1100 },
};

const Game = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// Red (player 0) against Blue on the card, Round 1, Movement Phase.
    fn init(game: *Game, card: data.DeploymentCardId) !void {
        base_size.test_fixture_sizes = true;
        game.arena = .init(std.testing.allocator);
        game.state = .{ .seed = 0, .prng = .init(0), .public = .{
            .rules_version = .current,
            .round = 1,
            .phase = .movement,
            .map = .{
                .width = 5400,
                .height = 3600,
                .terrain = &.{.{ .kind = .grass, .size = 2, .footprint = grass }},
            },
            .units = &.{},
            .decisions = &.{},
        } };
        game.exec = Exec.init(game.arena.allocator(), &game.state);
        try game.apply(.{ .deployment_set = card });
        try game.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
        try game.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    }

    fn deinit(game: *Game) void {
        base_size.test_fixture_sizes = false;
        game.arena.deinit();
    }

    fn apply(game: *Game, event: Event) !void {
        try applying.apply(game.arena.allocator(), &game.state.public, event);
    }

    /// A Unit in Reserves, as setup builds it: no Models yet. Ids count up from 1.
    fn reserve(
        game: *Game,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        model_count: u8,
    ) !ids.UnitId {
        const held = game.state.public.units;
        const units = try game.arena.allocator().alloc(Unit, held.len + 1);
        @memcpy(units[0..held.len], held);
        units[held.len] = .{
            .id = @intCast(held.len + 1),
            .owner = owner,
            .profile = profile,
            .deployed = false,
            .models = &.{},
            .model_count_starting = model_count,
        };
        game.state.public.units = units;
        return units[held.len].id;
    }

    fn place(
        game: *Game,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        positions: []const Point,
    ) !ids.UnitId {
        const id = try game.reserve(owner, profile, @intCast(positions.len));
        var placed = game.unit(id).*;
        const card = &data.units[@backingInt(profile)];
        const radius = base_size.baseOf(card).circle.radius;
        const models = try game.arena.allocator().alloc(Model, positions.len);
        for (models, positions) |*model, position| {
            model.* = .{
                .position = position,
                .base = .{ .circle = .{ .radius = radius } },
                .damage = 0,
            };
        }
        placed.models = models;
        placed.deployed = true;
        try game.apply(.{ .unit_deployed = placed });
        return id;
    }

    /// The Unit Turn the activation flow has open while an Action runs.
    fn activate(game: *Game, id: ids.UnitId) !void {
        const player = game.unit(id).owner;
        try game.apply(.{ .unit_activated = .{ .unit = id } });
        try game.apply(.{ .decision_pushed = .{ .activation = .{ .player = player } } });
        try game.apply(.{ .decision_pushed = .{
            .unit_turn = .{ .player = player, .unit = id, .stage = .before_action },
        } });
    }

    fn unit(game: *Game, id: ids.UnitId) *const Unit {
        return game.state.public.findUnit(id).?;
    }

    fn count(game: *Game, tag: std.meta.Tag(Event)) usize {
        var found: usize = 0;
        for (game.exec.events.items) |event| {
            if (event == tag) found += 1;
        }
        return found;
    }
};

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn column(comptime count: usize, x: i32, y: i32) [count]Point {
    var points: [count]Point = undefined;
    for (&points, 0..) |*point, index| point.* = at(x, y + @as(i32, @intCast(index)) * 150);
    return points;
}

fn expectAccepted(result: ?Rejection) !void {
    try std.testing.expectEqual(@as(?Rejection, null), result);
}

fn expectRefused(game: *Game, expected: Rejection, result: ?Rejection) !void {
    try std.testing.expectEqual(@as(?Rejection, expected), result);
    try std.testing.expectEqual(0, game.exec.events.items.len);
}

/// Marines from the Red Entry Edge, 4 inches in.
fn deployment(unit: ids.UnitId, x: i32) Command.UnitPath {
    return .{ .unit = unit, .from = at(x, -63), .to = at(x, 337) };
}

test "R-080 Marines deploy 4 inches from the Entry Edge with their Followers set" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 6);
    try expectAccepted(try movement.deploy(&game.exec, marines, deployment(marines, 900)));
    const deployed = game.unit(marines);
    try std.testing.expect(deployed.deployed);
    try std.testing.expect(deployed.in_coherency);
    try std.testing.expectEqual(6, deployed.models.len);
    try std.testing.expectEqual(6, deployed.model_count_starting);
    try std.testing.expectEqual(at(900, 337), deployed.models[0].position);
    // Nothing names the Unit before the event that reveals it.
    try std.testing.expect(game.exec.events.items[0] == .unit_deployed);
}

test "a first Deploy raises the Shield, and a later one does not bring back a lost one" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const zealots = try game.reserve(0, .zealot, 2);
    try expectAccepted(try movement.deploy(&game.exec, zealots, deployment(zealots, 900)));
    try std.testing.expect(game.unit(zealots).statuses.shielded);
    try game.apply(.{ .status_changed = .{ .unit = zealots, .status = .shielded, .on = false } });
    try game.apply(.{ .unit_returned_to_reserves = .{ .unit = zealots } });
    try expectAccepted(try movement.deploy(&game.exec, zealots, deployment(zealots, 900)));
    try std.testing.expect(!game.unit(zealots).statuses.shielded);

    const marines = try game.reserve(0, .marine, 6);
    try expectAccepted(try movement.deploy(&game.exec, marines, deployment(marines, 1400)));
    try std.testing.expect(!game.unit(marines).statuses.shielded);
}

test "R-080 a Deploy goes round a wall between its start off the battlefield and its end" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    game.state.public.map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = &.{
        at(850, 150), at(950, 150), at(950, 180), at(850, 180),
    } }};
    // Straight would be exactly 4 inches, but no way round is within it.
    const marines = try game.reserve(0, .marine, 6);
    const short = try movement.deploy(&game.exec, marines, deployment(marines, 900));
    try expectRefused(&game, .path_blocked, short);
    // A lone Marine's Speed is 7 inches.
    const marine = try game.reserve(0, .marine, 1);
    try expectAccepted(try movement.deploy(&game.exec, marine, deployment(marine, 900)));
    const path = game.exec.events.items[1].leading_model_moved.path;
    try std.testing.expect(path.len > 2);
    try std.testing.expectEqual(at(900, -63), path[0]);
    try std.testing.expectEqual(at(900, 337), path[path.len - 1]);
}

test "checkDeploy starts a Deploy round a wall from the Entry Edge spot that reaches the end" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    game.state.public.map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = &.{
        at(850, 150), at(950, 150), at(950, 180), at(850, 180),
    } }};
    const marines = try game.reserve(0, .marine, 6);
    const arena = game.arena.allocator();
    const asked = at(990, 300);
    const check =
        try query.checkDeploy(arena, &game.state.public, marines, asked, .entry_edge, null);
    // Straight above the end is blocked by the wall, and round it is more than Speed.
    try std.testing.expect(check.from.?.x != check.to.x);
    try expectAccepted(try movement.deploy(&game.exec, marines, .{
        .unit = marines,
        .from = check.from,
        .to = check.to,
    }));
}

test "R-033 a Deploy starts touching its own Entry Edge and goes no farther than Speed" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 6);
    var path = deployment(marines, 900);
    path.from = null;
    try expectRefused(&game, .deploy_refused, try movement.deploy(&game.exec, marines, path));
    // Blue's stretch of the same side.
    path = deployment(marines, 4500);
    try expectRefused(&game, .deploy_refused, try movement.deploy(&game.exec, marines, path));
    path = deployment(marines, 900);
    path.to = at(900, 338);
    try expectRefused(&game, .path_too_long, try movement.deploy(&game.exec, marines, path));
}

test "a Deploy may not end in the enemy's Zone of Influence" {
    var game: Game = undefined;
    try game.init(.one_bridge_too_close);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 6);
    var path = deployment(marines, 2750);
    path.to = at(2650, 300);
    const result = try movement.deploy(&game.exec, marines, path);
    try expectRefused(&game, .in_zone_of_influence, result);
}

test "checkDeploy says when the spot is in the enemy's Zone of Influence" {
    var game: Game = undefined;
    try game.init(.one_bridge_too_close);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 6);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    const inside = try query.checkDeploy(arena, view, marines, at(2650, 300), .entry_edge, null);
    try std.testing.expect(inside.within);
    try std.testing.expect(inside.in_zone);
    try std.testing.expect(inside.zones.len > 0);
    const clear = try query.checkDeploy(arena, view, marines, at(4500, 300), .entry_edge, null);
    try std.testing.expect(!clear.in_zone);
}

test "a Deploy needs Available Supply, except in the final Round" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    try game.apply(.{ .mission_set = .frontlines });
    // Frontlines starts at 6: three Units of 9 Marines take all of it.
    for (0..3) |index| {
        _ = try game.place(0, .marine, &column(9, 1000 + @as(i32, @intCast(index)) * 300, 1500));
    }
    const marines = try game.reserve(0, .marine, 6);
    const path = deployment(marines, 900);
    try expectRefused(&game, .not_enough_supply, try movement.deploy(&game.exec, marines, path));
    game.state.public.round = 5;
    try expectAccepted(try movement.deploy(&game.exec, marines, path));
}

test "a Move places the Followers and may not end within 1 inch of an enemy" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.place(0, .marine, &column(6, 1000, 1000));
    _ = try game.place(1, .marauder, &.{at(1600, 1000)});
    const near: Command.UnitPath = .{ .unit = marines, .to = at(1400, 1000) };
    try expectRefused(&game, .end_illegal, try movement.move(&game.exec, marines, near));
    const legal: Command.UnitPath = .{ .unit = marines, .to = at(700, 1000) };
    try expectAccepted(try movement.move(&game.exec, marines, legal));
    try std.testing.expectEqual(at(700, 1000), game.unit(marines).models[0].position);
    try std.testing.expect(game.unit(marines).in_coherency);
    try std.testing.expectEqual(5, game.count(.model_moved));
}

test "R-052 a Move or Run of 0 inches is a Hold" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.place(0, .marine, &column(6, 1000, 1000));
    try game.apply(.{ .status_changed = .{ .unit = marines, .status = .burrowed, .on = true } });
    const stay: Command.UnitPath = .{ .unit = marines, .to = at(1000, 1000) };
    try expectAccepted(try movement.move(&game.exec, marines, stay));
    try expectAccepted(try movement.run(&game.exec, marines, stay));
    try expectAccepted(try movement.hold(&game.exec, marines));
    try std.testing.expectEqual(0, game.exec.events.items.len);
}

test "moving removes BURROWED and HIDDEN" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.place(0, .marine, &column(6, 1000, 1000));
    try game.apply(.{ .status_changed = .{ .unit = marines, .status = .burrowed, .on = true } });
    try game.apply(.{ .status_changed = .{ .unit = marines, .status = .hidden, .on = true } });
    const path: Command.UnitPath = .{ .unit = marines, .to = at(700, 1000) };
    try expectAccepted(try movement.run(&game.exec, marines, path));
    try std.testing.expect(!game.unit(marines).statuses.burrowed);
    try std.testing.expect(!game.unit(marines).statuses.hidden);
}

test "Grass a Move passes through is removed, but not Grass a Flying Unit passes over" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const raven = try game.place(0, .raven, &.{at(2200, 900)});
    const marine = try game.place(0, .marine, &.{at(2200, 1050)});
    const over: Command.UnitPath = .{ .unit = raven, .to = at(2700, 900) };
    try expectAccepted(try movement.move(&game.exec, raven, over));
    try std.testing.expectEqual(0, game.count(.terrain_removed));
    // A lone Marine's Speed is 7 inches.
    const through: Command.UnitPath = .{ .unit = marine, .to = at(2700, 1050) };
    try expectAccepted(try movement.move(&game.exec, marine, through));
    try std.testing.expectEqualSlices(ids.TerrainId, &.{0}, game.state.public.removed_terrain);
}

test "a path of 33 waypoints is refused" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marine = try game.place(0, .marine, &.{at(1000, 1000)});
    const waypoints: [33]Point = @splat(at(1000, 1000));
    var path: Command.UnitPath = .{ .unit = marine, .to = at(1100, 1000), .waypoints = &waypoints };
    try expectRefused(&game, .waypoints_too_many, try movement.move(&game.exec, marine, path));
    path.waypoints = waypoints[0..32];
    try expectAccepted(try movement.move(&game.exec, marine, path));
}

test "points off the battlefield are refused" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marine = try game.place(0, .marine, &.{at(1000, 1000)});
    var path: Command.UnitPath = .{ .unit = marine, .to = at(std.math.maxInt(i32), 1000) };
    try expectRefused(&game, .end_illegal, try movement.move(&game.exec, marine, path));
    path.to = at(1100, 1000);
    path.waypoints = &.{at(std.math.minInt(i32), 0)};
    try expectRefused(&game, .path_blocked, try movement.move(&game.exec, marine, path));
}

test "R-081 Followers placed by hand must be legal and Wholly Within 3 inches" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.place(0, .marine, &column(3, 1000, 1000));
    var path: Command.UnitPath = .{
        .unit = marines,
        .to = at(700, 1000),
        .followers = &.{ at(700, 1150), at(700, 1400) },
    };
    try expectRefused(&game, .not_in_coherency, try movement.move(&game.exec, marines, path));
    path.followers = &.{ at(700, 1150), at(700, 1160) };
    try expectRefused(&game, .end_illegal, try movement.move(&game.exec, marines, path));
    path.followers = &.{at(700, 1150)};
    try expectRefused(&game, .end_illegal, try movement.move(&game.exec, marines, path));
    path.followers = &.{ at(700, 1150), at(700, 850) };
    try expectAccepted(try movement.move(&game.exec, marines, path));
    try std.testing.expectEqual(at(700, 850), game.unit(marines).models[2].position);
}

test "R-201 a move may go ahead by losing the Models out of Coherency" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.place(0, .marine, &column(3, 1000, 1000));
    var path: Command.UnitPath = .{
        .unit = marines,
        .to = at(700, 1000),
        .followers = &.{ at(700, 1150), at(700, 1160) },
        .remove_out_of_coherency = true,
    };
    // A Model that stays must still end legally.
    try expectRefused(&game, .end_illegal, try movement.move(&game.exec, marines, path));
    path.followers = &.{ at(700, 1150), at(700, 1400) };
    try expectAccepted(try movement.move(&game.exec, marines, path));
    try std.testing.expectEqual(2, game.unit(marines).models.len);
    try std.testing.expectEqual(at(700, 1150), game.unit(marines).models[1].position);
    try std.testing.expect(game.unit(marines).in_coherency);
}

test "R-201 a Deploy still sets every Model" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 3);
    var path = deployment(marines, 900);
    path.followers = &.{ at(750, 337), at(900, 1500) };
    try expectRefused(&game, .not_in_coherency, try movement.deploy(&game.exec, marines, path));
    path.remove_out_of_coherency = true;
    try expectRefused(&game, .end_illegal, try movement.deploy(&game.exec, marines, path));
}

test "Move and Run need an Unengaged Unit, Disengage an Engaged one" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.place(0, .marine, &column(3, 1000, 1000));
    const path: Command.UnitPath = .{ .unit = marines, .to = at(700, 1000) };
    const early = try movement.disengage(&game.exec, marines, path);
    try expectRefused(&game, .unit_not_engaged, early);
    _ = try game.place(1, .marauder, &.{at(1150, 1000)});
    try expectRefused(&game, .unit_engaged, try movement.move(&game.exec, marines, path));
    try expectRefused(&game, .unit_engaged, try movement.run(&game.exec, marines, path));
}

test "a Disengage with Tactical Mass has no penalty, without it one" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const strong = try game.place(0, .marine, &column(9, 1000, 1000));
    _ = try game.place(1, .marine, &.{at(1150, 1000)});
    const weak = try game.place(0, .marine, &column(3, 3000, 1000));
    _ = try game.place(1, .marauder, &.{at(3150, 1000)});
    const away: Command.UnitPath = .{ .unit = strong, .to = at(700, 1000) };
    try expectAccepted(try movement.disengage(&game.exec, strong, away));
    try std.testing.expect(!game.unit(strong).disengage_penalty);
    const flee: Command.UnitPath = .{ .unit = weak, .to = at(2700, 1000) };
    try expectAccepted(try movement.disengage(&game.exec, weak, flee));
    try std.testing.expect(game.unit(weak).disengage_penalty);
}

/// A Marine column in the corner and enemies standing so that no end within 4 inches of its
/// Leading Model is out of Engagement Range, while Followers farther down the column have room.
fn boxIn(game: *Game) !ids.UnitId {
    const boxed = try game.place(0, .marine, &column(8, 63, 63));
    var wall: [9]Point = undefined;
    for (wall[0..5], 0..) |*point, index| {
        point.* = at(275, 63 + @as(i32, @intCast(index)) * 130);
    }
    for (wall[5..], 0..) |*point, index| {
        point.* = at(560, 63 + @as(i32, @intCast(index)) * 160);
    }
    _ = try game.place(1, .marauder, &wall);
    return boxed;
}

test "R-063 only a Leading Model with no way out may Disengage in place, and is removed" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const free = try game.place(0, .marine, &column(3, 3000, 1000));
    _ = try game.place(1, .marauder, &.{at(3150, 1000)});
    const stay: Command.UnitPath = .{ .unit = free, .to = at(3000, 1000) };
    try expectRefused(&game, .end_illegal, try movement.disengage(&game.exec, free, stay));

    const boxed = try boxIn(&game);
    try game.activate(boxed);
    const trapped: Command.UnitPath = .{ .unit = boxed, .to = at(63, 63) };
    try expectAccepted(try movement.disengage(&game.exec, boxed, trapped));
    try std.testing.expectEqual(7, game.unit(boxed).models.len);
    try std.testing.expectEqual(at(63, 213), game.unit(boxed).models[0].position);
    try std.testing.expectEqual(0, game.count(.leading_model_moved));
    try std.testing.expectEqual(0, game.count(.disengaged));
}

test "a Disengaging Follower with no place out of Engagement Range is removed" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.place(0, .marine, &.{
        at(1000, 1000), at(1000, 1130), at(1000, 870), at(1130, 1000),
    });
    // A ring only the Leading Model stands clear in, with no gap a Coherency Link gets through.
    const ring: [11]Point = .{
        at(1230, 1000), at(1193, 1124), at(1096, 1209), at(967, 1228),
        at(849, 1174),  at(779, 1065),  at(779, 935),   at(849, 826),
        at(967, 772),   at(1096, 791),  at(1193, 876),
    };
    _ = try game.place(1, .marauder, &ring);
    const stay: Command.UnitPath = .{ .unit = marines, .to = at(1000, 1000) };
    try expectAccepted(try movement.disengage(&game.exec, marines, stay));
    try std.testing.expectEqual(1, game.unit(marines).models.len);
    try std.testing.expectEqual(3, game.count(.model_removed));
    try std.testing.expectEqual(1, game.count(.supply_reduced));
}

test "a failed Disengage that destroys the Unit ends what was on it" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marine = try game.place(0, .marine, &.{at(63, 63)});
    // A lone Marine moves 7 inches: enemies a Base apart close the corner off.
    var wall: [8]Point = undefined;
    for (&wall, 0..) |*point, index| {
        point.* = at(275, 63 + @as(i32, @intCast(index)) * 130);
    }
    _ = try game.place(1, .marauder, &wall);
    try game.apply(.{ .effect_added = .{ .unit = marine, .effect = .{
        .source = .stimpack,
        .kind = .{ .buff = .{ .characteristic = .hit_points, .amount = 1 } },
    } } });
    try game.activate(marine);
    const stay: Command.UnitPath = .{ .unit = marine, .to = at(63, 63) };
    try expectAccepted(try movement.disengage(&game.exec, marine, stay));
    try std.testing.expect(game.unit(marine).destroyed);
    try std.testing.expectEqual(0, game.unit(marine).effects.len);
    try std.testing.expectEqual(.movement, game.unit(marine).activated_in.?);
    try std.testing.expectEqual(1, game.state.public.decisionTop().?.activation.player);
}

test "worked example p17: Medics move up behind Marines without overlapping them" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    _ = try game.place(0, .marine, &column(6, 1500, 1000));
    const medics = try game.place(0, .medic, &column(3, 1000, 1200));
    const behind: Command.UnitPath = .{ .unit = medics, .to = at(1370, 1300) };
    try expectAccepted(try movement.move(&game.exec, medics, behind));
    try std.testing.expect(game.unit(medics).in_coherency);
    for (game.unit(medics).models) |medic| {
        try std.testing.expect(medic.position.x < 1500 - 125);
    }
}

test "a Deploy is within reach by the floored length, as Confirm measures it" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 6);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    // 400.14 at a Speed of 4": floored to 400, so legal.
    const near = try query.checkDeploy(arena, view, marines, at(1850, 334), .entry_edge, null);
    try std.testing.expectEqual(@as(?Point, at(1800, -63)), near.from);
    try std.testing.expectEqual(400, near.length);
    try std.testing.expect(near.within);
    try expectAccepted(try movement.deploy(&game.exec, marines, .{
        .unit = marines,
        .from = at(1800, -63),
        .to = at(1850, 334),
    }));
}

test "checkDeploy pulls a spot beyond the Unit's Speed back into reach" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 6);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    // 10" in, at a Speed of 4".
    const far = try query.checkDeploy(arena, view, marines, at(1800, 1000), .entry_edge, null);
    try std.testing.expect(far.within);
    try std.testing.expectEqual(at(1800, 337), far.to);
    try std.testing.expectEqual(far.reach, far.length);
    try expectAccepted(try movement.deploy(&game.exec, marines, .{
        .unit = marines,
        .from = far.from,
        .to = far.to,
    }));
}

test "checkDeploy calls no spot within reach that hangs off the table" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 6);
    const arena = game.arena.allocator();
    // Along the table's edge, past the end of the Entry Edge: pulled straight it would hang off.
    const asked = at(3000, 0);
    const far =
        try query.checkDeploy(arena, &game.state.public, marines, asked, .entry_edge, null);
    try std.testing.expect(!far.within);
    try std.testing.expectEqual(asked, far.to);
}

test "checkDeploy moves a spot in reach but hanging off the table onto it" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 6);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    // On the Entry Edge itself: well within the Speed, half the Base off the table.
    const near = try query.checkDeploy(arena, view, marines, at(1000, 0), .entry_edge, null);
    try std.testing.expect(near.within);
    try std.testing.expectEqual(at(1000, 63), near.to);
    try expectAccepted(try movement.deploy(&game.exec, marines, .{
        .unit = marines,
        .from = near.from,
        .to = near.to,
    }));
}

test "a Deploy starts from the nearest of several Entry Edge stretches" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try game.reserve(0, .marine, 6);
    // Red's top stretch is listed first; the bottom one is the near one.
    const arena = game.arena.allocator();
    const check =
        try query.checkDeploy(
            arena,
            &game.state.public,
            marines,
            at(3700, 3300),
            .entry_edge,
            null,
        );
    try std.testing.expectEqual(@as(?Point, at(3700, 3663)), check.from);
    try std.testing.expectEqual(363, check.length);
    try std.testing.expect(check.within);
    // Each own edge, and its start line a Base's radius outside it, as a Deploy takes it.
    try std.testing.expectEqual(2, check.edges.len);
    try std.testing.expectEqual(check.edges.len, check.starts.len);
    try std.testing.expectEqual(63, check.radius);
    for (check.edges, check.starts) |edge, line| {
        const outside: i32 = if (edge.a.y == 0) -63 else edge.a.y + 63;
        try std.testing.expectEqual(outside, line.a.y);
        try std.testing.expectEqual(edge.a.x, line.a.x);
        try std.testing.expectEqual(edge.b.x, line.b.x);
    }
    try std.testing.expect(movement.entryAlong(check.edges[1], 63, check.from.?) != null);
}

const round_wall: []const geometry.Terrain = &.{.{ .kind = .wall, .size = 3, .footprint = &.{
    at(850, 150), at(950, 150), at(950, 180), at(850, 180),
} }};

/// The shading's cell at `point`, or null where it has none.
fn cellAt(shading: query.Shading, point: Point) ?u8 {
    const step: i32 = @intCast(shading.step);
    const across = @divExact(point.x - shading.first.x, step);
    const row = @divExact(point.y - shading.first.y, step);
    if (across < 0 or row < 0) return null;
    if (across >= shading.columns or row >= shading.rows) return null;
    const index = @as(usize, @intCast(row)) * shading.columns + @as(usize, @intCast(across));
    return shading.cells[index];
}

fn centreOf(shading: query.Shading, index: usize) Point {
    const step: i32 = @intCast(shading.step);
    return .{
        .x = shading.first.x + @as(i32, @intCast(index % shading.columns)) * step,
        .y = shading.first.y + @as(i32, @intCast(index / shading.columns)) * step,
    };
}

test "deployReach shades what a Deploy's check and Confirm accept, round a wall" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    game.state.public.map.terrain = round_wall;
    const marines = try game.reserve(0, .marine, 6);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    const shading = try query.deployReach(arena, view, .{ .unit = marines });
    var scratch: @import("../query/Scratch.zig") = .{ .arena = arena };
    _ = try scratch.boardOf(view);
    const reader: @import("../abilities/reader.zig").Reader =
        .{ .view = view, .arena = arena, .scratch = &scratch };
    var open: usize = 0;
    for (shading.cells, 0..) |cell, index| {
        const end = centreOf(shading, index);
        const check = try query.checkDeploy(arena, view, marines, end, .entry_edge, null);
        const move: query.Move = .{ .unit = marines, .leader = 0, .to = end };
        const found = try deploy_reach.judged(&reader, move, .{ .from = check.from });
        const legal = found.check.problem == null;
        try std.testing.expectEqual(legal, cell == '#');
        if (cell == '#') open += 1;
    }
    try std.testing.expect(open > 0);
    // Behind the wall's edge is open, by a start beside the wall; behind its middle is not.
    const behind = at(1000, 300);
    const shut = at(900, 300);
    try std.testing.expectEqual(@as(?u8, '#'), cellAt(shading, behind));
    try std.testing.expectEqual(@as(?u8, '.'), cellAt(shading, shut));
    const open_check =
        try query.checkDeploy(arena, view, marines, behind, .entry_edge, null);
    try expectAccepted(try movement.deploy(&game.exec, marines, .{
        .unit = marines,
        .from = open_check.from,
        .to = open_check.to,
    }));
}

test "deployReach: a refused Deploy is not shaded" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    game.state.public.map.terrain = round_wall;
    const marines = try game.reserve(0, .marine, 6);
    const arena = game.arena.allocator();
    const view = &game.state.public;
    const shading = try query.deployReach(arena, view, .{ .unit = marines });
    const shut = at(900, 300);
    const check = try query.checkDeploy(arena, view, marines, shut, .entry_edge, null);
    const refused = try movement.deploy(&game.exec, marines, .{
        .unit = marines,
        .from = check.from,
        .to = shut,
    });
    try std.testing.expect(refused != null);
    try std.testing.expectEqual(@as(?u8, '.'), cellAt(shading, shut));
}

test "deployReach leaves out the enemy's Zone of Influence and the ground Models stand on" {
    var game: Game = undefined;
    try game.init(.one_bridge_too_close);
    defer game.deinit();
    const standing = try game.place(0, .marine, &.{at(2850, 300)});
    _ = standing;
    const marines = try game.reserve(0, .marine, 6);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    const shading = try query.deployReach(arena, view, .{ .unit = marines });
    // In the Zone (see the checkDeploy test) and under the Marine standing there.
    try std.testing.expectEqual(@as(?u8, '.'), cellAt(shading, at(2650, 300)));
    try std.testing.expectEqual(@as(?u8, '.'), cellAt(shading, at(2850, 300)));
    var open: usize = 0;
    for (shading.cells, 0..) |cell, index| {
        if (cell != '#') continue;
        open += 1;
        const end = centreOf(shading, index);
        const check = try query.checkDeploy(arena, view, marines, end, .entry_edge, null);
        try std.testing.expect(!check.in_zone);
    }
    try std.testing.expect(open > 0);
}

/// The Marines of a Deploy of `count`, from the Entry Edge down to (900, 337).
fn deployingMarines(game: *Game, count: u8) !ids.UnitId {
    return game.reserve(0, .marine, count);
}

const deploying: query.Deploying = .{ .from = at(900, -63) };

/// Hand-placed Followers of a Deploy to (900, 337): the engine's own spots, as the web sends them.
fn handPlaced(
    arena: std.mem.Allocator,
    spots: []const geometry.place_followers.Spot,
) ![]const preview.HandPlaced {
    const placed = try arena.alloc(preview.HandPlaced, spots.len);
    for (placed, spots) |*hand, spot| hand.* = .{ .model = spot.model, .at = spot.at.? };
    return placed;
}

test "previewMove of a Deploy sets the Followers, and judges those put down by hand" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try deployingMarines(&game, 6);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    const move: query.Move = .{ .unit = marines, .leader = 0, .to = at(900, 337) };
    const auto = try query.previewMove(arena, view, move, &.{}, deploying);
    try std.testing.expectEqual(null, auto.check.problem);
    try std.testing.expectEqual(null, auto.snapped);
    try std.testing.expectEqual(5, auto.spots.len);
    // The Speed in Reserves, as 6 Marines have it.
    try std.testing.expectEqual(400, auto.reach.?);
    const hand = try handPlaced(arena, auto.spots);
    const by_hand = try query.previewMove(arena, view, move, hand, deploying);
    try std.testing.expectEqual(null, by_hand.followers_check.?.problem);
    // One put on the Leading Model is not.
    var stacked = try arena.dupe(preview.HandPlaced, hand);
    stacked[0].at = at(900, 337);
    const bad = try query.previewMove(arena, view, move, stacked, deploying);
    try std.testing.expect(bad.followers_check.?.problem != null);
    const followers = try arena.alloc(Point, hand.len);
    for (followers, hand) |*point, one| point.* = one.at;
    try expectAccepted(try movement.deploy(&game.exec, marines, .{
        .unit = marines,
        .from = deploying.from,
        .to = move.to,
        .followers = followers,
    }));
}

test "followerReach of a Deploy shades the spots a hand-placed Follower may take" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try deployingMarines(&game, 6);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    const move: query.Move = .{ .unit = marines, .leader = 0, .to = at(900, 337) };
    const auto = try query.previewMove(arena, view, move, &.{}, deploying);
    const hand = try handPlaced(arena, auto.spots);
    const shading = try query.followerReach(arena, view, move, hand[1..], 1, deploying);
    var taken: ?Point = null;
    for (shading.cells, 0..) |cell, index| {
        if (cell == '#') taken = centreOf(shading, index);
    }
    var moved = try arena.dupe(preview.HandPlaced, hand);
    moved[0].at = taken.?;
    const shown = try query.previewMove(arena, view, move, moved, deploying);
    try std.testing.expectEqual(null, shown.followers_check.?.problem);
}

test "autoCoherency of a Deploy keeps legal hand Followers, and is no crash when cramped" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    const marines = try deployingMarines(&game, 6);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    const move: query.Move = .{ .unit = marines, .leader = 0, .to = at(900, 337) };
    const auto = try query.previewMove(arena, view, move, &.{}, deploying);
    const hand = try handPlaced(arena, auto.spots);
    const kept = try preview.autoCoherency(arena, view, move, hand[0..1], deploying);
    try std.testing.expect(kept.in_coherency);
    try std.testing.expectEqual(hand[0].at, kept.spots[0].at.?);
}

fn box(left: i32, top: i32, right: i32, bottom: i32) geometry.Terrain {
    const corners: []const Point = &.{
        at(left, top),
        at(right, top),
        at(right, bottom),
        at(left, bottom),
    };
    return .{ .kind = .wall, .size = 3, .footprint = corners };
}

/// A pocket just wide enough for the Leading Model, open at the top by one Base's width.
const pocket: []const geometry.Terrain = &.{
    box(700, 150, 835, 212),  box(965, 150, 1100, 212),
    box(700, 212, 775, 530),  box(1025, 212, 1100, 530),
    box(775, 462, 1025, 530),
};

test "a Deploy into a pocket too small for the Followers sets none, and judges that no crash" {
    var game: Game = undefined;
    try game.init(.acropolis);
    defer game.deinit();
    game.state.public.map.terrain = pocket;
    const marines = try deployingMarines(&game, 20);
    const view = &game.state.public;
    const arena = game.arena.allocator();
    const move: query.Move = .{ .unit = marines, .leader = 0, .to = at(900, 337) };
    const shown = try query.previewMove(arena, view, move, &.{}, .{ .from = at(900, -63) });
    try std.testing.expectEqual(null, shown.check.problem);
    try std.testing.expectEqual(19, shown.spots.len);
    for (shown.spots) |spot| try std.testing.expectEqual(@as(?Point, null), spot.at);
    const auto = try preview.autoCoherency(arena, view, move, &.{}, .{ .from = at(900, -63) });
    try std.testing.expect(!auto.in_coherency);
}
