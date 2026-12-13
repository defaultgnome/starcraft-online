//! Game tests: the Draft and setup from lists.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectError = std.testing.expectError;

const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

const terrans: engine.lists.List = .{
    .faction_card = .raynors_raiders,
    .tactical_cards = &.{.barracks},
    .units = &.{
        .{ .profile = .marine, .models = 6 },
        .{ .profile = .jim_raynor, .models = 1 },
    },
};
const zerg: engine.lists.List = .{
    .faction_card = .zerg_swarm,
    .creep_card = .accelerating_creep,
    .units = &.{.{ .profile = .zergling, .models = 12 }},
};

const fixed: engine.Setup.CardChoice = .{
    .fixed = .{ .mission = .frontlines, .deployment = .breach, .red = 1 },
};
/// Both bring Frontlines and Breach.
const drafted: engine.Setup.CardChoice = .{ .draft = .{
    .missions = .{ .{ .frontlines, .hold_position }, .{ .frontlines, .supply_drop } },
    .deployments = .{ .{ .breach, .typhoon }, .{ .breach, .gauntlet } },
} };

const Game = struct {
    arena: std.heap.ArenaAllocator = .init(std.testing.allocator),
    state: engine.State = undefined,
    opening: []const engine.Event = &.{},

    fn start(game: *Game, cards: engine.Setup.CardChoice, roster: engine.GameView.Roster) !void {
        const arena = game.arena.allocator();
        const armies = .{ terrans, zerg };
        const setup = try engine.setup_build.fromLists(arena, table, armies, cards, roster);
        const started = try engine.newGame(arena, setup, .current, 42);
        game.state = started.state;
        game.opening = started.events;
    }

    fn top(game: *const Game) engine.Decision {
        return game.state.public.decisionTop().?;
    }

    fn send(game: *Game, command: engine.Command) !engine.StepResult {
        const player = game.top().player();
        var scratch: std.heap.ArenaAllocator = .init(game.arena.allocator());
        defer scratch.deinit();
        return engine.step(game.arena.allocator(), &scratch, &game.state, player, command);
    }

    fn accept(game: *Game, command: engine.Command) ![]const engine.Event {
        const result = try game.send(command);
        try expect(result == .accepted);
        return result.accepted;
    }

    fn choose(game: *Game, option: u8) !void {
        _ = try game.accept(.{ .choose = .{ .option = option } });
    }

    fn pick(game: *Game, option: u8) !void {
        _ = try game.accept(.{ .draft_pick = .{ .option = option } });
    }

    fn expectOptions(
        game: *const Game,
        player: engine.PlayerId,
        kind: engine.DraftKind,
        options: anytype,
    ) !void {
        const asked = game.top().draft_pick;
        try expectEqual(player, asked.player);
        try expectEqual(kind, asked.kind);
        try expectEqual(options.len, asked.option_count);
        try expectEqual(options.len, asked.options.len);
        for (options, asked.options) |card, id| try expectEqual(@backingInt(card), id);
    }
};

test "setup from lists puts every Unit in Reserves with no Models, seat 0's first" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const upgraded: engine.lists.List = .{
        .faction_card = .raynors_raiders,
        .units = &.{.{ .profile = .marine, .models = 9, .upgrades = &.{ .agg_12, .slugthrower } }},
    };
    const setup = try engine.setup_build.fromLists(
        arena.allocator(),
        table,
        .{ upgraded, zerg },
        fixed,
        .closed,
    );
    try expectEqual(2, setup.units.len);
    for (setup.units, 1.., 0..) |unit, id, owner| {
        try expectEqual(id, unit.id);
        try expectEqual(owner, unit.owner);
        try expect(!unit.deployed);
        try expectEqual(0, unit.models.len);
    }
    try expectEqual(9, setup.units[0].model_count_starting);
    try expectEqual(12, setup.units[1].model_count_starting);
    const kept = upgraded.units[0].upgrades;
    try std.testing.expectEqualSlices(data.UpgradeId, kept, setup.units[0].upgrades);
    try expectEqual(.closed, setup.roster);
}

test "fixed cards start at the First Player roll-off, then Round 1" {
    var game: Game = .{};
    defer game.arena.deinit();
    try game.start(fixed, .open);
    const view = &game.state.public;
    try expectEqual(.draft, view.stage);
    try expectEqual(.frontlines, view.mission.?);
    try expectEqual(.breach, view.deployment.?);
    try expectEqual(1800, view.markers[0].position.x);
    try expectEqual(.blue, view.players[0].colour.?);
    try expectEqual(.red, view.players[1].colour.?);
    try expectEqual(.raynors_raiders, view.players[0].faction_card.?);
    try expectEqual(2, view.players[0].cards.len);
    try expectEqual(.barracks, view.players[0].cards[1].card.tactical);
    try expectEqual(.accelerating_creep, view.players[1].cards[1].card.creep);

    const asked = game.top().choice;
    try expectEqual(.first_player_marker, asked.kind);
    try expectEqual(2, asked.option_count);
    try expectEqual(asked.player, asked.option_default);
    const refused = try game.send(.{ .choose = .{ .option = 2 } });
    try expectEqual(.wrong_decision, refused.rejected);

    // The winner may hand the Marker over.
    const other = 1 - asked.player;
    try game.choose(other);
    try expectEqual(.playing, view.stage);
    try expectEqual(other, view.first_player);
    try expectEqual(1, view.round);
    try expectEqual(.movement, view.phase);
    try expectEqual(.first_activation, game.top().choice.kind);
    try expectEqual(other, game.top().player());
}

test "the Draft: Colour, Draft control, then two removals and a pick, twice" {
    var game: Game = .{};
    defer game.arena.deinit();
    try game.start(drafted, .open);
    const view = &game.state.public;
    const winner = game.top().player();
    const other = 1 - winner;
    try expectEqual(.draft, view.stage);
    try expectEqual(.colour, game.top().choice.kind);
    try game.choose(1);
    try expectEqual(.blue, view.players[winner].colour.?);
    try expectEqual(.red, view.players[other].colour.?);
    try expectEqual(.draft_control, game.top().choice.kind);
    try expectEqual(winner, game.top().player());
    // The winner takes the Deployment Draft, so removes from the Mission Draft.
    try game.choose(1);

    const Mission = data.MissionCardId;
    const missions = [_]Mission{ .frontlines, .hold_position, .frontlines, .supply_drop };
    try game.expectOptions(winner, .remove_mission, &missions);
    // Who brought each card travels with it, so two copies stay told apart.
    try std.testing.expectEqualSlices(u16, &.{ 0, 0, 1, 1 }, game.top().draft_pick.owners);
    const refused = try game.send(.{ .draft_pick = .{ .option = 4 } });
    try expectEqual(.wrong_decision, refused.rejected);
    // FAQ: removing one of two identical cards leaves the other.
    try game.pick(0);
    try game.expectOptions(winner, .remove_mission, missions[1..]);
    try std.testing.expectEqualSlices(u16, &.{ 0, 1, 1 }, game.top().draft_pick.owners);
    try game.pick(0);
    try game.expectOptions(other, .pick_mission, &[_]Mission{ .frontlines, .supply_drop });
    try game.pick(0);
    try expectEqual(.frontlines, view.mission.?);

    const Deployment = data.DeploymentCardId;
    const deployments = [_]Deployment{ .breach, .typhoon, .breach, .gauntlet };
    try game.expectOptions(other, .remove_deployment, &deployments);
    try game.pick(1);
    try game.pick(2);
    try game.expectOptions(winner, .pick_deployment, &[_]Deployment{ .breach, .breach });
    try game.pick(1);
    try expectEqual(.breach, view.deployment.?);
    try expectEqual(.first_player_marker, game.top().choice.kind);

    game.state.forced_dice = &.{};
    try game.choose(game.top().choice.option_default);
    try expectEqual(.playing, view.stage);
}

test "timeouts finish the Draft, and the events rebuild a Closed Lists view" {
    var game: Game = .{};
    defer game.arena.deinit();
    try game.start(drafted, .closed);
    const arena = game.arena.allocator();
    var seen = try engine.view(arena, &game.state, 0);
    for (0..16) |_| {
        if (game.state.public.stage == .playing) break;
        const events = try game.accept(.timeout);
        for (events) |event| try engine.apply(arena, &seen, event);
    }
    try expectEqual(.playing, game.state.public.stage);
    const now = try engine.view(arena, &game.state, 0);
    const now_hash = try engine.query.hashView(arena, &now);
    const seen_hash = try engine.query.hashView(arena, &seen);
    try std.testing.expectEqualStrings(now_hash, seen_hash);
}

fn expectRefused(setup: engine.Setup, wanted: anyerror) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try expectError(wanted, engine.newGame(arena.allocator(), setup, .current, 42));
}

test "newGame refuses a list, cards or a map the game cannot be played with" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const build = engine.setup_build.fromLists;
    const memory = arena.allocator();
    const good = try build(memory, table, .{ terrans, zerg }, fixed, .open);

    const empty: engine.lists.List = .{ .faction_card = .zerg_swarm };
    const no_units = try build(memory, table, .{ terrans, empty }, fixed, .open);
    try expectRefused(no_units, error.ListIllegal);
    var poor = good;
    poor.minerals_max = 100;
    try expectRefused(poor, error.ListIllegal);

    var small = good;
    small.map.width = 4400;
    try expectRefused(small, error.MapSizeMismatch);

    // R-011: at a Custom table the Mission Card is for the map's scale.
    var custom = good;
    custom.minerals_max = 2000;
    _ = try engine.newGame(arena.allocator(), custom, .current, 42);
    custom.cards.fixed.mission = .frontlines_skirmish;
    try expectRefused(custom, error.MissionCardWrongScale);

    var no_such_seat = good;
    no_such_seat.cards.fixed.red = 2;
    try expectRefused(no_such_seat, error.PlayerOutOfRange);

    var repeated = good;
    repeated.cards = drafted;
    repeated.cards.draft.missions[1] = .{ .frontlines, .frontlines };
    try expectRefused(repeated, error.CardRepeated);
}

test "R-074 a map with IMPASSABLE terrain under a Mission Marker is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // Breach prints Marker 1 at 18", 6"; the block reaches half an inch into it.
    const block: []const engine.geometry.Point = &.{
        .{ .x = 1850, .y = 500 }, .{ .x = 2000, .y = 500 },
        .{ .x = 2000, .y = 700 }, .{ .x = 1850, .y = 700 },
    };
    var map = table;
    map.terrain = &.{.{ .kind = .platform, .size = 2, .footprint = block }};
    const armies = .{ terrans, zerg };
    const memory = arena.allocator();
    const setup = try engine.setup_build.fromLists(memory, map, armies, fixed, .open);
    try expectRefused(setup, error.MarkerOnImpassable);
}

test "newGame returns the events that led to the first Decision" {
    var game: Game = .{};
    defer game.arena.deinit();
    try game.start(fixed, .open);
    var rolls: usize = 0;
    for (game.opening) |event| {
        if (event == .dice_rolled) rolls += 1;
    }
    try expect(rolls >= 2);
    try expectEqual(.colour_set, std.meta.activeTag(game.opening[0]));
    const last = game.opening[game.opening.len - 1];
    try expectEqual(.first_player_marker, last.decision_pushed.choice.kind);
}

test "newGame refuses Units that are not the lists'" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const armies = .{ terrans, zerg };
    const good = try engine.setup_build.fromLists(memory, table, armies, fixed, .open);

    var short = good;
    short.units = good.units[0 .. good.units.len - 1];
    try expectRefused(short, error.UnitsNotFromLists);

    var bigger = good;
    const units = try memory.dupe(engine.Unit, good.units);
    units[0].model_count_starting = 30;
    bigger.units = units;
    try expectRefused(bigger, error.UnitsNotFromLists);

    units[0] = good.units[0];
    units[1].id = units[0].id;
    try expectRefused(bigger, error.UnitsNotFromLists);
}

/// `count` Units of 18 Swarmlings, with the cards that open their Army Slots.
fn swarm(arena: std.mem.Allocator, count: usize) !engine.lists.List {
    const units = try arena.alloc(engine.lists.ListUnit, count);
    @memset(units, .{ .profile = .swarmling, .models = 18 });
    const cards = try arena.alloc(data.TacticalCardId, count - 3);
    @memset(cards, .spawning_pool);
    return .{
        .faction_card = .zerg_swarm,
        .creep_card = .accelerating_creep,
        .tactical_cards = cards,
        .units = units,
    };
}

test "every Unit of a legal mirror of swarms fits on the battlefield" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const army = try swarm(memory, 9);
    const armies = .{ army, army };
    const setup = try engine.setup_build.fromLists(memory, table, armies, fixed, .open);
    var view = (try engine.newGame(memory, setup, .current, 42)).state.public;
    const models = try memory.alloc(engine.Model, 18);
    @memset(models, .{
        .position = .{ .x = 100, .y = 100 },
        .base = .{ .circle = .{ .radius = 50 } },
        .damage = 0,
    });
    // 324 Models.
    for (setup.units) |unit| {
        var deployed = unit;
        deployed.deployed = true;
        deployed.models = models;
        try engine.apply(memory, &view, .{ .unit_deployed = deployed });
    }
}

test "newGame refuses armies with more Models than the battlefield holds" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    // 15 Units each is 540 Models.
    const army = try swarm(memory, 15);
    const armies = .{ army, army };
    var setup = try engine.setup_build.fromLists(memory, table, armies, fixed, .open);
    setup.minerals_max = 10_000;
    try expectRefused(setup, error.TooManyModels);
}

test "R-011 lists that name Draft cards must name the seat's Draft cards" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var first = terrans;
    first.mission_cards = &.{ .hold_position, .frontlines };
    first.deployment_cards = &.{ .breach, .typhoon };
    var second = zerg;
    second.mission_cards = &.{ .frontlines, .supply_drop };
    second.deployment_cards = &.{ .breach, .gauntlet };
    const build = engine.setup_build.fromLists;
    // The same cards, in another order, are the same cards.
    const good = try build(memory, table, .{ first, second }, drafted, .open);
    _ = try engine.newGame(memory, good, .current, 42);
    // Lists that name none still start a game, as Setups stored before did.
    const bare = try build(memory, table, .{ terrans, zerg }, drafted, .open);
    _ = try engine.newGame(memory, bare, .current, 42);

    var other_mission = second;
    other_mission.mission_cards = &.{ .frontlines, .hold_position };
    const wrong_mission = try build(memory, table, .{ first, other_mission }, drafted, .open);
    try expectRefused(wrong_mission, error.DraftCardsNotFromLists);
    var other_deployment = first;
    other_deployment.deployment_cards = &.{ .breach, .gauntlet };
    const armies = .{ other_deployment, second };
    const wrong_deployment = try build(memory, table, armies, drafted, .open);
    try expectRefused(wrong_deployment, error.DraftCardsNotFromLists);
    // In a game with fixed cards the lists' cards are not the game's.
    const fixed_game = try build(memory, table, .{ first, second }, fixed, .open);
    _ = try engine.newGame(memory, fixed_game, .current, 42);
}

test "a Custom table's gas limit is its own, and a Setup without one takes a tenth" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var setup = try engine.setup_build.fromLists(memory, table, .{ terrans, zerg }, fixed, .open);
    setup.minerals_max = 2000;
    _ = try engine.newGame(memory, setup, .current, 42);
    // The Zerg army's Creep Card costs gas.
    setup.gas_max = 0;
    try expectRefused(setup, error.ListIllegal);
    setup.gas_max = 100;
    _ = try engine.newGame(memory, setup, .current, 42);
}
