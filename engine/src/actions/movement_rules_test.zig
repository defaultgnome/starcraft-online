//! The abilities that change how a Unit moves (`Question.movement_rules`, `.coherency`) and a
//! move Directly Towards (rules 4.5), proved with test-only answers through the `*With` seams.

const std = @import("std");
const base_size = @import("../base_size.zig");
const data = @import("data");
const abilities = @import("../abilities.zig");
const applying = @import("../apply.zig");
const questions = @import("../rules/question.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const move_directly = @import("../abilities/move_directly.zig");
const movement = @import("movement.zig");
const Ctx = @import("../abilities/ctx.zig").Ctx;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;
const Model = @import("../unit.zig").Model;
const Unit = @import("../unit.zig").Unit;
const Point = geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

/// Test-only answers standing in for the card texts.
fn lookup(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .large => .{ .kind = .passive, .answer = largeAnswer },
        .raptor_strain => .{ .kind = .passive, .answer = raptorStrainAnswer },
        .tunneling_claws => .{ .kind = .passive, .answer = tunnelingClawsAnswer },
        .squadron => .{ .kind = .passive, .answer = squadronAnswer },
        else => abilities.ability(id),
    };
}

fn withoutSquadron(id: data.AbilityId) abilities.Ability {
    return if (id == .squadron) .{ .kind = .passive } else abilities.ability(id);
}

fn withoutLarge(id: data.AbilityId) abilities.Ability {
    return if (id == .large) .{ .kind = .passive } else abilities.ability(id);
}

fn largeAnswer(_: *const Reader, _: abilities.Holder, question: *questions.Question) void {
    switch (question.*) {
        .movement_rules => |*rules| {
            rules.gap_clearance = 300;
            rules.removes_size_max = 1;
        },
        else => {},
    }
}

fn raptorStrainAnswer(
    _: *const Reader,
    _: abilities.Holder,
    question: *questions.Question,
) void {
    switch (question.*) {
        .movement_rules => |*rules| {
            rules.passes_size_max = 4;
            rules.ignores_access_points = true;
        },
        else => {},
    }
}

fn tunnelingClawsAnswer(
    reader: *const Reader,
    _: abilities.Holder,
    question: *questions.Question,
) void {
    switch (question.*) {
        .movement_rules => |*rules| {
            if (!reader.unit(rules.unit).statuses.burrowed) return;
            rules.through_units = true;
            rules.keeps_burrowed = true;
        },
        else => {},
    }
}

fn squadronAnswer(_: *const Reader, _: abilities.Holder, question: *questions.Question) void {
    switch (question.*) {
        .coherency => |*coherency| coherency.distance = 400,
        else => {},
    }
}

const Game = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// Round 1, Movement Phase, on an open 54 by 36 inch table with `terrain`.
    fn init(game: *Game, terrain: []const geometry.Terrain) void {
        base_size.test_fixture_sizes = true;
        game.arena = .init(std.testing.allocator);
        game.state = .{ .seed = 0, .prng = .init(0), .public = .{
            .rules_version = .current,
            .round = 1,
            .phase = .movement,
            .map = .{ .width = 5400, .height = 3600, .terrain = terrain },
            .units = &.{},
            .decisions = &.{},
        } };
        game.exec = Exec.init(game.arena.allocator(), &game.state);
    }

    fn deinit(game: *Game) void {
        base_size.test_fixture_sizes = false;
        game.arena.deinit();
    }

    fn apply(game: *Game, event: Event) !void {
        try applying.apply(game.arena.allocator(), &game.state.public, event);
    }

    fn place(
        game: *Game,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        positions: []const Point,
    ) !ids.UnitId {
        return game.placeUpgraded(owner, profile, positions, &.{});
    }

    fn placeUpgraded(
        game: *Game,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        positions: []const Point,
        upgrades: []const data.UpgradeId,
    ) !ids.UnitId {
        const held = game.state.public.units;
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
        const id: ids.UnitId = @intCast(held.len + 1);
        try game.apply(.{ .unit_deployed = .{
            .id = id,
            .owner = owner,
            .profile = profile,
            .deployed = true,
            .models = models,
            .upgrades = upgrades,
        } });
        return id;
    }

    fn forceField(game: *Game, centre: Point) !void {
        try game.apply(.{ .token_added = .{
            .id = 1,
            .kind = .force_field,
            .owner = 1,
            .from_unit = null,
            .circle = .{ .centre = centre, .radius = 100 },
        } });
    }

    fn moveTo(game: *Game, id: ids.UnitId, to: Point) !?Rejection {
        game.exec.state.lookup = &lookup;
        return movement.move(&game.exec, id, .{ .unit = id, .to = to });
    }

    fn unit(game: *Game, id: ids.UnitId) *const Unit {
        return game.state.public.findUnit(id).?;
    }

    fn emitted(game: *const Game, tag: std.meta.Tag(Event)) usize {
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

/// Called at comptime, so the corners live as long as the test.
fn rectangle(
    comptime kind: geometry.Terrain.Kind,
    comptime size: u8,
    comptime from: Point,
    comptime to: Point,
) geometry.Terrain {
    const corners = [_]Point{ from, at(to.x, from.y), to, at(from.x, to.y) };
    return .{ .footprint = &corners, .size = size, .kind = kind };
}

test "Large: the Siege Tank is refused through a 2.5 inch gap" {
    const walls = comptime [_]geometry.Terrain{
        rectangle(.wall, 3, at(0, 1000), at(1500, 1100)),
        rectangle(.wall, 3, at(1750, 1000), at(5400, 1100)),
    };
    var game: Game = undefined;
    game.init(&walls);
    defer game.deinit();
    const tank = try game.place(0, .siege_tank, &.{at(1625, 800)});
    try expectEqual(Rejection.path_blocked, try game.moveTo(tank, at(1625, 1300)));
    // Without Large, a Size 2 Base goes through.
    const through: @import("../command.zig").Command.UnitPath = .{
        .unit = tank,
        .to = at(1625, 1300),
    };
    game.exec.state.lookup = &withoutLarge;
    const plain = try movement.move(&game.exec, tank, through);
    try expectEqual(null, plain);
}

test "Large: the Siege Tank crushes a Size 1 wall it crosses or ends on" {
    const walls = comptime [_]geometry.Terrain{
        rectangle(.wall, 1, at(1200, 500), at(1250, 1500)),
        rectangle(.wall, 1, at(1600, 500), at(1650, 1500)),
        rectangle(.wall, 1, at(3000, 500), at(3050, 1500)),
    };
    var game: Game = undefined;
    game.init(&walls);
    defer game.deinit();
    const tank = try game.place(0, .siege_tank, &.{at(1000, 1000)});
    try expectEqual(null, try game.moveTo(tank, at(1620, 1000)));
    try expectEqual(2, game.emitted(.terrain_removed));
    try expectEqual(0, game.state.public.present() & 0b011);
    try expect(game.state.public.present() & 0b100 != 0);
}

test "Raptor Strain: over a Size 4 block, not across a Force Field" {
    const block = comptime [_]geometry.Terrain{
        rectangle(.platform, 4, at(1200, 500), at(1400, 1500)),
    };
    var game: Game = undefined;
    game.init(&block);
    defer game.deinit();
    const raptor = try game.place(0, .raptor, &.{at(1000, 1000)});
    try expectEqual(null, try game.moveTo(raptor, at(1600, 1000)));
    try expectEqual(at(1600, 1000), game.unit(raptor).models[0].position);
    // FAQ: Force Fields are terrain the ability does not pass.
    // The way round it is longer than the lone Raptor's 9 inches.
    try game.forceField(at(2040, 1000));
    try expectEqual(Rejection.path_blocked, try game.moveTo(raptor, at(2480, 1000)));
}

test "Tunneling Claws: a BURROWED Roach goes through enemy bases, not a Force Field" {
    var game: Game = undefined;
    game.init(&.{});
    defer game.deinit();
    const roach = try game.placeUpgraded(0, .roach, &.{at(1000, 1000)}, &.{.tunneling_claws});
    _ = try game.place(1, .marine, &.{ at(1000, 1250), at(870, 1250), at(1130, 1250) });
    try game.apply(.{ .status_changed = .{ .unit = roach, .status = .burrowed, .on = true } });
    try expectEqual(null, try game.moveTo(roach, at(1000, 1500)));
    try expect(game.unit(roach).statuses.burrowed);
    // FAQ: not through a Force Field, which is terrain.
    try game.forceField(at(1300, 1500));
    // The way round it is longer than the lone Roach's 7 inches.
    try expectEqual(Rejection.path_blocked, try game.moveTo(roach, at(1650, 1500)));
}

test "Tunneling Claws: not while the Roach is above ground" {
    var game: Game = undefined;
    game.init(&.{});
    defer game.deinit();
    const roach = try game.placeUpgraded(0, .roach, &.{at(1000, 1000)}, &.{.tunneling_claws});
    _ = try game.place(1, .marine, &.{ at(1000, 1250), at(870, 1250), at(1130, 1250) });
    const refused = try game.moveTo(roach, at(1000, 1500));
    try expect(refused != null);
}

test "Squadron: Zerglings set 3.5 inches from the Leading Model are In Coherency" {
    var game: Game = undefined;
    game.init(&.{});
    defer game.deinit();
    const zerglings = try game.place(0, .zergling, &.{ at(1000, 1000), at(1350, 1000) });
    const path: @import("../command.zig").Command.UnitPath = .{
        .unit = zerglings,
        .to = at(1000, 1300),
        .followers = &.{at(1350, 1300)},
    };
    game.exec.state.lookup = &lookup;
    try expectEqual(null, try movement.move(&game.exec, zerglings, path));
    try expect(game.unit(zerglings).in_coherency);
    // Without Squadron the same placement is refused.
    game.exec.state.lookup = &withoutSquadron;
    try expectEqual(
        Rejection.not_in_coherency,
        try movement.move(&game.exec, zerglings, .{
            .unit = zerglings,
            .to = at(1000, 1600),
            .followers = &.{at(1350, 1600)},
        }),
    );
}

fn ctxOf(game: *Game) Ctx {
    return .{
        .exec = &game.exec,
        .reader = game.exec.reader(),
        .player = 0,
        .ability = .lunge,
        .resolving_floor = 0,
    };
}

test "R-123 Lunge: the move goes round a wall and ends no farther from the attacker" {
    const wall = comptime [_]geometry.Terrain{rectangle(.wall, 3, at(1400, 900), at(1450, 1100))};
    var game: Game = undefined;
    game.init(&wall);
    defer game.deinit();
    const hydralisk = try game.place(0, .hydralisk, &.{at(1000, 1000)});
    const attacker = try game.place(1, .marine, &.{at(3000, 1000)});
    var ctx = ctxOf(&game);
    ctx.exec.state.lookup = &lookup;
    ctx.reader.lookup = &lookup;
    try move_directly.moveDirectly(&ctx, .{
        .unit = hydralisk,
        .target = .{ .unit = attacker },
        .direction = .towards,
        .distance = 800,
    });
    const leader = game.unit(hydralisk).models[0].position;
    // On the line, past the wall, as far as the way round lets it.
    try expectEqual(1000, leader.y);
    try expect(leader.x > 1450);
    try expect(leader.x <= 1800);
    try expectEqual(1, game.emitted(.leading_model_moved));
}

fn lunge(game: *Game, unit: ids.UnitId, target: ids.UnitId, direction: anytype) !void {
    var ctx = ctxOf(game);
    ctx.exec.state.lookup = &lookup;
    ctx.reader.lookup = &lookup;
    try move_directly.moveDirectly(&ctx, .{
        .unit = unit,
        .target = .{ .unit = target },
        .direction = direction,
        .distance = 400,
    });
}

test "4.5 Directly Towards: the Followers are set as close to the target as they can be" {
    var game: Game = undefined;
    game.init(&.{});
    defer game.deinit();
    const hydralisks = try game.place(0, .hydralisk, &.{ at(1000, 1000), at(1000, 1200) });
    const attacker = try game.place(1, .marine, &.{at(3000, 1000)});
    try lunge(&game, hydralisks, attacker, .towards);
    const models = game.unit(hydralisks).models;
    try expectEqual(at(1400, 1000), models[0].position);
    // Ahead of the Leading Model, not kept 2 inches to its side.
    try expect(models[1].position.x > models[0].position.x);
    try expect(game.unit(hydralisks).in_coherency);
}

test "4.5 Directly Away: the move ends farther off and the Followers as far as they can be" {
    var game: Game = undefined;
    game.init(&.{});
    defer game.deinit();
    const hydralisks = try game.place(0, .hydralisk, &.{ at(1000, 1000), at(1000, 1200) });
    const attacker = try game.place(1, .marine, &.{at(1500, 1000)});
    try lunge(&game, hydralisks, attacker, .away);
    const models = game.unit(hydralisks).models;
    try expectEqual(at(600, 1000), models[0].position);
    try expect(models[1].position.x < models[0].position.x);
}

test "4.5 the Leading Model is the one with the shortest route, not the nearest" {
    // Between the near Model and the target, a wall the far Model's line clears.
    const wall = comptime [_]geometry.Terrain{rectangle(.wall, 3, at(1700, 200), at(1750, 1800))};
    var game: Game = undefined;
    game.init(&wall);
    defer game.deinit();
    const hydralisks = try game.place(0, .hydralisk, &.{ at(1600, 1000), at(1700, 2300) });
    const attacker = try game.place(1, .marine, &.{at(2000, 1000)});
    try lunge(&game, hydralisks, attacker, .towards);
    for (game.exec.events.items) |event| {
        if (event != .leading_model_moved) continue;
        try expectEqual(1, event.leading_model_moved.model);
        break;
    } else return error.TestUnexpectedResult;
}

test "Tunneling Claws: a Coherency Link still does not pass through another Unit" {
    var game: Game = undefined;
    game.init(&.{});
    defer game.deinit();
    const roaches = try game.placeUpgraded(
        0,
        .roach,
        &.{ at(1630, 700), at(1630, 830) },
        &.{.tunneling_claws},
    );
    try game.apply(.{ .status_changed = .{ .unit = roaches, .status = .burrowed, .on = true } });
    // A row of friends between the two places, too close together for a link to pass.
    _ = try game.place(0, .marine, &.{ at(1500, 1250), at(1630, 1250), at(1760, 1250) });
    const path: @import("../command.zig").Command.UnitPath = .{
        .unit = roaches,
        .to = at(1630, 1100),
        .followers = &.{at(1630, 1400)},
    };
    game.exec.state.lookup = &lookup;
    const refused = try movement.move(&game.exec, roaches, path);
    try expectEqual(Rejection.not_in_coherency, refused);
}

test "token radii: what the board refuses, applying refuses too" {
    var game: Game = undefined;
    game.init(&.{});
    defer game.deinit();
    var token: @import("../token.zig").Token = .{
        .id = 1,
        .kind = .force_wall,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = at(1000, 1000), .radius = geometry.limits.token_radius_max + 1 },
    };
    try std.testing.expectError(error.InvalidToken, game.apply(.{ .token_added = token }));
    token.circle.radius = geometry.limits.token_radius_max;
    try game.apply(.{ .token_added = token });
    const board = try @import("../query/scene.zig").load(game.arena.allocator(), game.exec.view());
    try expectEqual(1, board.tokens.len);
}

test "Close Ranks: a pinned Model standing on a token stays where it is" {
    var game: Game = undefined;
    game.init(&.{});
    defer game.deinit();
    const marines = try game.place(0, .marine, &.{ at(1000, 1000), at(1000, 1126) });
    const enemy = try game.place(1, .marine, &.{at(1000, 1252)});
    // A DISPLACEMENT token the pinned Model ended on as a Leading Model.
    try game.apply(.{ .token_added = .{
        .id = 1,
        .kind = .shade,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = at(1000, 1126), .radius = 30 },
        .displacement = true,
    } });
    const followers = @import("followers.zig");
    const staged = try followers.stage(&game.exec, marines, 0, null);
    const path = try game.arena.allocator().dupe(Point, &.{ at(1000, 1000), at(1126, 1126) });
    const outcome = try followers.placeAll(&game.exec, &staged, .{
        .path = path,
        .rule = .{ .charge = &.{enemy} },
        .goal = .{ .close_ranks = .{ .engaged = &.{enemy}, .pinned = &.{1} } },
        .manual = &.{at(1000, 1126)},
    });
    try expect(outcome == .placed);
}

test "the move preview asks the same movement rules as the server" {
    const walls = comptime [_]geometry.Terrain{
        rectangle(.wall, 3, at(0, 1000), at(1500, 1100)),
        rectangle(.wall, 3, at(1750, 1000), at(5400, 1100)),
    };
    var game: Game = undefined;
    game.init(&walls);
    defer game.deinit();
    const tank = try game.place(0, .siege_tank, &.{at(1625, 800)});
    const preview = @import("../query/movement.zig");
    const move: preview.Move = .{ .unit = tank, .leader = 0, .to = at(1625, 1300) };
    game.exec.state.lookup = &withoutLarge;
    var plain_reader = game.exec.reader();
    const plain = try preview.checkMoveOf(&plain_reader, move);
    try expectEqual(null, plain.problem);
    game.exec.state.lookup = &lookup;
    var large_reader = game.exec.reader();
    const large = try preview.checkMoveOf(&large_reader, move);
    try expectEqual(.no_way, large.problem.?);
}

test "R-123 an Engaged Unit does not move Directly Towards" {
    var game: Game = undefined;
    game.init(&.{});
    defer game.deinit();
    const hydralisks = try game.place(0, .hydralisk, &.{at(1000, 1000)});
    const attacker = try game.place(1, .marine, &.{at(1150, 1000)});
    var ctx = ctxOf(&game);
    ctx.exec.state.lookup = &lookup;
    ctx.reader.lookup = &lookup;
    try move_directly.moveDirectly(&ctx, .{
        .unit = hydralisks,
        .target = .{ .unit = attacker },
        .direction = .towards,
        .distance = 800,
    });
    try expectEqual(0, game.exec.events.items.len);
}
