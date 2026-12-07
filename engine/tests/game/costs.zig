//! Game tests: what an ability costs, its choices, and what makes it worth listing. The
//! discounts here are test-only code on printed abilities.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const Question = engine.characteristics.Question;
const abilities = engine.abilities;
const Rejection = engine.Rejection;
const UseAbility = engine.Command.UseAbility;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Resource 1.
const armed_forces: engine.CardRef = .{ .faction = .terran_armed_forces };
/// Resource 1, Unique, prints Advanced Training.
const academy: engine.CardRef = .{ .tactical = .academy };
/// Resource 2.
const proxy: engine.CardRef = .{ .tactical = .barracks_proxy };
/// Resource 1, not Unique.
const barracks: engine.CardRef = .{ .tactical = .barracks };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    profile: data.UnitProfileId,
    position: Point,
    upgrades: []const data.UpgradeId,
) !engine.UnitId {
    const id = try s.unit(0, profile, 1, upgrades);
    try s.place(id, &.{position});
    return id;
}

fn turn(s: *GameScenario, unit: engine.UnitId, phase: engine.Phase) !void {
    s.state.public.phase = phase;
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = unit, .stage = .before_action } });
}

fn execOf(s: *GameScenario) engine.Exec {
    return .{ .arena = s.arena.allocator(), .state = &s.state };
}

fn use(comptime lookup: abilities.Lookup, s: *GameScenario, used: UseAbility) !?Rejection {
    var exec = execOf(s);
    return engine.use.useWith(lookup, &exec, used);
}

fn own(unit: engine.UnitId, ability: data.AbilityId) UseAbility {
    return .{
        .unit = unit,
        .owner = .{ .unit = unit },
        .ability = ability,
        .targets = &.{},
        .payment = &.{},
    };
}

fn giveGift(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .effect_added = .{ .unit = unit, .effect = .{
        .source = .khalas_gift,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
}

fn allow(_: *const engine.Reader, _: abilities.Use) ?Rejection {
    return null;
}

fn nothing(_: *engine.Ctx, _: abilities.Use) engine.Exec.Error!void {}

fn never(_: *const engine.Reader, _: abilities.Occasion) bool {
    return false;
}

const plain: abilities.Ability = .{ .kind = .active, .check = allow, .resolve = nothing };

/// Khala's Gift as an Effect: the next ability its carrier resolves costs 1 less.
fn gift(_: *const engine.Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .ability_cost) return;
    question.ability_cost.reduction += 1;
    question.ability_cost.spend(.{ .source = .khalas_gift, .lasts = null });
}

/// Advanced Training: a Support Unit's ability that costs something costs 1 less.
fn training(reader: *const engine.Reader, _: abilities.Holder, question: *Question) void {
    if (question.* != .ability_cost) return;
    const asked = &question.ability_cost;
    if (asked.cost == 0 or reader.profile(asked.unit.?).slot != .support) return;
    asked.reduction += 1;
}

fn discounting(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .khalas_gift => .{ .kind = .active, .check = allow, .resolve = nothing, .answer = gift },
        .advanced_training => .{
            .kind = .reaction,
            .triggers = &.{.ability_cost},
            .eligible = never,
            .resolve = nothing,
            .answer = training,
        },
        .consume => .{ .kind = .passive },
        else => plain,
    };
}

test "a reduction makes a 1 CP ability free once, then full price" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, .marine, at(1000, 1000), &.{});
    try giveGift(&s, marines);
    try turn(&s, marines, .movement);
    try expectEqual(null, try use(discounting, &s, own(marines, .stimpack)));
    try expectEqual(0, s.state.public.findUnit(marines).?.effects.len);
    // A new Round: the ability may be used again, and the reduction is gone.
    try s.apply(.round_cleaned_up);
    try turn(&s, marines, .movement);
    try expectEqual(.cost_unpaid, try use(discounting, &s, own(marines, .stimpack)));
}

test "R-130 nothing reduces a card's ability" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try put(&s, .siege_tank, at(1000, 1000), &.{});
    s.state.public.players[0].cards = &.{.{ .card = .{ .tactical = .factory } }};
    try giveGift(&s, tank);
    try turn(&s, tank, .movement);
    var used = own(tank, .field_repair);
    used.owner = .{ .card = 0 };
    used.discounts = &.{.{ .card = 0 }};
    try expectEqual(.payment_illegal, try use(discounting, &s, used));
    used.discounts = &.{};
    try expectEqual(null, try use(discounting, &s, used));
    try expectEqual(1, s.state.public.findUnit(tank).?.effects.len);
}

test "R-104 Advanced Training is named with the use and counts as the Reaction" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medics = try put(&s, .medic, at(1000, 1000), &.{});
    const marines = try put(&s, .marine, at(1400, 1000), &.{});
    s.state.public.players[0].cards = &.{.{ .card = academy }};
    var unfit = own(marines, .stimpack);
    unfit.discounts = &.{.{ .card = 0 }};
    try turn(&s, marines, .movement);
    try expectEqual(.payment_illegal, try use(discounting, &s, unfit));
    var used = own(medics, .medpack);
    used.discounts = unfit.discounts;
    try turn(&s, medics, .movement);
    try expectEqual(null, try use(discounting, &s, used));
    const player = &s.state.public.players[0];
    try expect(!player.cards[0].exhausted);
    try expect(player.reaction_used);
    // Once per Round, even for another ability.
    player.reaction_used = false;
    var again = own(medics, .optical_flare);
    again.discounts = used.discounts;
    try expectEqual(.ability_used_up, try use(discounting, &s, again));
}

test "R-104 Advanced Training on an Exhausted Academy, or after a Reaction, is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medics = try put(&s, .medic, at(1000, 1000), &.{});
    s.state.public.players[0].cards = &.{.{ .card = academy, .exhausted = true }};
    try turn(&s, medics, .movement);
    var used = own(medics, .medpack);
    used.discounts = &.{.{ .card = 0 }};
    try expectEqual(.payment_illegal, try use(discounting, &s, used));
    s.state.public.players[0].cards = &.{.{ .card = academy }};
    s.state.public.players[0].reaction_used = true;
    try expectEqual(.reaction_used, try use(discounting, &s, used));
}

test "R-105 Consume removes a friendly Model near the Defiler as a casualty" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const defiler = try put(&s, .defiler, at(1000, 1000), &.{.plague});
    const near = try put(&s, .zergling, at(1300, 1000), &.{});
    const far = try put(&s, .zergling, at(2400, 1000), &.{});
    try turn(&s, defiler, .assault);
    var used = own(defiler, .plague);
    used.discounts = &.{.{ .consume = .{ .unit = far, .model = 0 } }};
    try expectEqual(.target_out_of_range, try use(discounting, &s, used));
    used.discounts = &.{.{ .consume = .{ .unit = near, .model = 0 } }};
    var exec = execOf(&s);
    try expectEqual(null, try engine.use.useWith(discounting, &exec, used));
    try expect(s.state.public.findUnit(near).?.destroyed);
    var removed: usize = 0;
    for (exec.events.items) |event| removed += @intFromBool(event == .model_removed);
    try expectEqual(1, removed);
}

test "Consume is only the Defiler's, and never its last Model" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const defiler = try put(&s, .defiler, at(1000, 1000), &.{.plague});
    const marines = try put(&s, .marine, at(1300, 1000), &.{});
    try turn(&s, marines, .movement);
    var used = own(marines, .stimpack);
    used.discounts = &.{.{ .consume = .{ .unit = defiler, .model = 0 } }};
    try expectEqual(.payment_illegal, try use(discounting, &s, used));
    try turn(&s, defiler, .assault);
    used = own(defiler, .plague);
    used.discounts = &.{.{ .consume = .{ .unit = defiler, .model = 0 } }};
    try expectEqual(.target_illegal, try use(discounting, &s, used));
}

/// What the modal ability was last paid.
var seen_paid: u8 = 0;

/// Orders: 1, 1 or 2 CP.
fn ordering(_: data.AbilityId) abilities.Ability {
    return .{
        .kind = .active,
        .check = allow,
        .resolve = remember,
        .cost = ordersCost,
        .option_count = 3,
    };
}

fn ordersCost(_: *const engine.Reader, used: abilities.Use) u8 {
    return if (used.option == 2) 2 else 1;
}

fn remember(_: *engine.Ctx, used: abilities.Use) engine.Exec.Error!void {
    seen_paid = used.paid;
}

test "a modal ability costs what its option says" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try put(&s, .jim_raynor, at(1000, 1000), &.{});
    s.state.public.players[0].cards = &.{ .{ .card = armed_forces }, .{ .card = proxy } };
    try turn(&s, raynor, .movement);
    var used = own(raynor, .orders);
    used.payment = &.{0};
    used.option = 3;
    try expectEqual(.target_illegal, try use(ordering, &s, used));
    used.option = 2;
    try expectEqual(.cost_unpaid, try use(ordering, &s, used));
    used.payment = &.{1};
    try expectEqual(null, try use(ordering, &s, used));
    try expectEqual(2, seen_paid);
}

var last_ready: ?Rejection = null;

/// Readies the card it targets.
fn readying(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = allow, .resolve = readyTarget };
}

fn readyTarget(ctx: *engine.Ctx, used: abilities.Use) engine.Exec.Error!void {
    last_ready = try ctx.readyCard(used.player, used.targets[0].card);
}

test "only an Exhausted Tactical Card that is not Unique is readied" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // One user each: a Unit uses an ability once per Round.
    var users: [5]engine.UnitId = undefined;
    for (&users, 0..) |*user, index| {
        user.* = try put(&s, .marine, at(1000 + 200 * @as(i32, @intCast(index)), 1000), &.{});
    }
    s.state.public.players[0].cards = &.{
        .{ .card = armed_forces, .exhausted = true },
        .{ .card = academy, .exhausted = true },
        .{ .card = barracks },
        .{ .card = barracks, .exhausted = true },
        .{ .card = proxy },
    };
    const refused = [_]?Rejection{ .target_illegal, .target_illegal, .target_illegal, null };
    for (refused, users[0..4], 0..) |expected, user, index| {
        try s.apply(.{ .card_readied = .{ .player = 0, .card = 4 } });
        try turn(&s, user, .movement);
        var used = own(user, .stimpack);
        used.payment = &.{4};
        used.targets = &.{.{ .card = @intCast(index) }};
        try expectEqual(null, try use(readying, &s, used));
        try expectEqual(expected, last_ready);
    }
    try expect(!s.state.public.players[0].cards[3].exhausted);
    try turn(&s, users[4], .movement);
    var used = own(users[4], .stimpack);
    used.targets = &.{.{ .card = 5 }};
    try expectEqual(.target_illegal, try use(readying, &s, used));
}

fn listed(
    comptime lookup: abilities.Lookup,
    s: *GameScenario,
    unit: engine.UnitId,
    ability: data.AbilityId,
) !bool {
    const arena = s.arena.allocator();
    const found = try engine.query.usableAbilitiesWith(lookup, arena, &s.state.public, unit);
    for (found) |option| {
        if (option.ability == ability) return true;
    }
    return false;
}

test "an ability its own check could never accept is not listed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, .marine, at(1000, 1000), &.{});
    const tank = try put(&s, .siege_tank, at(1600, 1000), &.{});
    s.state.public.players[0].cards = &.{.{ .card = .{ .tactical = .factory } }};
    s.state.public.phase = .movement;
    try expect(!try listed(abilities.ability, &s, marines, .field_repair));
    try expect(try listed(abilities.ability, &s, tank, .field_repair));
}

fn refuseAll(_: *const engine.Reader, _: abilities.Use) ?Rejection {
    return .target_illegal;
}

/// Aimed at a place, which the engine cannot try out.
fn aimed(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = refuseAll, .resolve = nothing, .open_aim = true };
}

test "an ability aimed at something the engine cannot try is listed unchecked" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, .marine, at(1000, 1000), &.{});
    s.state.public.players[0].cards = &.{.{ .card = proxy }};
    s.state.public.phase = .movement;
    try expect(try listed(aimed, &s, marines, .stimpack));
}

test "an ability affordable only after a reduction or Consume is listed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, .marine, at(1000, 1000), &.{});
    const defiler = try put(&s, .defiler, at(2000, 1000), &.{.plague});
    s.state.public.phase = .movement;
    try expect(!try listed(discounting, &s, marines, .stimpack));
    try giveGift(&s, marines);
    try expect(try listed(discounting, &s, marines, .stimpack));
    s.state.public.phase = .assault;
    try expect(!try listed(discounting, &s, defiler, .plague));
    _ = try put(&s, .zergling, at(2300, 1000), &.{});
    try expect(try listed(discounting, &s, defiler, .plague));
}

/// A Reaction of the Unit that costs 1, with Khala's Gift as an Effect.
fn reacting(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .khalas_gift => discounting(id),
        .life_support => .{
            .kind = .reaction,
            .triggers = &.{.damage_total},
            .eligible = always,
            .resolve = nothing,
        },
        else => .todo(abilities.ability(id).kind),
    };
}

fn always(_: *const engine.Reader, _: abilities.Occasion) bool {
    return true;
}

test "a reduction counts for a Reaction too" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medics = try put(&s, .medic, at(1000, 1000), &.{});
    s.state.public.phase = .assault;
    try giveGift(&s, medics);
    var exec = execOf(&s);
    const hurt: engine.Trigger = .{ .damage_total = .{
        .unit = medics,
        .attacker = null,
        .amount = 1,
    } };
    try engine.reactions.offerWith(reacting, &exec, hurt);
    try expectEqual(null, try engine.reactions.reactWith(reacting, &exec, 0, .{
        .unit = medics,
        .ability = .life_support,
    }));
    try expectEqual(0, s.state.public.findUnit(medics).?.effects.len);
}
