//! Game tests: what an ability costs, its choices, and what makes it worth listing. The
//! discounts here are test-only code on printed abilities.

const std = @import("std");
const engine = @import("engine");
const run = GameScenario.refusal;
const data = @import("data");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const Point = engine.geometry.Point;
const Question = engine.rules.question.Question;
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

fn allow(_: *const engine.rules.Reader, _: abilities.Use) ?Rejection {
    return null;
}

fn nothing(_: *engine.Ctx, _: abilities.Use) engine.Ctx.Error!void {}

fn never(_: *const engine.rules.Reader, _: abilities.Occasion) bool {
    return false;
}

const plain: abilities.Ability = .{ .kind = .active, .check = allow, .resolve = nothing };

/// Khala's Gift as an Effect: the next ability its carrier resolves costs 1 less.
fn gift(_: *const engine.rules.Reader, holder: abilities.Holder, question: *Question) void {
    if (holder != .effect or question.* != .ability_cost) return;
    question.ability_cost.reduction += 1;
    question.ability_cost.spend(.{ .source = .khalas_gift, .lasts = null });
}

/// Advanced Training: a Support Unit's ability that costs something costs 1 less.
fn training(reader: *const engine.rules.Reader, _: abilities.Holder, question: *Question) void {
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
    s.useAbilities(&discounting);
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    try giveGift(&s, marines);
    try s.unitTurn(.movement, marines);
    try expectEqual(null, try s.useNow(own(marines, .stimpack)));
    try expectEqual(0, s.unitOf(marines).effects.len);
    // A new Round: the ability may be used again, and the reduction is gone.
    try s.apply(.round_cleaned_up);
    try s.unitTurn(.movement, marines);
    try expectEqual(.cost_unpaid, try s.useNow(own(marines, .stimpack)));
}

test "R-132 an ability a card grants takes the reduction and spends it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&discounting);
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{.{ .card = .{ .tactical = .factory } }});
    try giveGift(&s, tank);
    try s.unitTurn(.movement, tank);
    var used = own(tank, .field_repair);
    used.owner = .{ .card = 0 };
    try expectEqual(null, try s.useNow(used));
    try expectEqual(0, s.unitOf(tank).effects.len);
}

/// Stimpack costing nothing, with Khala's Gift as an Effect.
fn costless(id: data.AbilityId) abilities.Ability {
    if (id == .khalas_gift) return discounting(id);
    return .{ .kind = .active, .check = allow, .resolve = nothing, .cost = free };
}

fn free(_: *const engine.rules.Reader, _: abilities.Use) u8 {
    return 0;
}

test "R-132 the first ability spends the reduction though it had nothing to take off" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&costless);
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    try giveGift(&s, marines);
    try s.unitTurn(.movement, marines);
    try expectEqual(null, try s.useNow(own(marines, .stimpack)));
    try expectEqual(0, s.unitOf(marines).effects.len);
}

test "R-104 Advanced Training is named with the use and counts as the Reaction" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&discounting);
    const medics = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    const marines = try s.put(0, .marine, .{ .at = &.{at(1400, 1000)} });
    try s.deal(0, &.{.{ .card = academy }});
    var unfit = own(marines, .stimpack);
    unfit.discounts = &.{.{ .card = 0 }};
    try s.unitTurn(.movement, marines);
    try expectEqual(.payment_illegal, try s.useNow(unfit));
    var used = own(medics, .medpack);
    used.discounts = unfit.discounts;
    try s.unitTurn(.movement, medics);
    try expectEqual(null, try s.useNow(used));
    try expect(!s.view().players[0].cards[0].exhausted);
    try expect(s.view().players[0].reaction_used);
    // Once per Round, even for another ability.
    s.reactionUsed(0, false);
    var again = own(medics, .optical_flare);
    again.discounts = used.discounts;
    try expectEqual(.ability_used_up, try s.useNow(again));
}

test "R-104 Advanced Training on an Exhausted Academy, or after a Reaction, is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&discounting);
    const medics = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{.{ .card = academy, .exhausted = true }});
    try s.unitTurn(.movement, medics);
    var used = own(medics, .medpack);
    used.discounts = &.{.{ .card = 0 }};
    try expectEqual(.payment_illegal, try s.useNow(used));
    try s.deal(0, &.{.{ .card = academy }});
    s.reactionUsed(0, true);
    try expectEqual(.reaction_used, try s.useNow(used));
}

test "R-105 Consume removes a friendly Model near the Defiler as a casualty" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&discounting);
    const defiler = try s.put(0, .defiler, .{ .at = &.{at(1000, 1000)}, .upgrades = &.{.plague} });
    const near = try s.unit(0, .zergling, 7, &.{});
    var spots: [7]Point = undefined;
    for (&spots, 0..) |*spot, index| spot.* = at(1300 + 100 * @as(i32, @intCast(index)), 1000);
    try s.place(near, &spots);
    const far = try s.put(0, .zergling, .{ .at = &.{at(2400, 1500)} });
    try s.unitTurn(.assault, defiler);
    var used = own(defiler, .plague);
    used.discounts = &.{.{ .consume = .{ .unit = far, .model = 0 } }};
    try expectEqual(.target_out_of_range, try s.useNow(used));
    used.discounts = &.{.{ .consume = .{ .unit = near, .model = 0 } }};
    try expectEqual(null, try s.useNow(used));
    try expectEqual(6, s.unitOf(near).models.len);
    var removed: usize = 0;
    for (s.emitted()) |event| removed += @intFromBool(event == .model_removed);
    try expectEqual(1, removed);
    // Seven Zerglings are Supply 1 and six are 0: the opponent scores it.
    const enemy = try s.unit(1, .marine, 1, &.{});
    try s.place(enemy, &.{at(4000, 2500)});
    while (s.view().decisions.len > 0) try s.apply(.decision_resolved);
    try s.phase(1, .combat);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect(try s.command(0, .pass) == .accepted);
    try expectEqual(1, s.view().players[1].victory_points_supply);
}

/// Plague removes the first Model of the Unit Consume feeds on, before the payment is taken.
fn thinning(id: data.AbilityId) abilities.Ability {
    if (id == .consume) return .{ .kind = .passive };
    return .{ .kind = .active, .check = allow, .resolve = thin };
}

fn thin(ctx: *engine.Ctx, used: abilities.Use) engine.Ctx.Error!void {
    const unit = used.targets[0].unit;
    try ctx.exec.emit(.{ .model_removed = .{ .unit = unit, .model = 0 } });
}

test "Consume takes the Model that was named, though the ability removed one before it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&thinning);
    const defiler = try s.put(0, .defiler, .{ .at = &.{at(1000, 1000)}, .upgrades = &.{.plague} });
    const lings = try s.unit(0, .zergling, 3, &.{});
    try s.place(lings, &.{ at(1200, 1000), at(1300, 1000), at(1250, 1100) });
    try s.unitTurn(.assault, defiler);
    var used = own(defiler, .plague);
    used.targets = &.{.{ .unit = lings }};
    used.discounts = &.{.{ .consume = .{ .unit = lings, .model = 1 } }};
    try expectEqual(null, try s.useNow(used));
    const left = s.unitOf(lings).models;
    try expectEqual(1, left.len);
    try expectEqual(at(1250, 1100), left[0].position);
}

/// Dark Swarm as a Reaction to damage, with Consume and Advanced Training.
fn swarming(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .consume, .advanced_training => discounting(id),
        .dark_swarm => .{
            .kind = .reaction,
            .triggers = &.{.damage_total},
            .eligible = always,
            .resolve = nothing,
        },
        else => .todo(abilities.ability(id).kind),
    };
}

test "R-105 Consume pays for a Reaction, which takes no card discount" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const defiler = try s.put(0, .defiler, .{ .at = &.{at(1000, 1000)} });
    const lings = try s.put(0, .zergling, .{ .at = &.{at(1300, 1000)} });
    try s.deal(0, &.{.{ .card = academy }});
    s.setPhase(.assault);
    s.useAbilities(&swarming);
    const hurt: engine.Trigger = .{ .damage_total = .{
        .unit = defiler,
        .attacker = null,
        .amount = 1,
    } };
    try s.offer(hurt);
    var react: engine.Command.React = .{ .unit = defiler, .ability = .dark_swarm };
    react.discounts = &.{.{ .card = 0 }};
    try expectEqual(.reaction_used, try s.react(0, react));
    react.discounts = &.{};
    try expectEqual(.cost_unpaid, try s.react(0, react));
    react.discounts = &.{.{ .consume = .{ .unit = lings, .model = 0 } }};
    try expectEqual(null, try s.react(0, react));
    try expect(s.unitOf(lings).destroyed);
}

test "Consume is only the Defiler's, and never its last Model" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&discounting);
    const defiler = try s.put(0, .defiler, .{ .at = &.{at(1000, 1000)}, .upgrades = &.{.plague} });
    const marines = try s.put(0, .marine, .{ .at = &.{at(1300, 1000)} });
    try s.unitTurn(.movement, marines);
    var used = own(marines, .stimpack);
    used.discounts = &.{.{ .consume = .{ .unit = defiler, .model = 0 } }};
    try expectEqual(.payment_illegal, try s.useNow(used));
    try s.unitTurn(.assault, defiler);
    used = own(defiler, .plague);
    used.discounts = &.{.{ .consume = .{ .unit = defiler, .model = 0 } }};
    try expectEqual(.target_illegal, try s.useNow(used));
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

fn ordersCost(_: *const engine.rules.Reader, used: abilities.Use) u8 {
    return if (used.option == 2) 2 else 1;
}

fn remember(_: *engine.Ctx, used: abilities.Use) engine.Ctx.Error!void {
    seen_paid = used.paid;
}

test "a modal ability costs what its option says" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&ordering);
    const raynor = try s.put(0, .jim_raynor, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{ .{ .card = armed_forces }, .{ .card = proxy } });
    try s.unitTurn(.movement, raynor);
    var used = own(raynor, .orders);
    used.payment = &.{0};
    used.option = 3;
    try expectEqual(.target_illegal, try s.useNow(used));
    used.option = 2;
    try expectEqual(.cost_unpaid, try s.useNow(used));
    used.payment = &.{1};
    try expectEqual(null, try s.useNow(used));
    try expectEqual(2, seen_paid);
}

var last_ready: ?Rejection = null;

/// Readies the card it targets: with option 1 a Unique one too.
fn readying(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = allow, .resolve = readyTarget, .option_count = 2 };
}

fn readyTarget(ctx: *engine.Ctx, used: abilities.Use) engine.Ctx.Error!void {
    const card = used.targets[0].card;
    last_ready = try run(
        ctx,
        ctx.readyCard(used.player, card, if (used.option == 1) .any else .non_unique),
    );
}

test "R-122 only an Exhausted Tactical Card is readied, non-Unique where the text says so" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&readying);
    // One user each: a Unit uses an ability once per Round.
    var users: [6]engine.UnitId = undefined;
    for (&users, 0..) |*user, index| {
        const x = 1000 + 200 * @as(i32, @intCast(index));
        user.* = try s.put(0, .marine, .{ .at = &.{at(x, 1000)} });
    }
    try s.deal(0, &.{
        .{ .card = armed_forces, .exhausted = true },
        .{ .card = academy, .exhausted = true },
        .{ .card = barracks },
        .{ .card = barracks, .exhausted = true },
        .{ .card = proxy },
    });
    const refused = [_]?Rejection{ .target_illegal, .target_illegal, .target_illegal, null };
    for (refused, users[0..4], 0..) |expected, user, index| {
        try s.apply(.{ .card_readied = .{ .player = 0, .card = 4 } });
        try s.unitTurn(.movement, user);
        var used = own(user, .stimpack);
        used.payment = &.{4};
        used.targets = &.{.{ .card = @intCast(index) }};
        try expectEqual(null, try s.useNow(used));
        try expectEqual(expected, last_ready);
    }
    try expect(!s.view().players[0].cards[3].exhausted);
    try s.unitTurn(.movement, users[4]);
    var used = own(users[4], .stimpack);
    used.targets = &.{.{ .card = 5 }};
    try expectEqual(.target_illegal, try s.useNow(used));
    // Our Duty Is Unending names no such limit: the Unique Academy too.
    try s.unitTurn(.movement, users[5]);
    used = own(users[5], .stimpack);
    used.option = 1;
    used.payment = &.{4};
    try s.apply(.{ .card_readied = .{ .player = 0, .card = 4 } });
    used.targets = &.{.{ .card = 1 }};
    try expectEqual(null, try s.useNow(used));
    try expectEqual(null, last_ready);
}

fn listed(
    lookup: *const abilities.Lookup,
    s: *GameScenario,
    unit: engine.UnitId,
    ability: data.AbilityId,
) !bool {
    s.useAbilities(lookup);
    const reader = s.reader();
    const found = try engine.query.usableAbilitiesOf(&reader, unit);
    for (found) |option| {
        if (option.ability == ability) return true;
    }
    return false;
}

test "an ability its own check could never accept is not listed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1600, 1000)} });
    try s.deal(0, &.{.{ .card = .{ .tactical = .factory } }});
    s.setPhase(.movement);
    try expect(!try listed(&abilities.ability, &s, marines, .field_repair));
    try expect(try listed(&abilities.ability, &s, tank, .field_repair));
}

fn refuseAll(_: *const engine.rules.Reader, _: abilities.Use) ?Rejection {
    return .target_illegal;
}

/// Aimed at a place, which the engine cannot try out.
fn aimed(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = refuseAll, .resolve = nothing, .open_aim = true };
}

test "an ability aimed at something the engine cannot try is listed unchecked" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{.{ .card = proxy }});
    s.setPhase(.movement);
    try expect(try listed(aimed, &s, marines, .stimpack));
}

test "an ability affordable only after a reduction or Consume is listed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const defiler = try s.put(0, .defiler, .{ .at = &.{at(2000, 1000)}, .upgrades = &.{.plague} });
    s.setPhase(.movement);
    try expect(!try listed(discounting, &s, marines, .stimpack));
    try giveGift(&s, marines);
    try expect(try listed(discounting, &s, marines, .stimpack));
    s.setPhase(.assault);
    try expect(!try listed(discounting, &s, defiler, .plague));
    _ = try s.put(0, .zergling, .{ .at = &.{at(2300, 1000)} });
    try expect(try listed(discounting, &s, defiler, .plague));
}

test "a listed ability names the cards that may discount it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&discounting);
    const medics = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    const marines = try s.put(0, .marine, .{ .at = &.{at(1400, 1000)} });
    try s.deal(0, &.{ .{ .card = armed_forces }, .{ .card = academy } });
    s.setPhase(.movement);
    const reader = s.reader();
    const found = try engine.query.usableAbilitiesOf(&reader, medics);
    for (found) |option| {
        if (option.ability != .medpack) continue;
        try std.testing.expectEqualSlices(u16, &.{1}, option.discounts);
    }
    // A Marine is no Support Unit: Advanced Training takes nothing off for it.
    for (try engine.query.usableAbilitiesOf(&reader, marines)) |option| {
        try expectEqual(0, option.discounts.len);
    }
    // An Exhausted card, or a Reaction already used, may not be named.
    try s.deal(0, &.{ .{ .card = armed_forces }, .{ .card = academy, .exhausted = true } });
    for (try engine.query.usableAbilitiesOf(&reader, medics)) |option| {
        try expectEqual(0, option.discounts.len);
    }
}

test "a cost the reductions already cover is offered no card discount" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.useAbilities(&discounting);
    const medics = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    try giveGift(&s, medics);
    try s.deal(0, &.{.{ .card = academy }});
    s.setPhase(.movement);
    const reader = s.reader();
    var seen = false;
    for (try engine.query.usableAbilitiesOf(&reader, medics)) |option| {
        if (option.ability != .medpack) continue;
        seen = true;
        try expectEqual(0, option.discounts.len);
    }
    try expect(seen);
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

fn always(_: *const engine.rules.Reader, _: abilities.Occasion) bool {
    return true;
}

test "a reduction counts for a Reaction too" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medics = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    s.setPhase(.assault);
    try giveGift(&s, medics);
    s.useAbilities(&reacting);
    const hurt: engine.Trigger = .{ .damage_total = .{
        .unit = medics,
        .attacker = null,
        .amount = 1,
    } };
    try s.offer(hurt);
    try expectEqual(null, try s.react(0, .{
        .unit = medics,
        .ability = .life_support,
    }));
    try expectEqual(0, s.unitOf(medics).effects.len);
}

test "abilityDue: the printed cost, less a card discount; none for a cost the player chooses" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const medics = try s.put(0, .medic, .{ .at = &.{at(1000, 1000)} });
    const defiler = try s.put(0, .defiler, .{ .at = &.{at(2000, 1000)}, .upgrades = &.{.plague} });
    try s.deal(0, &.{.{ .card = academy }});
    s.setPhase(.movement);
    const medpack: engine.query.PointAim = .{
        .unit = medics,
        .owner = .{ .unit = medics },
        .ability = .medpack,
    };
    const plague: engine.query.PointAim = .{
        .unit = defiler,
        .owner = .{ .unit = defiler },
        .ability = .plague,
    };
    const arena = s.arena.allocator();
    try expectEqual(1, try engine.query.abilityDue(arena, s.view(), medpack, &.{}));
    const off: []const @TypeOf(own(medics, .medpack).discounts[0]) = &.{.{ .card = 0 }};
    try expectEqual(0, try engine.query.abilityDue(arena, s.view(), medpack, off));
    try expectEqual(null, try engine.query.abilityDue(arena, s.view(), plague, &.{}));
}
