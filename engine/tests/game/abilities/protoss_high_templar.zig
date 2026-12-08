//! Game tests: the abilities of `abilities/protoss/high_templar.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const protoss_support = @import("protoss_support.zig");
const acropolis = protoss_support.acropolis;
const evadeGranted = protoss_support.evadeGranted;
const exhausted = protoss_support.exhausted;
const gate = protoss_support.gate;
const kit_cards = protoss_support.kit_cards;
const open_ground = protoss_support.open_ground;
const radius = protoss_support.radius;
const templar_caste = protoss_support.templar_caste;
const usedAbility = protoss_support.usedAbility;
const void_seeker = protoss_support.void_seeker;
const wide_ground = protoss_support.wide_ground;
const window = protoss_support.window;

const warp_gate: engine.CardState = .{ .card = .{ .tactical = .warp_gate } };
const left_edge: engine.EdgeRef = .{ .side = .left, .from = 1000, .to = 2000 };
/// Resource 1 each. Neither the Gateway nor the Forge is Unique.
const gateway: engine.CardState = .{ .card = .{ .tactical = .gateway } };
const forge: engine.CardState = .{ .card = .{ .tactical = .forge } };

const react_khala: engine.Command = .{ .react = .{
    .unit = 1,
    .ability = .bound_by_the_khala_reaction,
} };

fn warpedIn(unit: engine.UnitId, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .from = at(-radius, 1500),
        .to = to,
        .via = .{ .table_edge = .{ .edge = left_edge, .enabler = .{ .card = 0 } } },
    } };
}

/// A High Templar of `models` uses Feedback paying nothing.
fn freeFeedback(models: []const Point) !engine.StepResult {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try s.put(0, .high_templar, .{ .at = models });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(1600, 1000)} });
    try s.activation(.movement, 0);
    var used = GameScenario.Use{ .unit = templar, .ability = .feedback };
    used.targets = &.{.{ .unit = enemy }};
    return s.use(used);
}

/// A Model is removed from player 0's Zealots, `distance` from the Twilight Templar, with
/// player 0 holding `cards`.
fn loseZealot(s: *GameScenario, distance: i32, cards: []const engine.CardState) !void {
    _ = try s.put(0, .twilight_templar, .{ .at = &.{at(1000, 1000)} });
    const x = 1000 + distance;
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(x, 1000), at(x, 1200) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    try s.deal(0, cards);
    try s.activation(.movement, 1);
    try s.destroy(zealots, &.{1}, false);
}

fn spentCard(card: engine.CardState) engine.CardState {
    var spent = card;
    spent.exhausted = true;
    return spent;
}

/// The one Model of player 0's Zealots, `distance` from the Twilight Templar, is removed.
fn destroyZealot(s: *GameScenario, distance: i32) !void {
    _ = try s.put(0, .twilight_templar, .{ .at = &.{at(1000, 1000)} });
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000 + distance, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    try s.deal(0, &.{spentCard(gateway)});
    try s.activation(.movement, 1);
    try s.destroy(zealot, &.{0}, false);
    try expect(s.unitOf(zealot).destroyed);
}

test "Warp-In: the Twilight Templar resolves PLACE (6)" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const templar = try s.put(0, .twilight_templar, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = GameScenario.Use{ .unit = templar, .ability = .warp_in, .payment = &.{0} };
    try expectEqual(.end_illegal, (try s.use(used)).rejected);
    used.path = .{ .to = at(1601, 1000) };
    try expectEqual(.target_out_of_range, (try s.use(used)).rejected);
    used.path = .{ .to = at(1600, 1000) };
    try expect((try s.use(used)) == .accepted);
    try expectEqual(at(1600, 1000), s.unitOf(templar).models[0].position);
}

test "Warp In: a Ground Unit Deploys from a table edge no player enters by" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try s.deal(0, &.{warp_gate});
    const zealots = try s.unit(0, .zealot, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const result = try s.command(0, warpedIn(zealots, at(300, 1500)));
    try expectEqual(.warp_in, usedAbility(result.accepted).?);
    try expect(s.unitOf(zealots).onBattlefield());
    try expect(s.view().players[0].cards[0].exhausted);
}

test "Warp In: more than 10 inches from every Enemy Model" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    _ = try s.put(1, .marine, .{ .at = &.{at(300 + 1000 + 2 * radius, 1500)} });
    try s.deal(0, &.{warp_gate});
    const zealots = try s.unit(0, .zealot, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.deploy_refused, (try s.command(0, warpedIn(zealots, at(300, 1500)))).rejected);
    _ = (try s.command(0, warpedIn(zealots, at(299, 1500)))).accepted;
}

test "Warp In: not after another Friendly Ground Unit Deployed this Round, nor for a flyer" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try s.deal(0, &.{warp_gate});
    const raven = try s.unit(0, .raven, 1, &.{});
    const zealots = try s.unit(0, .zealot, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    const to = at(300, 1500);
    try expectEqual(.target_illegal, (try s.command(0, warpedIn(raven, to))).rejected);
    _ = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    try expectEqual(.ability_used_up, (try s.command(0, warpedIn(zealots, to))).rejected);
}

test "R-125 Warp In by its owner: the card's is a Deploy, the Twilight Templar's a PLACE" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try s.deal(0, &.{warp_gate});
    const zealots = try s.put(0, .zealot, .{ .at = &.{at(2000, 1000)} });
    const templar = try s.unit(0, .twilight_templar, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    var from_card = GameScenario.Use{ .unit = zealots, .ability = .warp_in, .payment = &.{0} };
    from_card.owner = .{ .card = 0 };
    from_card.payment = &.{};
    from_card.path = .{ .to = at(2100, 1000) };
    try expectEqual(.not_eligible_now, (try s.use(from_card)).rejected);
    var sent = warpedIn(templar, at(300, 1500));
    sent.deploy.via.table_edge.enabler = .{ .unit = templar };
    try expect((try s.command(0, sent)) == .rejected);
}

test "R-119 Feedback: NON-LETHAL DAMAGE (3) after the target resolves its own ability" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try s.put(0, .high_templar, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .high_templar, .{
        .at = &.{at(1600, 1000)},
        .upgrades = &.{.farsight},
    });
    const marine = try s.put(1, .marine, .{ .at = &.{at(1600, 1300)} });
    const far = try s.put(1, .high_templar, .{ .at = &.{at(2600, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.deal(1, &.{ templar_caste, gate });
    try s.activation(.movement, 0);

    var used = GameScenario.Use{ .unit = templar, .ability = .feedback };
    used.payment = &.{0};
    used.targets = &.{.{ .unit = marine }};
    try expectEqual(.target_illegal, (try s.use(used)).rejected);
    used.targets = &.{.{ .unit = far }};
    try expectEqual(.target_out_of_range, (try s.use(used)).rejected);
    used.targets = &.{.{ .unit = enemy }};
    try expect((try s.use(used)) == .accepted);
    try expectEqual(0, s.unitOf(enemy).damage);

    // Not after an ability a Tactical Card grants.
    try s.activation(.movement, 1);
    try expect((try s.use(.{
        .unit = enemy,
        .ability = .zealous_charge,
        .owner = .{ .card = 1 },
    })) == .accepted);
    try expectEqual(0, s.unitOf(enemy).damage);
    var farsight = GameScenario.Use{ .unit = enemy, .ability = .farsight };
    farsight.payment = &.{0};
    farsight.targets = &.{.{ .unit = marine }};
    try expect((try s.use(farsight)) == .accepted);
    try expectEqual(3, s.unitOf(enemy).damage);
}

test "Our Minds as One: 1 PE less while the Current Supply Value is 2" {
    const three: []const Point = &.{ at(1000, 1000), at(1000, 1200), at(1000, 1400) };
    try expect((try freeFeedback(three)) == .accepted);
    try expectEqual(.cost_unpaid, (try freeFeedback(three[0..2])).rejected);
}

test "Our Minds as One: only the first Special Ability of the Round" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const models: []const Point = &.{ at(1000, 1000), at(1000, 1200), at(1000, 1400) };
    const templar = try s.put(0, .high_templar, .{ .at = models, .upgrades = &.{.farsight} });
    const friend = try s.put(0, .zealot, .{ .at = &.{at(1600, 1000)} });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(1600, 1400)} });
    try s.activation(.movement, 0);
    var farsight = GameScenario.Use{ .unit = templar, .ability = .farsight };
    farsight.targets = &.{.{ .unit = friend }};
    try expect((try s.use(farsight)) == .accepted);
    var feedback = GameScenario.Use{ .unit = templar, .ability = .feedback };
    feedback.targets = &.{.{ .unit = enemy }};
    try expectEqual(.cost_unpaid, (try s.use(feedback)).rejected);
}

test "R-122 Bound by the Khala: the player picks which non-Unique card is readied" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try loseZealot(&s, 600, &.{ spentCard(void_seeker), spentCard(gateway), spentCard(forge) });
    try expect((try s.command(0, react_khala)) == .accepted);
    const choice = s.view().decisionTop().?.choice;
    try expectEqual(2, choice.option_count);
    try expectEqual(0, choice.option_default);
    try expect((try s.command(0, .{ .choose = .{ .option = 1 } })) == .accepted);
    try expect(exhausted(&s, 0, 0));
    try expect(exhausted(&s, 0, 1));
    try expect(!exhausted(&s, 0, 2));
}

test "Bound by the Khala readies the only such card without asking" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try loseZealot(&s, 600, &.{spentCard(gateway)});
    try expect((try s.command(0, react_khala)) == .accepted);
    try expect(!exhausted(&s, 0, 0));
}

test "Bound by the Khala is not offered beyond 8 inches or with nothing to ready" {
    var far = GameScenario.init(open_ground);
    defer far.deinit();
    try loseZealot(&far, 1200, &.{spentCard(gateway)});
    try expectEqual(null, window(&far));

    var unique = GameScenario.init(open_ground);
    defer unique.deinit();
    try loseZealot(&unique, 600, &.{ spentCard(void_seeker), gate });
    try expectEqual(null, window(&unique));
}

test "Bound by the Khala: a Destroyed Unit is measured from where it stood" {
    var near = GameScenario.init(open_ground);
    defer near.deinit();
    try destroyZealot(&near, 600);
    try expect((try near.command(0, react_khala)) == .accepted);
    try expect(!exhausted(&near, 0, 0));

    var far = GameScenario.init(open_ground);
    defer far.deinit();
    try destroyZealot(&far, 1200);
    try expectEqual(null, window(&far));
}

test "Farsight grants a friend within 12 inches an Evade Roll" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try s.put(0, .high_templar, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.farsight},
    });
    const friend = try s.put(0, .zealot, .{ .at = &.{at(1800, 1000)} });
    const far = try s.put(0, .zealot, .{ .at = &.{at(2600, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1000, 2000)} });
    try s.deal(0, kit_cards);
    try s.activation(.movement, 0);

    const refused = try s.use(.{
        .unit = templar,
        .ability = .farsight,
        .targets = &.{.{ .unit = far }},
        .payment = &.{0},
    });
    try expectEqual(.target_out_of_range, refused.rejected);
    const hostile = try s.use(.{
        .unit = templar,
        .ability = .farsight,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, hostile.rejected);
    try expect(!evadeGranted(&s, friend, enemy));
    try expect((try s.use(.{
        .unit = templar,
        .ability = .farsight,
        .targets = &.{.{ .unit = friend }},
        .payment = &.{0},
    })) == .accepted);
    try expect(evadeGranted(&s, friend, enemy));
    try expect(!evadeGranted(&s, far, enemy));
}
