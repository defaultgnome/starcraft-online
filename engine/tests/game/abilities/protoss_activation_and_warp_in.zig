//! Game tests: the abilities of `abilities/protoss/activation_and_warp_in.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

const khalai: engine.CardState = .{ .card = .{ .faction = .khalai } };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), &.{});
    try s.place(id, positions);
    return id;
}

fn deal(s: *GameScenario, player: engine.PlayerId, cards: []const engine.CardState) !void {
    s.state.public.players[player].cards =
        try s.arena.allocator().dupe(engine.CardState, cards);
}

fn turn(s: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = player } });
}

/// `unit` uses the ability of the player's first card on `targets`.
fn fromCard(
    s: *GameScenario,
    unit: engine.UnitId,
    ability: data.AbilityId,
    targets: []const engine.UnitId,
) !engine.StepResult {
    const named = try s.arena.allocator().alloc(engine.Target, targets.len);
    for (named, targets) |*target, id| target.* = .{ .unit = id };
    return s.command(s.state.public.decisionTop().?.player(), .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = 0 },
        .ability = ability,
        .targets = named,
        .payment = &.{},
    } });
}

fn hold(s: *GameScenario, player: engine.PlayerId, unit: engine.UnitId) !engine.StepResult {
    return s.command(player, .{ .hold = .{ .unit = unit } });
}

const Khala = struct {
    first: engine.UnitId,
    second: engine.UnitId,
    third: engine.UnitId,
    enemy: engine.UnitId,
};

/// Movement Phase, player 0 to activate: three Zealots of its own and an enemy Marine, all
/// still to activate. Player 0 holds Khalai.
fn khalaReady(s: *GameScenario) !Khala {
    const units: Khala = .{
        .first = try put(s, 0, .zealot, &.{at(1000, 1000)}),
        .second = try put(s, 0, .zealot, &.{at(1500, 1000)}),
        .third = try put(s, 0, .zealot, &.{at(2000, 1000)}),
        .enemy = try put(s, 1, .marine, &.{at(4000, 3000)}),
    };
    try deal(s, 0, &.{khalai});
    try turn(s, .movement, 0);
    return units;
}

test "Bound by the Khala: the named Unit activates right after the active one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try khalaReady(&s);
    try expect((try fromCard(&s, units.first, .bound_by_the_khala, &.{units.third})) == .accepted);
    try expect((try hold(&s, 0, units.first)) == .accepted);
    try expectEqual(0, s.state.public.decisionTop().?.activation.player);
    try expectEqual(.not_eligible_now, (try hold(&s, 0, units.second)).rejected);
    try expect((try hold(&s, 0, units.third)) == .accepted);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "R-115 Bound by the Khala: only another Friendly Unit that may still activate" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try khalaReady(&s);
    try s.apply(.{ .activation_marked = .{ .unit = units.second, .phase = .movement } });
    const refused = [_]engine.UnitId{ units.first, units.second, units.enemy };
    for (refused) |target| {
        const used = try fromCard(&s, units.first, .bound_by_the_khala, &.{target});
        try expectEqual(.target_illegal, used.rejected);
    }
    const none = try fromCard(&s, units.first, .bound_by_the_khala, &.{});
    try expectEqual(.target_illegal, none.rejected);
}

fn listed(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !bool {
    const options = try engine.query.usableAbilities(s.arena.allocator(), &s.state.public, unit);
    for (options) |option| {
        if (option.ability == ability) return true;
    }
    return false;
}

/// Movement Phase, player 0 to activate a Zealot; its only other Unit waits in Reserves, hidden
/// under Closed Lists. Player 0 holds Khalai.
fn khalaReserves(s: *GameScenario, roster: engine.GameView.Roster) ![2]engine.UnitId {
    s.state.public.roster = roster;
    const zealot = try put(s, 0, .zealot, &.{at(1000, 1000)});
    const models: u8 = if (roster == .closed) 0 else 1;
    const waiting = try s.unit(0, .zealot, models, &.{});
    _ = try put(s, 1, .marine, &.{at(4000, 3000)});
    try deal(s, 0, &.{khalai});
    try turn(s, .movement, 0);
    return .{ zealot, waiting };
}

test "R-170 Bound by the Khala: an own Unit in Reserves may be named, under either list" {
    for ([_]engine.GameView.Roster{ .open, .closed }) |roster| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const units = try khalaReserves(&s, roster);
        try expect(try listed(&s, units[0], .bound_by_the_khala));
        try expect((try fromCard(&s, units[0], .bound_by_the_khala, &.{units[1]})) == .accepted);
        try expectEqual(units[1], s.state.public.next_activation.?);
        if (roster == .closed) try expect(s.state.public.findUnit(units[1]).?.revealed);
    }
}

/// Faction Indicators have no size in the data yet (D13).
const indicator_radius = 50;

const Will = struct {
    tassadar: engine.UnitId,
    zealots: [2]engine.UnitId,
    marked: [2]engine.UnitId,
    unmarked: engine.UnitId,
};

/// Movement Phase, player 0 to activate: Tassadar, two Zealots, and three enemy Marines.
/// Player 0 holds a card to pay with.
fn willReady(s: *GameScenario) !Will {
    const units: Will = .{
        .tassadar = try put(s, 0, .tassadar, &.{at(1000, 1000)}),
        .zealots = .{
            try put(s, 0, .zealot, &.{at(1000, 2000)}),
            try put(s, 0, .zealot, &.{at(1000, 3000)}),
        },
        .marked = .{
            try put(s, 1, .marine, &.{at(4000, 1000)}),
            try put(s, 1, .marine, &.{at(4000, 2000)}),
        },
        .unmarked = try put(s, 1, .marine, &.{at(4000, 3000)}),
    };
    try deal(s, 0, &.{khalai});
    try turn(s, .movement, 0);
    return units;
}

fn will(s: *GameScenario, units: Will, targets: []const engine.UnitId) !engine.StepResult {
    const named = try s.arena.allocator().alloc(engine.Target, targets.len);
    for (named, targets) |*target, id| target.* = .{ .unit = id };
    return s.command(0, .{ .use_ability = .{
        .unit = units.tassadar,
        .owner = .{ .unit = units.tassadar },
        .ability = .executors_will,
        .targets = named,
        .payment = &.{0},
    } });
}

/// Executor's Will on the marked Marines, then on to the Assault Phase, player 1 to activate.
fn willUsed(s: *GameScenario) !Will {
    const units = try willReady(s);
    try expect((try will(s, units, &units.marked)) == .accepted);
    try expect((try hold(s, 0, units.tassadar)) == .accepted);
    try turn(s, .assault, 1);
    return units;
}

fn activePlayer(s: *GameScenario) engine.PlayerId {
    return s.state.public.decisionTop().?.activation.player;
}

test "R-169 Executor's Will: a Faction Indicator in Base contact with each of two Enemy Units" {
    engine.abilities.sizeTokensForTest(indicator_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try willReady(&s);
    try expect((try will(&s, units, &units.marked)) == .accepted);
    const placed = s.state.public.tokens;
    try expectEqual(2, placed.len);
    for (placed, units.marked) |token, marine| {
        try expectEqual(.faction_indicator, token.kind);
        try expectEqual(0, token.owner);
        const model = s.state.public.findUnit(marine).?.models[0];
        const circle: engine.geometry.Circle = .{
            .centre = model.position,
            .radius = model.base.circle.radius,
        };
        try expect(engine.geometry.inBaseContact(token.circle, circle));
    }
}

test "R-168 Executor's Will: a marked Unit ending its Assault Activation lets two Friends follow" {
    engine.abilities.sizeTokensForTest(indicator_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try willUsed(&s);
    try expect((try hold(&s, 1, units.marked[1])) == .accepted);
    // Both indicators go once an Enemy Unit has activated.
    try expectEqual(0, s.state.public.tokens.len);
    try expectEqual(0, activePlayer(&s));
    try expect((try hold(&s, 0, units.zealots[0])) == .accepted);
    try expectEqual(0, activePlayer(&s));
    try expect((try hold(&s, 0, units.zealots[1])) == .accepted);
    try expectEqual(1, activePlayer(&s));
}

test "R-168 Executor's Will: a Pass after the first of the two gives up only the second" {
    engine.abilities.sizeTokensForTest(indicator_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try willUsed(&s);
    try expect((try hold(&s, 1, units.marked[1])) == .accepted);
    try expect((try hold(&s, 0, units.zealots[0])) == .accepted);
    try expectEqual(0, activePlayer(&s));
    const first_player = s.state.public.first_player;
    try expect((try s.command(0, .pass)) == .accepted);
    try expectEqual(1, activePlayer(&s));
    try expect(!s.state.public.players[0].passed);
    try expectEqual(first_player, s.state.public.first_player);
    try expectEqual(0, s.state.public.activations_owed[0]);
    try expect((try hold(&s, 1, units.marked[0])) == .accepted);
    try expect((try hold(&s, 0, units.zealots[1])) == .accepted);
}

test "R-168 Executor's Will: the clock running out on the second gives it up, no Pass" {
    engine.abilities.sizeTokensForTest(indicator_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try willUsed(&s);
    try expect((try hold(&s, 1, units.marked[1])) == .accepted);
    try expect((try hold(&s, 0, units.zealots[0])) == .accepted);
    try expect((try s.command(0, .timeout)) == .accepted);
    try expectEqual(1, activePlayer(&s));
    try expect(!s.state.public.players[0].passed);
}

test "R-168 Executor's Will: the first Enemy Activation unmarked, the indicators go for nothing" {
    engine.abilities.sizeTokensForTest(indicator_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try willUsed(&s);
    try expect((try hold(&s, 1, units.unmarked)) == .accepted);
    try expectEqual(0, s.state.public.tokens.len);
    try expect((try hold(&s, 0, units.zealots[0])) == .accepted);
    try expectEqual(1, activePlayer(&s));
    // A marked Unit, its indicator gone, gives nothing either.
    try expect((try hold(&s, 1, units.marked[0])) == .accepted);
    try expect((try hold(&s, 0, units.zealots[1])) == .accepted);
    try expectEqual(1, activePlayer(&s));
}

test "Executor's Will: two different Enemy Units on the battlefield" {
    engine.abilities.sizeTokensForTest(indicator_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try willReady(&s);
    const refused = [_][]const engine.UnitId{
        &.{units.marked[0]},
        &.{ units.marked[0], units.marked[0] },
        &.{ units.marked[0], units.zealots[0] },
    };
    for (refused) |targets| {
        try expectEqual(.target_illegal, (try will(&s, units, targets)).rejected);
    }
    // No indicator size is known outside tests (D13).
    engine.abilities.sizeTokensForTest(null);
    const unsized = try will(&s, units, &units.marked);
    try expectEqual(.ability_not_implemented, unsized.rejected);
}

test "Executor's Will: not offered with fewer than two Enemy Units on the battlefield" {
    engine.abilities.sizeTokensForTest(indicator_radius);
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try willReady(&s);
    // The listing asks the gate, as it cannot try two targets out (`open_aim`).
    const gate = engine.abilities.ability(.executors_will).gate.?;
    const use: engine.abilities.Use = .{
        .player = 0,
        .owner = .{ .unit = units.tassadar },
        .ability = .executors_will,
        .acting_unit = units.tassadar,
        .targets = &.{},
    };
    const reader = s.reader();
    try expectEqual(null, gate(&reader, use));
    try s.apply(.{ .unit_removed = .{ .unit = units.unmarked } });
    try s.apply(.{ .unit_removed = .{ .unit = units.marked[1] } });
    try expectEqual(.target_illegal, gate(&reader, use).?);
}

const templar_caste: engine.CardState = .{ .card = .{ .faction = .templar_caste } };

const Templari = struct {
    active: engine.UnitId,
    done: engine.UnitId,
    fresh: engine.UnitId,
    stalker: engine.UnitId,
    enemy: engine.UnitId,
};

/// Assault Phase, player 0 to activate. Zealots `done` and the Stalker have activated this
/// Phase, Zealots `active` and `fresh` have not; an enemy Marine stands far off. Player 0 holds
/// Templar Caste.
fn templariReady(s: *GameScenario) !Templari {
    const units: Templari = .{
        .active = try put(s, 0, .zealot, &.{at(1000, 1000)}),
        .done = try put(s, 0, .zealot, &.{at(1500, 1000)}),
        .fresh = try put(s, 0, .zealot, &.{at(2000, 1000)}),
        .stalker = try put(s, 0, .stalker, &.{at(2500, 1000)}),
        .enemy = try put(s, 1, .marine, &.{at(4000, 3000)}),
    };
    try deal(s, 0, &.{templar_caste});
    try turn(s, .assault, 0);
    try s.apply(.{ .activation_marked = .{ .unit = units.done, .phase = .assault } });
    try s.apply(.{ .activation_marked = .{ .unit = units.stalker, .phase = .assault } });
    return units;
}

test "Khassar de Templari: an Activated Biological Unit takes one action, then NON-LETHAL 3" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try templariReady(&s);
    try expect((try fromCard(&s, units.active, .khassar_de_templari, &.{units.done})) == .accepted);
    try expectEqual(units.done, s.state.public.decisionTop().?.unit_turn.unit);
    try expect((try hold(&s, 0, units.done)) == .accepted);
    try expectEqual(3, s.state.public.findUnit(units.done).?.damage);
    // R-101: it was the active Unit's action, so its Activation has nothing left to do.
    try expectEqual(.assault, s.state.public.findUnit(units.active).?.activated_in.?);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}

test "R-116 Khassar de Templari: only another Biological Unit Activated this Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try templariReady(&s);
    const refused = [_]engine.UnitId{ units.active, units.fresh, units.stalker, units.enemy };
    for (refused) |target| {
        const used = try fromCard(&s, units.active, .khassar_de_templari, &.{target});
        try expect(used == .rejected);
    }
}

test "Khassar de Templari: listed for a Unit about to activate, as it may be used then" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try templariReady(&s);
    try expect(try listed(&s, units.active, .khassar_de_templari));
    // With no Activated Biological Unit to lend to, it is not.
    try s.apply(.{ .activation_cleared = .{ .unit = units.done } });
    try expect(!try listed(&s, units.active, .khassar_de_templari));
}
