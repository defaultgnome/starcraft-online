//! Game tests: the abilities of `abilities/protoss/shadow_and_khala.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const at = GameScenario.at;
const abilities = engine.abilities;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// All resource 1. The Gateway and the Forge are the ones not Unique.
const templar_caste: engine.CardState = .{ .card = .{ .faction = .templar_caste } };
const nerazim: engine.CardState = .{ .card = .{ .faction = .nerazim } };
const gate: engine.CardState = .{ .card = .{ .tactical = .gate_chronoboosted } };
const archives: engine.CardState = .{ .card = .{ .tactical = .templar_archives } };
const council: engine.CardState = .{ .card = .{ .tactical = .twilight_council } };
const void_seeker: engine.CardState = .{ .card = .{ .tactical = .void_seeker } };
const gateway: engine.CardState = .{ .card = .{ .tactical = .gateway } };
const forge: engine.CardState = .{ .card = .{ .tactical = .forge } };

fn exhausted(s: *const GameScenario, player: engine.PlayerId, card: usize) bool {
    return s.view().players[player].cards[card].exhausted;
}

fn window(s: *const GameScenario) ?engine.Decision.ReactionWindow {
    const top = s.view().decisionTop() orelse return null;
    return if (top == .reaction_window) top.reaction_window else null;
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

test "Khala's Gift: the friend's first Special Ability costs 1 PE less" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    const templar = try s.put(0, .high_templar, .{
        .at = &.{at(1600, 1000)},
        .upgrades = &.{.farsight},
    });
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1600)} });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(2000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);

    var gift = GameScenario.Use{ .unit = tassadar, .ability = .khalas_gift };
    for ([_]engine.UnitId{ tassadar, stalker, enemy }) |wrong| {
        gift.targets = &.{.{ .unit = wrong }};
        try expectEqual(.target_illegal, (try s.use(gift)).rejected);
    }
    gift.targets = &.{.{ .unit = templar }};
    try expect((try s.use(gift)) == .accepted);

    try s.activation(.movement, 0);
    var farsight = GameScenario.Use{ .unit = templar, .ability = .farsight };
    farsight.targets = &.{.{ .unit = stalker }};
    try expect((try s.use(farsight)) == .accepted);
    try expect(!exhausted(&s, 0, 0));
    var feedback = GameScenario.Use{ .unit = templar, .ability = .feedback };
    feedback.targets = &.{.{ .unit = enemy }};
    try expectEqual(.cost_unpaid, (try s.use(feedback)).rejected);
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

test "R-104 Ancestral Wisdom: a Support Unit's PE cost 1 less, the card stays Ready" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try s.put(0, .high_templar, .{ .at = &.{at(1000, 1000)} });
    const stalker = try s.put(0, .stalker, .{
        .at = &.{at(1000, 1600)},
        .upgrades = &.{.path_of_shadows},
    });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(1600, 1000)} });
    try s.deal(0, &.{archives});
    try s.activation(.movement, 0);

    var shadows = GameScenario.Use{ .unit = stalker, .ability = .path_of_shadows };
    shadows.discounts = &.{.{ .card = 0 }};
    try expectEqual(.payment_illegal, (try s.use(shadows)).rejected);
    var feedback = GameScenario.Use{ .unit = templar, .ability = .feedback };
    feedback.targets = &.{.{ .unit = enemy }};
    feedback.discounts = &.{.{ .card = 0 }};
    try expect((try s.use(feedback)) == .accepted);
    try expect(!exhausted(&s, 0, 0));
    try expect(s.view().players[0].reaction_used);
}

test "R-100 Path of Shadows: HIDDEN until the Unit performs another action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.path_of_shadows},
    });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);

    var used = GameScenario.Use{ .unit = stalker, .ability = .path_of_shadows };
    used.payment = &.{0};
    try expect((try s.use(used)) == .accepted);
    try expect(s.unitOf(stalker).statuses.hidden);
    try expect((try s.command(0, .{ .hold = .{ .unit = stalker } })) == .accepted);
    try expect(!s.unitOf(stalker).statuses.hidden);
}

test "Anakh Su'n: HIDDEN until the Unit performs another action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.leg_enhancements},
    });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{ void_seeker, nerazim, templar_caste });
    try s.activation(.movement, 0);

    try expect((try s.use(.{
        .unit = zealot,
        .ability = .anakh_sun,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expect(s.unitOf(zealot).statuses.hidden);
    // An extra Move is another action: HIDDEN is lost, and Might of the Nerazim hears of it.
    var legs = GameScenario.Use{ .unit = zealot, .ability = .leg_enhancements };
    legs.payment = &.{2};
    legs.path = .{ .to = at(1200, 1000) };
    try expect((try s.use(legs)) == .accepted);
    try expect(!s.unitOf(zealot).statuses.hidden);
    try expectEqual(at(1200, 1000), s.unitOf(zealot).models[0].position);
    try expectEqual(.hidden_lost, @as(engine.TriggerKind, window(&s).?.trigger));
    try expect((try s.command(0, .decline_reaction)) == .accepted);
    try expectEqual(.unit_turn, std.meta.activeTag(s.view().decisionTop().?));
}

test "Darkness Descends: the active Biological Unit is HIDDEN until the End of the Round" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1600)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{nerazim});
    try s.activation(.movement, 0);

    const machine = try s.use(.{
        .unit = stalker,
        .ability = .darkness_descends,
        .owner = .{ .card = 0 },
    });
    try expectEqual(.target_illegal, machine.rejected);
    try expect((try s.use(.{
        .unit = zealot,
        .ability = .darkness_descends,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expect((try s.command(0, .{ .hold = .{ .unit = zealot } })) == .accepted);
    try expect(s.unitOf(zealot).statuses.hidden);
    try s.apply(.round_cleaned_up);
    try expectEqual(0, s.unitOf(zealot).effects.len);
}

test "One With the Shadows: Zeratul is HIDDEN after he resolves an Action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.activation(.movement, 0);

    try expect(!s.unitOf(zeratul).statuses.hidden);
    try expect((try s.command(0, .{ .hold = .{ .unit = zeratul } })) == .accepted);
    try expect(s.unitOf(zeratul).statuses.hidden);
}

test "R-122 Our Duty Is Unending: up to two Exhausted Tactical Cards, once per Game" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    var spent_seeker = void_seeker;
    spent_seeker.exhausted = true;
    var spent_gate = gate;
    spent_gate.exhausted = true;
    try s.deal(0, &.{ templar_caste, spent_seeker, spent_gate, council });
    try s.activation(.movement, 0);

    var used = GameScenario.Use{ .unit = zealot, .ability = .our_duty_is_unending, .owner = .{
        .card = 0,
    } };
    const wrong = [_][]const engine.Target{
        &.{},
        &.{.{ .card = 3 }},
        &.{ .{ .card = 1 }, .{ .card = 1 } },
        &.{ .{ .card = 1 }, .{ .card = 2 }, .{ .card = 3 } },
    };
    for (wrong) |targets| {
        used.targets = targets;
        try expectEqual(.target_illegal, (try s.use(used)).rejected);
    }
    // The Void Seeker is Unique: the text leaves none out.
    used.targets = &.{ .{ .card = 1 }, .{ .card = 2 } };
    try expect((try s.use(used)) == .accepted);
    try expect(!exhausted(&s, 0, 1));
    try expect(!exhausted(&s, 0, 2));
    try expect(s.view().players[0].cards[0].used_game);
}

fn allow(_: *const engine.rules.Reader, _: abilities.Use) ?engine.Rejection {
    return null;
}

fn blink(ctx: *engine.Ctx, used: abilities.Use) engine.Ctx.Error!void {
    try ctx.place(used.acting_unit.?, used.path.?, 600, .{});
}

/// Test-only code behind a printed id.
fn blinking(id: data.AbilityId) abilities.Ability {
    if (id != .khassar_de_templari) return abilities.ability(id);
    return .{
        .kind = .active,
        .open_aim = true,
        .takes_path = true,
        .check = allow,
        .resolve = blink,
    };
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

const react_khala: engine.Command = .{ .react = .{
    .unit = 1,
    .ability = .bound_by_the_khala_reaction,
} };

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

test "Veil of Shadows: the Unit that resolved a PLACE heals 2" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    const other = try s.put(0, .zealot, .{ .at = &.{at(1000, 2000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    try s.deal(0, &.{ council, templar_caste });
    try s.apply(.{ .damage_added = .{ .unit = stalker, .amount = 3, .non_lethal = true } });
    try s.activation(.movement, 0);

    s.useAbilities(&blinking);
    try expectEqual(null, try s.useNow(.{
        .unit = stalker,
        .owner = .{ .card = 1 },
        .ability = .khassar_de_templari,
        .targets = &.{},
        .payment = &.{},
        .path = .{ .to = at(1400, 1000) },
    }));
    try expectEqual(.place_resolved, @as(engine.TriggerKind, window(&s).?.trigger));
    const wrong: engine.Command = .{ .react = .{ .unit = other, .ability = .veil_of_shadows } };
    try expectEqual(.not_eligible_now, (try s.command(0, wrong)).rejected);
    const heal: engine.Command = .{ .react = .{ .unit = stalker, .ability = .veil_of_shadows } };
    try expect((try s.command(0, heal)) == .accepted);
    try expectEqual(1, s.unitOf(stalker).damage);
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

test "R-100 Anakh Su'n leaves HIDDEN the Unit already held" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{void_seeker});
    try s.apply(.{ .status_changed = .{ .unit = zealot, .status = .hidden, .on = true } });
    try s.activation(.movement, 0);

    try expect((try s.use(.{
        .unit = zealot,
        .ability = .anakh_sun,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expect((try s.command(0, .{ .hold = .{ .unit = zealot } })) == .accepted);
    try expect(s.unitOf(zealot).statuses.hidden);
    // Once taken away, nothing of it is left to hold on to.
    try s.apply(.{ .status_changed = .{ .unit = zealot, .status = .hidden, .on = false } });
    try expect(!s.unitOf(zealot).statuses_own.hidden);
}
