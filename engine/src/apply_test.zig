//! Each event on a two-Unit view changes what it says and nothing else.

const std = @import("std");
const testing = std.testing;
const apply = @import("apply.zig").apply;
const decision_stack_depth_max = @import("apply.zig").decision_stack_depth_max;
const Event = @import("event.zig").Event;
const Decision = @import("decision.zig").Decision;
const limits = @import("geometry.zig").limits;
const GameView = @import("game_view.zig").GameView;
const Unit = @import("unit.zig").Unit;
const Model = @import("unit.zig").Model;
const Effect = @import("effect.zig").Effect;
const effects_per_unit_max = @import("effect.zig").effects_per_unit_max;
const Token = @import("token.zig").Token;
const tokens_max = @import("token.zig").tokens_max;
const UpgradeId = @import("data").UpgradeId;
const AbilityId = @import("data").AbilityId;
const Circle = @import("geometry.zig").Circle;
const edges_denied_max = @import("player.zig").edges_denied_max;

const model: Model = .{
    .position = .{ .x = 100, .y = 100 },
    .base = .{ .circle = .{ .radius = 49 } },
    .damage = 0,
};

const start: GameView = .{
    .rules_version = .current,
    .round = 1,
    .phase = .movement,
    .map = .{ .width = 4400, .height = 3000, .terrain = &.{ grass, grass } },
    .units = &.{
        .{ .id = 1, .owner = 0, .profile = .marine, .deployed = true, .models = &.{
            model,
            model,
        } },
        .{ .id = 3, .owner = 1, .profile = .marauder, .deployed = true, .models = &.{model} },
    },
    .decisions = &.{},
    .players = .{
        .{ .cards = &.{
            .{ .card = .{ .faction = .terran_armed_forces } },
            .{ .card = .{ .tactical = .barracks } },
        } },
        .{},
    },
};

const grass: @import("geometry.zig").Terrain = .{
    .footprint = &.{ .{ .x = 0, .y = 0 }, .{ .x = 100, .y = 0 }, .{ .x = 0, .y = 100 } },
    .size = 2,
    .kind = .grass,
};

/// A view and the arena its changes live in.
const Table = struct {
    arena: std.heap.ArenaAllocator,
    view: GameView,

    fn init() Table {
        return .{ .arena = .init(testing.allocator), .view = start };
    }

    fn deinit(table: *Table) void {
        table.arena.deinit();
    }

    fn run(table: *Table, event: Event) !void {
        try apply(table.arena.allocator(), &table.view, event);
    }

    fn unit(table: *const Table, id: u16) Unit {
        return table.view.findUnit(id).?.*;
    }

    /// The event is refused and the view stays as it was.
    fn refuses(table: *Table, expected: anyerror, event: Event) !void {
        const before = try json(table.arena.allocator(), table.view);
        try testing.expectError(expected, table.run(event));
        try testing.expectEqualStrings(before, try json(table.arena.allocator(), table.view));
    }
};

fn json(arena: std.mem.Allocator, value: anytype) ![]const u8 {
    return std.json.Stringify.valueAlloc(arena, value, .{});
}

test "decisions are pushed and resolved up to the stack's depth" {
    var table: Table = .init();
    defer table.deinit();
    try table.refuses(error.DecisionStackEmpty, .decision_resolved);
    const push: Event = .{ .decision_pushed = .{ .activation = .{ .player = 0 } } };
    for (0..decision_stack_depth_max) |_| try table.run(push);
    try table.refuses(error.DecisionStackFull, push);
    try table.run(.decision_resolved);
    try testing.expectEqual(decision_stack_depth_max - 1, table.view.decisions.len);
}

test "resolving the Charge move forgets the Charge a snapshot named, and only then" {
    var table: Table = .init();
    defer table.deinit();
    const move: Decision = .{ .charge_move = .{ .player = 0, .unit = 1, .distance = 1 } };
    try table.run(.{ .decision_pushed = move });
    table.view.charge = .{ .unit = 1, .leader = 1, .targets = &.{3} };
    try table.run(.{ .decision_pushed = .{ .activation = .{ .player = 1 } } });
    try table.run(.decision_resolved);
    try testing.expectEqual(1, table.view.charge.?.leader);
    try table.run(.decision_resolved);
    try testing.expectEqual(null, table.view.charge);
}

test "phase_started and round_started refuse rounds outside the game" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .phase_started = .{ .round = 2, .phase = .assault } });
    try testing.expectEqual(2, table.view.round);
    try testing.expectEqual(.assault, table.view.phase);
    const round_six: Event = .{ .phase_started = .{ .round = 6, .phase = .movement } };
    try table.refuses(error.RoundOutOfRange, round_six);
    try table.refuses(error.RoundOutOfRange, .{ .round_started = .{ .round = 0 } });
}

test "round_started resets flags, makes Units Stationary and hides the Burrowed" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .status_changed = .{ .unit = 3, .status = .burrowed, .on = true } });
    try table.run(.{ .player_passed = .{ .player = 1 } });
    try table.run(.{ .marker_changed = .{ .marker = 4, .value = .{ .controller = 1 } } });
    try table.run(.{ .round_started = .{ .round = 2 } });
    try testing.expectEqual(2, table.view.round);
    try testing.expect(!table.view.players[1].passed);
    try testing.expect(table.unit(1).statuses.stationary);
    try testing.expect(!table.unit(1).statuses.hidden);
    try testing.expect(table.unit(3).statuses.hidden);
    try testing.expectEqual(1, table.view.markers[4].controller_round_start.?);
}

test "Activation: activated, marked, cleared, and passing marks the rest" {
    var table: Table = .init();
    defer table.deinit();
    table.view.players[0].reaction_used = true;
    try table.run(.{ .unit_activated = .{ .unit = 3 } });
    try testing.expectEqual(1, table.view.active_player.?);
    try testing.expect(!table.view.players[0].reaction_used);
    try table.run(.{ .activation_marked = .{ .unit = 3, .phase = .movement } });
    try testing.expectEqual(.movement, table.unit(3).activated_in.?);
    try table.run(.{ .activation_cleared = .{ .unit = 3 } });
    try testing.expectEqual(null, table.unit(3).activated_in);
    try table.run(.{ .player_passed = .{ .player = 0 } });
    try testing.expect(table.view.players[0].passed);
    try testing.expectEqual(.movement, table.unit(1).activated_in.?);
    try testing.expectEqual(null, table.unit(3).activated_in);
    try table.run(.{ .decision_pushed = .{ .activation = .{ .player = 1 } } });
    try testing.expectEqual(null, table.view.active_player);
    try table.refuses(error.UnitNotFound, .{ .unit_activated = .{ .unit = 9 } });
    try table.refuses(error.PlayerOutOfRange, .{ .player_passed = .{ .player = 2 } });
}

test "moves change positions and only the Leading Model's move ends Stationary" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .status_changed = .{ .unit = 1, .status = .stationary, .on = true } });
    const to: @import("geometry.zig").Point = .{ .x = 500, .y = 600 };
    try table.run(.{ .model_moved = .{ .unit = 1, .model = 1, .to = to } });
    try testing.expectEqual(to, table.unit(1).models[1].position);
    try testing.expectEqual(model.position, table.unit(1).models[0].position);
    try testing.expect(table.unit(1).statuses.stationary);
    const path = &[_]@TypeOf(to){ .{ .x = 1, .y = 1 }, to };
    try table.run(.{ .leading_model_moved = .{ .unit = 1, .model = 0, .path = path } });
    try testing.expectEqual(to, table.unit(1).models[0].position);
    try testing.expect(!table.unit(1).statuses.stationary);
    // The view the arena started from is untouched.
    try testing.expectEqual(model.position, start.units[0].models[0].position);

    const none: Event = .{ .leading_model_moved = .{ .unit = 1, .model = 0, .path = &.{} } };
    try table.refuses(error.PathEmpty, none);
    const beyond: Event = .{ .model_moved = .{ .unit = 1, .model = 2, .to = to } };
    try table.refuses(error.ModelOutOfRange, beyond);
}

test "moves write the facing, and a move sent without one faces 0" {
    var table: Table = .init();
    defer table.deinit();
    const to: @import("geometry.zig").Point = .{ .x = 500, .y = 600 };
    try table.run(.{ .model_moved = .{ .unit = 1, .model = 1, .to = to, .facing = 9 } });
    try testing.expectEqual(9, table.unit(1).models[1].facing);
    const path = &[_]@TypeOf(to){to};
    const led: @TypeOf(@as(Event, undefined).leading_model_moved) = .{
        .unit = 1,
        .model = 0,
        .path = path,
        .facing = 40,
    };
    try table.run(.{ .leading_model_moved = led });
    try testing.expectEqual(40, table.unit(1).models[0].facing);
    const sent = "{\"unit\":1,\"model\":0,\"to\":{\"x\":5,\"y\":6}}";
    const old = try std.json.parseFromSliceLeaky(
        @TypeOf(@as(Event, undefined).model_moved),
        table.arena.allocator(),
        sent,
        .{},
    );
    try testing.expectEqual(0, old.facing);
    try table.run(.{ .model_moved = old });
    try testing.expectEqual(0, table.unit(1).models[0].facing);
}

test "Models of a bad Base shape are refused" {
    var table: Table = .init();
    defer table.deinit();
    var unit = start.units[0];
    const bad = [_]@import("geometry.zig").Base{
        .{ .oval = .{ .radius = 40, .half_spine = 0 } },
        .{ .cross = .{ .radius = 4, .half_spine = 0 } },
        .{ .cross = .{ .radius = 4, .half_spine = 300 } },
        .{ .oval = .{ .radius = 200, .half_spine = 200 } },
    };
    for (bad) |base| {
        var shaped = model;
        shaped.base = base;
        unit.models = &.{shaped};
        try table.refuses(error.InvalidBase, .{ .unit_deployed = unit });
    }
    var oval = model;
    oval.base = .{ .oval = .{ .radius = 40, .half_spine = 100 } };
    unit.models = &.{ oval, model };
    try table.refuses(error.InvalidBase, .{ .unit_deployed = unit });
    unit.models = &.{ oval, oval };
    try table.run(.{ .unit_deployed = unit });
}

test "model_removed takes the Model, and the last one destroys the Unit" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .model_removed = .{ .unit = 1, .model = 0 } });
    try testing.expectEqual(1, table.unit(1).models.len);
    try testing.expect(!table.unit(1).destroyed);
    try table.run(.{ .model_removed = .{ .unit = 1, .model = 0 } });
    try testing.expect(table.unit(1).destroyed);
    const again: Event = .{ .model_removed = .{ .unit = 1, .model = 0 } };
    try table.refuses(error.ModelOutOfRange, again);
}

test "a Specialist upgrade is lost with the Model that carries it" {
    var table: Table = .init();
    defer table.deinit();
    var marines = start.units[0];
    marines.models = &.{ model, model, model, model };
    marines.upgrades = &.{ .agg_12, .bayonet, .rocket_launcher };
    try table.run(.{ .unit_deployed = marines });
    // Neither carrier: both stay, on the last two Models.
    try table.run(.{ .model_removed = .{ .unit = 1, .model = 0 } });
    try testing.expectEqualSlices(UpgradeId, marines.upgrades, table.unit(1).upgrades);
    // The Rocket Launcher's carrier, one before the AGG-12's.
    try table.run(.{ .model_removed = .{ .unit = 1, .model = 1 } });
    const left: []const UpgradeId = &.{ .agg_12, .bayonet };
    try testing.expectEqualSlices(UpgradeId, left, table.unit(1).upgrades);
}

test "unit_deployed upserts in id order and counts down hidden Reserves" {
    var table: Table = .init();
    defer table.deinit();
    var replaced = start.units[0];
    replaced.damage = 4;
    try table.run(.{ .unit_deployed = replaced });
    try testing.expectEqual(2, table.view.units.len);
    try testing.expectEqual(4, table.unit(1).damage);

    table.view.players[1].reserves_hidden = 1;
    var unseen = start.units[1];
    unseen.id = 2;
    try table.run(.{ .unit_deployed = unseen });
    try testing.expectEqual(3, table.view.units.len);
    try testing.expectEqual(2, table.view.units[1].id);
    try testing.expectEqual(0, table.view.players[1].reserves_hidden.?);

    unseen.owner = 2;
    try table.refuses(error.PlayerOutOfRange, .{ .unit_deployed = unseen });
}

test "damage, Supply, coherency, Disengage and Reserves" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .damage_added = .{ .unit = 1, .amount = 3, .non_lethal = false } });
    try table.run(.{ .damage_removed = .{ .unit = 1, .amount = 1 } });
    try testing.expectEqual(2, table.unit(1).damage);
    try table.run(.{ .damage_removed = .{ .unit = 1, .amount = 9 } });
    try testing.expectEqual(0, table.unit(1).damage);
    try table.run(.{ .supply_reduced = .{ .unit = 1, .owner = 0, .amount = 2 } });
    try testing.expectEqual(2, table.view.players[0].supply_lost_round);
    try table.run(.{ .coherency_set = .{ .unit = 1, .in_coherency = false } });
    try testing.expect(!table.unit(1).in_coherency);
    try table.run(.{ .disengaged = .{ .unit = 1, .penalty = true } });
    try testing.expect(table.unit(1).disengage_penalty);
    try table.run(.{ .unit_returned_to_reserves = .{ .unit = 1 } });
    try testing.expect(!table.unit(1).deployed);
}

test "effect_added replaces the same source, up to effects_per_unit_max sources" {
    var table: Table = .init();
    defer table.deinit();
    var added: Effect = .{ .source = .stimpack, .kind = .{ .ability_defined = .{ 1, 0 } } };
    try table.run(.{ .effect_added = .{ .unit = 1, .effect = added } });
    added.kind = .{ .ability_defined = .{ 2, 0 } };
    try table.run(.{ .effect_added = .{ .unit = 1, .effect = added } });
    try testing.expectEqual(1, table.unit(1).effects.len);
    try testing.expectEqual(2, table.unit(1).effects[0].kind.ability_defined[0]);
    try table.run(.{ .effect_removed = .{ .unit = 1, .source = .stimpack } });
    try testing.expectEqual(0, table.unit(1).effects.len);

    for (0..effects_per_unit_max) |index| {
        added.source = @fromBackingInt(@intCast(index));
        try table.run(.{ .effect_added = .{ .unit = 1, .effect = added } });
    }
    added.source = @fromBackingInt(effects_per_unit_max);
    try table.refuses(error.EffectsFull, .{ .effect_added = .{ .unit = 1, .effect = added } });
}

test "ability_used records once per Round, once per Game and the Reaction" {
    var table: Table = .init();
    defer table.deinit();
    var used: Event.AbilityUsed = .{
        .owner = .{ .unit = 1 },
        .player = 0,
        .ability = .stimpack,
        .unit = 1,
        .targets = &.{},
    };
    try table.run(.{ .ability_used = used });
    try table.run(.{ .ability_used = used });
    try testing.expectEqual(1, table.unit(1).used_round.len);
    try testing.expect(!table.view.players[0].reaction_used);

    used.ability = .concussive_shells;
    try table.run(.{ .ability_used = used });
    try testing.expect(table.view.players[0].reaction_used);

    // Terran Tenacity: "Once per Game", printed on the Faction Card.
    used.owner = .{ .card = 0 };
    used.ability = .terran_tenacity;
    try table.run(.{ .ability_used = used });
    try testing.expect(table.view.players[0].cards[0].used_game);
    used.owner = .{ .unit = 1 };
    try table.run(.{ .ability_used = used });
    try testing.expectEqualSlices(
        @TypeOf(used.ability),
        &.{.terran_tenacity},
        table.unit(1).used_game,
    );

    used.owner = .{ .card = 2 };
    try table.refuses(error.CardOutOfRange, .{ .ability_used = used });

    // An unknown acting Unit leaves the card as it was.
    table.view.players[0].cards = &.{.{ .card = .{ .faction = .terran_armed_forces } }};
    used.owner = .{ .card = 0 };
    used.unit = 99;
    try table.refuses(error.UnitNotFound, .{ .ability_used = used });
}

test "cards are exhausted; Victory Points and the first player are recorded" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .card_exhausted = .{ .player = 0, .card = 1 } });
    try testing.expect(table.view.players[0].cards[1].exhausted);
    try testing.expect(!table.view.players[0].cards[0].exhausted);
    const beyond: Event = .{ .card_exhausted = .{ .player = 1, .card = 0 } };
    try table.refuses(error.CardOutOfRange, beyond);

    const held: Event.VictoryPointsScored = .{ .player = 1, .amount = 2, .supply = false };
    try table.run(.{ .victory_points_scored = held });
    try table.run(.{ .victory_points_scored = .{ .player = 1, .amount = 3, .supply = true } });
    try testing.expectEqual(5, table.view.players[1].victory_points);
    try testing.expectEqual(3, table.view.players[1].victory_points_supply);
    // The log keeps each award with the Round it was scored in (#58).
    const log = table.view.players[1].score_log;
    try testing.expectEqual(2, log.len);
    try testing.expectEqual(table.view.round, log[1].round);
    try testing.expect(log[1].supply and !log[0].supply);
    try testing.expectEqual(null, log[0].marker);
    // A later Round files under its own number, and each source keeps its own entry.
    try table.run(.{ .round_started = .{ .round = 2 } });
    try table.run(.{ .victory_points_scored = .{ .player = 1, .amount = 1, .supply = false } });
    try table.run(.{ .victory_points_scored = .{ .player = 1, .amount = 4, .supply = true } });
    const later = table.view.players[1].score_log;
    try testing.expectEqual(4, later.len);
    try testing.expectEqual(2, later[2].round);
    try testing.expect(later[0].round != later[2].round);
    try testing.expect(!later[2].supply and later[3].supply);
    try testing.expectEqual(10, table.view.players[1].victory_points);

    try table.run(.{ .first_player_set = .{ .player = 1, .locked = true } });
    try testing.expectEqual(1, table.view.first_player);
    try testing.expect(table.view.first_player_locked);
}

test "draft events set the stage, colours, Mission and Deployment" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .stage_changed = .draft });
    try testing.expectEqual(.draft, table.view.stage);
    try table.run(.{ .colour_set = .{ .player = 1, .colour = .red } });
    try testing.expectEqual(.red, table.view.players[1].colour.?);
    try table.run(.{ .mission_set = .supply_drop });
    try testing.expectEqual(.supply_drop, table.view.mission.?);
    try table.run(.{ .deployment_set = .typhoon });
    // Typhoon prints Marker 3 at (48", 30"); Supply Drop starts Markers Deactivated.
    try testing.expectEqual(4800, table.view.markers[2].position.x);
    try testing.expectEqual(3000, table.view.markers[2].position.y);
    try testing.expect(!table.view.markers[2].activated);
}

test "terrain and tokens come off the battlefield" {
    var table: Table = .init();
    defer table.deinit();
    try testing.expectEqual(0b11, table.view.present());
    try table.run(.{ .terrain_removed = .{ .terrain = 0 } });
    try table.run(.{ .terrain_removed = .{ .terrain = 0 } });
    try testing.expectEqual(0b10, table.view.present());
    try testing.expectEqual(1, table.view.removed_terrain.len);
    try table.refuses(error.TerrainOutOfRange, .{ .terrain_removed = .{ .terrain = 2 } });

    var token: Token = .{
        .id = 0,
        .kind = .faction_indicator,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = .{ .x = 1, .y = 1 }, .radius = 63 },
    };
    for (0..tokens_max) |index| {
        token.id = @intCast(index);
        try table.run(.{ .token_added = token });
    }
    try table.refuses(error.TokensFull, .{ .token_added = token });
    try table.run(.{ .token_removed = .{ .id = 5 } });
    try testing.expectEqual(tokens_max - 1, table.view.tokens.len);
    try table.refuses(error.TokenNotFound, .{ .token_removed = .{ .id = 5 } });
}

test "marker_changed refuses markers and controllers that do not exist" {
    var table: Table = .init();
    defer table.deinit();
    const sixth: Event = .{ .marker_changed = .{ .marker = 5, .value = .{} } };
    try table.refuses(error.MarkerOutOfRange, sixth);
    const stranger: Event = .{ .marker_changed = .{ .marker = 0, .value = .{ .controller = 2 } } };
    try table.refuses(error.PlayerOutOfRange, stranger);
}

test "round_cleaned_up keeps stay_in_play effects, tokens and Damage" {
    var table: Table = .init();
    defer table.deinit();
    const kind: Effect.Kind = .{ .ability_defined = .{ 0, 0 } };
    const brief: Effect = .{ .source = .stimpack, .kind = kind };
    const lasting: Effect = .{ .source = .burrow, .kind = kind, .expires = .stay_in_play };
    try table.run(.{ .effect_added = .{ .unit = 1, .effect = brief } });
    try table.run(.{ .effect_added = .{ .unit = 1, .effect = lasting } });
    var token: Token = .{
        .id = 1,
        .kind = .faction_indicator,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = .{ .x = 1, .y = 1 }, .radius = 63 },
    };
    try table.run(.{ .token_added = token });
    token.id = 2;
    token.stay_in_play = true;
    try table.run(.{ .token_added = token });
    try table.run(.{ .damage_added = .{ .unit = 1, .amount = 3, .non_lethal = false } });
    try table.run(.{ .activation_marked = .{ .unit = 1, .phase = .combat } });
    try table.run(.{ .disengaged = .{ .unit = 1, .penalty = true } });
    try table.run(.{ .card_exhausted = .{ .player = 0, .card = 1 } });
    try table.run(.{ .supply_reduced = .{ .unit = 1, .owner = 0, .amount = 1 } });
    table.view.players[0].cards = &.{.{
        .card = .{ .tactical = .barracks },
        .exhausted = true,
        .used_game = true,
    }};

    try table.run(.round_cleaned_up);
    const unit = table.unit(1);
    try testing.expectEqual(1, unit.effects.len);
    try testing.expectEqual(.burrow, unit.effects[0].source);
    try testing.expectEqual(3, unit.damage);
    try testing.expectEqual(null, unit.activated_in);
    try testing.expect(!unit.disengage_penalty);
    try testing.expectEqual(1, table.view.tokens.len);
    try testing.expectEqual(2, table.view.tokens[0].id);
    try testing.expect(!table.view.players[0].cards[0].exhausted);
    try testing.expect(table.view.players[0].cards[0].used_game);
    try testing.expectEqual(0, table.view.players[0].supply_lost_round);
}

test "phase_cleaned_up drops the Phase's effects and flags" {
    var table: Table = .init();
    defer table.deinit();
    const kind: Effect.Kind = .{ .ability_defined = .{ 0, 0 } };
    const phase_long: Effect = .{ .source = .stimpack, .kind = kind, .expires = .end_of_phase };
    const round_long: Effect = .{ .source = .burrow, .kind = kind };
    try table.run(.{ .effect_added = .{ .unit = 1, .effect = phase_long } });
    try table.run(.{ .effect_added = .{ .unit = 1, .effect = round_long } });
    try table.run(.{ .player_passed = .{ .player = 0 } });
    try table.run(.{ .first_player_set = .{ .player = 1, .locked = true } });
    table.view.players[1].reaction_used = true;
    try table.run(.phase_cleaned_up);
    try testing.expectEqual(1, table.unit(1).effects.len);
    try testing.expectEqual(.burrow, table.unit(1).effects[0].source);
    try testing.expect(!table.view.players[0].passed);
    try testing.expect(!table.view.players[1].reaction_used);
    try testing.expect(!table.view.first_player_locked);
}

test "game_ended records the result; log events change nothing" {
    var table: Table = .init();
    defer table.deinit();
    const before = try json(table.arena.allocator(), table.view);
    try table.run(.{ .dice_rolled = .{ .results = &.{ 1, 6 } } });
    try table.run(.{ .charge_failed = .{ .unit = 1 } });
    try table.run(.{ .wound_applied = .{ .unit = 1, .model = 0, .damage = 1 } });
    try testing.expectEqualStrings(before, try json(table.arena.allocator(), table.view));

    try table.run(.{ .game_ended = .{ .winner = 1, .reason = .concede } });
    try testing.expectEqual(.ended, table.view.stage);
    try testing.expectEqual(1, table.view.result.?.winner.?);
    const stranger: Event = .{ .game_ended = .{ .winner = 2, .reason = .concede } };
    try table.refuses(error.PlayerOutOfRange, stranger);
}

test "decision_pushed refuses players, Units and Models the view does not have" {
    var table: Table = .init();
    defer table.deinit();
    const Refused = struct { anyerror, Decision };
    const cases = [_]Refused{
        .{ error.PlayerOutOfRange, .{ .activation = .{ .player = 2 } } },
        .{ error.UnitNotFound, .{ .reaction_window = .{
            .player = 0,
            .trigger = .{ .hidden_lost = .{ .unit = 9 } },
        } } },
        .{ error.UnitNotFound, .{ .reaction_window = .{
            .player = 0,
            .trigger = .{ .charge_declared = .{ .unit = 1, .targets = &.{ 3, 9 } } },
        } } },
        .{ error.UnitNotFound, .{ .unit_turn = .{
            .player = 0,
            .unit = 9,
            .stage = .before_action,
        } } },
        .{ error.UnitNotFound, .{ .charge_move = .{ .player = 0, .unit = 9, .distance = 1 } } },
        .{ error.UnitNotFound, .{ .casualties = .{
            .player = 0,
            .unit = 9,
            .removable_max = 1,
            .default = &.{},
            .eligible = 0,
        } } },
        .{ error.ModelOutOfRange, .{ .casualties = .{
            .player = 0,
            .unit = 1,
            .removable_max = 1,
            .default = &.{2},
            .eligible = 0,
        } } },
        .{ error.UnitNotFound, .{ .ability_input = .{
            .player = 0,
            .owner = .{ .unit = 9 },
            .ability = .stimpack,
            .kind = .generic,
        } } },
        .{ error.CardOutOfRange, .{ .ability_input = .{
            .player = 1,
            .owner = .{ .card = 0 },
            .ability = .stimpack,
            .kind = .generic,
        } } },
    };
    for (cases) |case| try table.refuses(case[0], .{ .decision_pushed = case[1] });
}

test "unit_deployed refuses Models the geometry cannot take" {
    var table: Table = .init();
    defer table.deinit();
    var unit = start.units[0];
    const too_many: [limits.unit_model_count_max + 1]Model = @splat(model);
    unit.models = &too_many;
    try table.refuses(error.TooManyModels, .{ .unit_deployed = unit });

    var outside = model;
    outside.position.x = start.map.width + 1;
    unit.models = &.{ model, outside };
    try table.refuses(error.OutsideBattlefield, .{ .unit_deployed = unit });

    var flat = model;
    flat.base.circle.radius = 0;
    unit.models = &.{flat};
    try table.refuses(error.InvalidBase, .{ .unit_deployed = unit });

    var other = model;
    other.base.circle.radius += 1;
    unit.models = &.{ model, other };
    try table.refuses(error.InvalidBase, .{ .unit_deployed = unit });
}

test "markers and tokens stay on the battlefield, and token ids are unique" {
    var table: Table = .init();
    defer table.deinit();
    const off: @import("geometry.zig").Point = .{ .x = -1, .y = 0 };
    const marker: Event = .{ .marker_changed = .{ .marker = 0, .value = .{ .position = off } } };
    try table.refuses(error.OutsideBattlefield, marker);

    var token: Token = .{
        .id = 1,
        .kind = .faction_indicator,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = off, .radius = 63 },
    };
    try table.refuses(error.OutsideBattlefield, .{ .token_added = token });
    token.circle = .{ .centre = .{ .x = 1, .y = 1 }, .radius = 0 };
    try table.refuses(error.InvalidToken, .{ .token_added = token });
    token.circle.radius = limits.distance_query_max + 1;
    try table.refuses(error.InvalidToken, .{ .token_added = token });
    token.circle.radius = 63;
    try table.run(.{ .token_added = token });
    try table.refuses(error.DuplicateToken, .{ .token_added = token });
}

test "a Leading Model's move that runs out of memory leaves the view unchanged" {
    var table: Table = .init();
    defer table.deinit();
    const arena = table.arena.allocator();
    table.view.units = try arena.dupe(Unit, table.view.units);
    try table.run(.{ .status_changed = .{ .unit = 1, .status = .stationary, .on = true } });
    const before = try json(arena, table.view);
    const moved: Event = .{ .leading_model_moved = .{
        .unit = 1,
        .model = 0,
        .path = &.{.{ .x = 7, .y = 7 }},
    } };
    // Fails each allocation in turn, until the event goes through.
    for (0..8) |fail_index| {
        var failing: testing.FailingAllocator = .init(arena, .{ .fail_index = fail_index });
        apply(failing.allocator(), &table.view, moved) catch {
            try testing.expectEqualStrings(before, try json(arena, table.view));
            continue;
        };
        return;
    }
    return error.NeverApplied;
}

test "card_readied readies one Exhausted card" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .card_exhausted = .{ .player = 0, .card = 0 } });
    try table.run(.{ .card_exhausted = .{ .player = 0, .card = 1 } });
    try table.run(.{ .card_readied = .{ .player = 0, .card = 1 } });
    try testing.expect(table.view.players[0].cards[0].exhausted);
    try testing.expect(!table.view.players[0].cards[1].exhausted);
    try table.refuses(error.CardOutOfRange, .{ .card_readied = .{ .player = 1, .card = 0 } });
}

test "token_moved moves the one token, on the battlefield" {
    var table: Table = .init();
    defer table.deinit();
    var circle: Circle = .{ .centre = .{ .x = 100, .y = 100 }, .radius = 50 };
    try table.run(.{ .token_added = .{
        .id = 7,
        .kind = .force_field,
        .owner = 0,
        .from_unit = 1,
        .circle = circle,
    } });
    circle.centre = .{ .x = 300, .y = 200 };
    try table.run(.{ .token_moved = .{ .id = 7, .circle = circle } });
    try testing.expectEqual(300, table.view.tokens[0].circle.centre.x);
    try testing.expectEqual(.force_field, table.view.tokens[0].kind);
    try table.refuses(error.TokenNotFound, .{ .token_moved = .{ .id = 8, .circle = circle } });
    circle.centre.x = 5000;
    try table.refuses(error.OutsideBattlefield, .{ .token_moved = .{ .id = 7, .circle = circle } });
    circle = .{ .centre = .{ .x = 100, .y = 100 }, .radius = 0 };
    try table.refuses(error.InvalidToken, .{ .token_moved = .{ .id = 7, .circle = circle } });
}

test "model_returned adds one Model to its Unit" {
    var table: Table = .init();
    defer table.deinit();
    var returned = model;
    returned.position = .{ .x = 200, .y = 100 };
    try table.run(.{ .model_returned = .{ .unit = 1, .model = returned } });
    try testing.expectEqual(3, table.unit(1).models.len);
    try testing.expectEqual(200, table.unit(1).models[2].position.x);
    try testing.expectEqual(1, table.unit(3).models.len);
    returned.base = .{ .circle = .{ .radius = 63 } };
    const other_base: Event = .{ .model_returned = .{ .unit = 1, .model = returned } };
    try table.refuses(error.InvalidBase, other_base);
    try table.run(.{ .model_removed = .{ .unit = 3, .model = 0 } });
    const destroyed: Event = .{ .model_returned = .{ .unit = 3, .model = model } };
    try table.refuses(error.UnitDestroyed, destroyed);
}

test "model_returned leaves a Specialist's weapon with its Model" {
    var table: Table = .init();
    defer table.deinit();
    var carrier = table.unit(1);
    carrier.upgrades = &.{.agg_12};
    try table.run(.{ .unit_deployed = carrier });
    var returned = model;
    returned.position = .{ .x = 200, .y = 100 };
    try table.run(.{ .model_returned = .{ .unit = 1, .model = returned } });
    // The last Model carries it (R-045), so the returned one goes before the carrier.
    try testing.expectEqual(200, table.unit(1).models[1].position.x);
    try testing.expectEqual(100, table.unit(1).models[2].position.x);
}

test "unit_removed takes the Unit out of play and scores nothing" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .next_activation_set = .{ .unit = 1 } });
    try table.run(.{ .marker_carried = .{ .unit = 1, .marker = 2 } });
    try table.run(.{ .unit_removed = .{ .unit = 1 } });
    try testing.expectEqual(null, table.view.findUnit(1));
    try testing.expectEqual(1, table.view.units.len);
    try testing.expectEqual(null, table.view.next_activation);
    try testing.expect(table.view.markers[2].on_battlefield);
    try testing.expectEqual(100, table.view.markers[2].position.x);
    try testing.expectEqual(0, table.view.players[1].victory_points);
    try testing.expectEqual(0, table.view.players[0].supply_lost_round);
    try table.refuses(error.UnitNotFound, .{ .unit_removed = .{ .unit = 1 } });
}

test "the id of a Unit that left play is never taken by a new one" {
    var table: Table = .init();
    defer table.deinit();
    var summoned = table.unit(3);
    summoned.summoned_by = 3;
    summoned.id = 4;
    try table.run(.{ .unit_deployed = summoned });
    try testing.expectEqual(5, table.view.unit_id_next);
    try table.run(.{ .unit_removed = .{ .unit = 4 } });
    try testing.expectEqual(5, table.view.unit_id_next);
    try table.refuses(error.UnitIdReused, .{ .unit_deployed = summoned });
    summoned.id = 5;
    try table.run(.{ .unit_deployed = summoned });
    // Removing a lower id never takes the floor down.
    try table.run(.{ .unit_removed = .{ .unit = 1 } });
    try testing.expectEqual(6, table.view.unit_id_next);
}

test "model_returned needs a Unit on the battlefield with room on its card" {
    var table: Table = .init();
    defer table.deinit();
    const returned: Event = .{ .model_returned = .{ .unit = 1, .model = model } };
    // The Marine card's largest Composition Option is 9 Models.
    for (2..9) |_| try table.run(returned);
    try table.refuses(error.TooManyModels, returned);
    try table.run(.{ .unit_returned_to_reserves = .{ .unit = 1 } });
    try table.refuses(error.UnitNotOnBattlefield, returned);
}

test "returning a carrier to Reserves with a missing marker changes nothing" {
    var table: Table = .init();
    defer table.deinit();
    var carrier = start.units[0];
    carrier.carrying_marker = 200;
    table.view.units = &.{carrier};
    try table.refuses(error.MarkerOutOfRange, .{ .unit_returned_to_reserves = .{ .unit = 1 } });
    try testing.expect(table.unit(1).deployed);
}

test "model_moved keeps the Model on the battlefield" {
    var table: Table = .init();
    defer table.deinit();
    const off: @import("geometry.zig").Point = .{ .x = -5, .y = 100 };
    const moved: Event = .{ .model_moved = .{ .unit = 1, .model = 0, .to = off } };
    try table.refuses(error.OutsideBattlefield, moved);
}

test "next_activation_set names a Unit in play, or none" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .next_activation_set = .{ .unit = 3 } });
    try testing.expectEqual(3, table.view.next_activation);
    try table.run(.{ .next_activation_set = .{ .unit = null } });
    try testing.expectEqual(null, table.view.next_activation);
    try table.refuses(error.UnitNotFound, .{ .next_activation_set = .{ .unit = 9 } });
}

test "activations_owed_set counts for a player in the game" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .activations_owed_set = .{ .player = 1, .count = 2 } });
    try testing.expectEqual(2, table.view.activations_owed[1]);
    try table.refuses(error.PlayerOutOfRange, .{ .activations_owed_set = .{
        .player = 2,
        .count = 1,
    } });
}

test "weapons_fired_cut keeps the first weapons fired, never more than there are" {
    var table: Table = .init();
    defer table.deinit();
    try table.refuses(error.UnknownWeapon, .{ .weapons_fired_cut = .{ .unit = 3, .count = 1 } });
    try table.run(.{ .weapons_fired_cut = .{ .unit = 3, .count = 0 } });
    try testing.expectEqual(0, table.view.findUnit(3).?.weapons_fired.len);
}

test "edge_denied lasts to the end of the Round" {
    var table: Table = .init();
    defer table.deinit();
    const denied: Event = .{ .edge_denied = .{ .player = 1, .side = .left, .from = 0, .to = 900 } };
    try table.run(denied);
    try testing.expectEqual(1, table.view.players[1].edges_denied.len);
    try testing.expectEqual(900, table.view.players[1].edges_denied[0].to);
    try testing.expectEqual(0, table.view.players[0].edges_denied.len);
    // The left side is as long as the battlefield is high.
    try table.refuses(error.InvalidEdge, .{
        .edge_denied = .{ .player = 1, .side = .left, .from = 0, .to = 3001 },
    });
    try table.refuses(error.InvalidEdge, .{
        .edge_denied = .{ .player = 1, .side = .top, .from = 900, .to = 900 },
    });
    for (1..edges_denied_max) |_| try table.run(denied);
    try table.refuses(error.EdgesFull, denied);
    try table.run(.round_cleaned_up);
    try testing.expectEqual(0, table.view.players[1].edges_denied.len);
}

test "unit_deployed records the Round; a new id is an insert, unit_revealed records none" {
    var table: Table = .init();
    defer table.deinit();
    try table.run(.{ .phase_started = .{ .round = 3, .phase = .movement } });
    var summoned = table.unit(3);
    summoned.id = 4;
    summoned.summoned_by = 3;
    try table.run(.{ .unit_deployed = summoned });
    try testing.expectEqual(3, table.unit(4).deployed_round);
    try testing.expectEqual(3, table.unit(4).summoned_by);
    try testing.expectEqual(4, table.view.units[2].id);
    var revealed = table.unit(1);
    revealed.id = 2;
    revealed.deployed = false;
    revealed.models = &.{};
    try table.run(.{ .unit_revealed = revealed });
    try testing.expectEqual(0, table.unit(2).deployed_round);
}

test "Effects until an action or the end of the game outlast the Phase and the Round" {
    var table: Table = .init();
    defer table.deinit();
    const kind: Effect.Kind = .{ .status_grant = .hidden };
    const cases = [_]struct { AbilityId, Effect.Expiry }{
        .{ .burrow, .until_action },
        .{ .stimpack, .end_of_game },
        .{ .medpack, .end_of_attack },
    };
    for (cases) |case| {
        const held: Effect = .{ .source = case[0], .kind = kind, .expires = case[1] };
        try table.run(.{ .effect_added = .{ .unit = 1, .effect = held } });
    }
    try table.run(.phase_cleaned_up);
    try testing.expectEqual(2, table.unit(1).effects.len);
    try table.run(.round_cleaned_up);
    try testing.expectEqual(2, table.unit(1).effects.len);
}
