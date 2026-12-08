//! Game tests: the abilities of `abilities/protoss/shadow_and_khala.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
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

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    upgrades: []const data.UpgradeId,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), upgrades);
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

fn own(unit: engine.UnitId, ability: data.AbilityId) engine.Command.UseAbility {
    return .{
        .unit = unit,
        .owner = .{ .unit = unit },
        .ability = ability,
        .targets = &.{},
        .payment = &.{},
    };
}

fn granted(
    unit: engine.UnitId,
    card: engine.CardIndex,
    ability: data.AbilityId,
) engine.Command.UseAbility {
    var used = own(unit, ability);
    used.owner = .{ .card = card };
    return used;
}

fn send(
    s: *GameScenario,
    player: engine.PlayerId,
    used: engine.Command.UseAbility,
) !engine.StepResult {
    return s.command(player, .{ .use_ability = used });
}

fn unitOf(s: *const GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.state.public.findUnit(id).?;
}

fn exhausted(s: *const GameScenario, player: engine.PlayerId, card: usize) bool {
    return s.state.public.players[player].cards[card].exhausted;
}

fn window(s: *const GameScenario) ?engine.Decision.ReactionWindow {
    const top = s.state.public.decisionTop() orelse return null;
    return if (top == .reaction_window) top.reaction_window else null;
}

test "R-119 Feedback: NON-LETHAL DAMAGE (3) after the target resolves its own ability" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try put(&s, 0, .high_templar, &.{}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .high_templar, &.{.farsight}, &.{at(1600, 1000)});
    const marine = try put(&s, 1, .marine, &.{}, &.{at(1600, 1300)});
    const far = try put(&s, 1, .high_templar, &.{}, &.{at(2600, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try deal(&s, 1, &.{ templar_caste, gate });
    try turn(&s, .movement, 0);

    var used = own(templar, .feedback);
    used.payment = &.{0};
    used.targets = &.{.{ .unit = marine }};
    try expectEqual(.target_illegal, (try send(&s, 0, used)).rejected);
    used.targets = &.{.{ .unit = far }};
    try expectEqual(.target_out_of_range, (try send(&s, 0, used)).rejected);
    used.targets = &.{.{ .unit = enemy }};
    try expect((try send(&s, 0, used)) == .accepted);
    try expectEqual(0, unitOf(&s, enemy).damage);

    // Not after an ability a Tactical Card grants.
    try turn(&s, .movement, 1);
    try expect((try send(&s, 1, granted(enemy, 1, .zealous_charge))) == .accepted);
    try expectEqual(0, unitOf(&s, enemy).damage);
    var farsight = own(enemy, .farsight);
    farsight.payment = &.{0};
    farsight.targets = &.{.{ .unit = marine }};
    try expect((try send(&s, 1, farsight)) == .accepted);
    try expectEqual(3, unitOf(&s, enemy).damage);
}

test "Khala's Gift: the friend's first Special Ability costs 1 PE less" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try put(&s, 0, .tassadar, &.{}, &.{at(1000, 1000)});
    const templar = try put(&s, 0, .high_templar, &.{.farsight}, &.{at(1600, 1000)});
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1600)});
    const enemy = try put(&s, 1, .goliath, &.{}, &.{at(2000, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);

    var gift = own(tassadar, .khalas_gift);
    for ([_]engine.UnitId{ tassadar, stalker, enemy }) |wrong| {
        gift.targets = &.{.{ .unit = wrong }};
        try expectEqual(.target_illegal, (try send(&s, 0, gift)).rejected);
    }
    gift.targets = &.{.{ .unit = templar }};
    try expect((try send(&s, 0, gift)) == .accepted);

    try turn(&s, .movement, 0);
    var farsight = own(templar, .farsight);
    farsight.targets = &.{.{ .unit = stalker }};
    try expect((try send(&s, 0, farsight)) == .accepted);
    try expect(!exhausted(&s, 0, 0));
    var feedback = own(templar, .feedback);
    feedback.targets = &.{.{ .unit = enemy }};
    try expectEqual(.cost_unpaid, (try send(&s, 0, feedback)).rejected);
}

/// A High Templar of `models` uses Feedback paying nothing.
fn freeFeedback(models: []const Point) !engine.StepResult {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try put(&s, 0, .high_templar, &.{}, models);
    const enemy = try put(&s, 1, .goliath, &.{}, &.{at(1600, 1000)});
    try turn(&s, .movement, 0);
    var used = own(templar, .feedback);
    used.targets = &.{.{ .unit = enemy }};
    return send(&s, 0, used);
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
    const templar = try put(&s, 0, .high_templar, &.{.farsight}, models);
    const friend = try put(&s, 0, .zealot, &.{}, &.{at(1600, 1000)});
    const enemy = try put(&s, 1, .goliath, &.{}, &.{at(1600, 1400)});
    try turn(&s, .movement, 0);
    var farsight = own(templar, .farsight);
    farsight.targets = &.{.{ .unit = friend }};
    try expect((try send(&s, 0, farsight)) == .accepted);
    var feedback = own(templar, .feedback);
    feedback.targets = &.{.{ .unit = enemy }};
    try expectEqual(.cost_unpaid, (try send(&s, 0, feedback)).rejected);
}

test "R-104 Ancestral Wisdom: a Support Unit's PE cost 1 less, the card stays Ready" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try put(&s, 0, .high_templar, &.{}, &.{at(1000, 1000)});
    const stalker = try put(&s, 0, .stalker, &.{.path_of_shadows}, &.{at(1000, 1600)});
    const enemy = try put(&s, 1, .goliath, &.{}, &.{at(1600, 1000)});
    try deal(&s, 0, &.{archives});
    try turn(&s, .movement, 0);

    var shadows = own(stalker, .path_of_shadows);
    shadows.discounts = &.{.{ .card = 0 }};
    try expectEqual(.payment_illegal, (try send(&s, 0, shadows)).rejected);
    var feedback = own(templar, .feedback);
    feedback.targets = &.{.{ .unit = enemy }};
    feedback.discounts = &.{.{ .card = 0 }};
    try expect((try send(&s, 0, feedback)) == .accepted);
    try expect(!exhausted(&s, 0, 0));
    try expect(s.state.public.players[0].reaction_used);
}

test "R-100 Path of Shadows: HIDDEN until the Unit performs another action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{.path_of_shadows}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);

    var used = own(stalker, .path_of_shadows);
    used.payment = &.{0};
    try expect((try send(&s, 0, used)) == .accepted);
    try expect(unitOf(&s, stalker).statuses.hidden);
    try expect((try s.command(0, .{ .hold = .{ .unit = stalker } })) == .accepted);
    try expect(!unitOf(&s, stalker).statuses.hidden);
}

test "Anakh Su'n: HIDDEN until the Unit performs another action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try put(&s, 0, .zealot, &.{.leg_enhancements}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try deal(&s, 0, &.{ void_seeker, nerazim, templar_caste });
    try turn(&s, .movement, 0);

    try expect((try send(&s, 0, granted(zealot, 0, .anakh_sun))) == .accepted);
    try expect(unitOf(&s, zealot).statuses.hidden);
    // An extra Move is another action: HIDDEN is lost, and Might of the Nerazim hears of it.
    var legs = own(zealot, .leg_enhancements);
    legs.payment = &.{2};
    legs.path = .{ .to = at(1200, 1000) };
    try expect((try send(&s, 0, legs)) == .accepted);
    try expect(!unitOf(&s, zealot).statuses.hidden);
    try expectEqual(at(1200, 1000), unitOf(&s, zealot).models[0].position);
    try expectEqual(.hidden_lost, @as(engine.TriggerKind, window(&s).?.trigger));
    try expect((try s.command(0, .decline_reaction)) == .accepted);
    try expectEqual(.unit_turn, std.meta.activeTag(s.state.public.decisionTop().?));
}

test "Darkness Descends: the active Biological Unit is HIDDEN until the End of the Round" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try put(&s, 0, .zealot, &.{}, &.{at(1000, 1000)});
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1600)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try deal(&s, 0, &.{nerazim});
    try turn(&s, .movement, 0);

    const machine = try send(&s, 0, granted(stalker, 0, .darkness_descends));
    try expectEqual(.target_illegal, machine.rejected);
    try expect((try send(&s, 0, granted(zealot, 0, .darkness_descends))) == .accepted);
    try expect((try s.command(0, .{ .hold = .{ .unit = zealot } })) == .accepted);
    try expect(unitOf(&s, zealot).statuses.hidden);
    try s.apply(.round_cleaned_up);
    try expectEqual(0, unitOf(&s, zealot).effects.len);
}

test "One With the Shadows: Zeratul is HIDDEN after he resolves an Action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try put(&s, 0, .zeratul, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try turn(&s, .movement, 0);

    try expect(!unitOf(&s, zeratul).statuses.hidden);
    try expect((try s.command(0, .{ .hold = .{ .unit = zeratul } })) == .accepted);
    try expect(unitOf(&s, zeratul).statuses.hidden);
}

test "R-122 Our Duty Is Unending: up to two Exhausted Tactical Cards, once per Game" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try put(&s, 0, .zealot, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    var spent_seeker = void_seeker;
    spent_seeker.exhausted = true;
    var spent_gate = gate;
    spent_gate.exhausted = true;
    try deal(&s, 0, &.{ templar_caste, spent_seeker, spent_gate, council });
    try turn(&s, .movement, 0);

    var used = granted(zealot, 0, .our_duty_is_unending);
    const wrong = [_][]const engine.Target{
        &.{},
        &.{.{ .card = 3 }},
        &.{ .{ .card = 1 }, .{ .card = 1 } },
        &.{ .{ .card = 1 }, .{ .card = 2 }, .{ .card = 3 } },
    };
    for (wrong) |targets| {
        used.targets = targets;
        try expectEqual(.target_illegal, (try send(&s, 0, used)).rejected);
    }
    // The Void Seeker is Unique: the text leaves none out.
    used.targets = &.{ .{ .card = 1 }, .{ .card = 2 } };
    try expect((try send(&s, 0, used)) == .accepted);
    try expect(!exhausted(&s, 0, 1));
    try expect(!exhausted(&s, 0, 2));
    try expect(s.state.public.players[0].cards[0].used_game);
}

fn allow(_: *const engine.Reader, _: abilities.Use) ?engine.Rejection {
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

fn handleUse(
    lookup: *const abilities.Lookup,
    s: *GameScenario,
    used: engine.Command.UseAbility,
) !?engine.Rejection {
    var exec = engine.Exec.init(s.arena.allocator(), &s.state);
    exec.state.lookup = lookup;
    return engine.use.handleUse(&exec, used);
}

/// A Model is removed from player 0's Zealots, `distance` from the Twilight Templar, with
/// player 0 holding `cards`.
fn loseZealot(s: *GameScenario, distance: i32, cards: []const engine.CardState) !void {
    _ = try put(s, 0, .twilight_templar, &.{}, &.{at(1000, 1000)});
    const x = 1000 + distance;
    const zealots = try put(s, 0, .zealot, &.{}, &.{ at(x, 1000), at(x, 1200) });
    _ = try put(s, 1, .marine, &.{}, &.{at(3500, 1000)});
    try deal(s, 0, cards);
    try turn(s, .movement, 1);
    var exec = engine.Exec.init(s.arena.allocator(), &s.state);
    try engine.casualties.destroy(&exec, zealots, &.{1}, false);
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
    const choice = s.state.public.decisionTop().?.choice;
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
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    const other = try put(&s, 0, .zealot, &.{}, &.{at(1000, 2000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3500, 1000)});
    try deal(&s, 0, &.{ council, templar_caste });
    try s.apply(.{ .damage_added = .{ .unit = stalker, .amount = 3, .non_lethal = true } });
    try turn(&s, .movement, 0);

    var used = own(stalker, .stimpack);
    used.owner = .{ .card = 1 };
    used.ability = .khassar_de_templari;
    used.path = .{ .to = at(1400, 1000) };
    try expectEqual(null, try handleUse(blinking, &s, used));
    try expectEqual(.place_resolved, @as(engine.TriggerKind, window(&s).?.trigger));
    const wrong: engine.Command = .{ .react = .{ .unit = other, .ability = .veil_of_shadows } };
    try expectEqual(.not_eligible_now, (try s.command(0, wrong)).rejected);
    const heal: engine.Command = .{ .react = .{ .unit = stalker, .ability = .veil_of_shadows } };
    try expect((try s.command(0, heal)) == .accepted);
    try expectEqual(1, unitOf(&s, stalker).damage);
}

/// The one Model of player 0's Zealots, `distance` from the Twilight Templar, is removed.
fn destroyZealot(s: *GameScenario, distance: i32) !void {
    _ = try put(s, 0, .twilight_templar, &.{}, &.{at(1000, 1000)});
    const zealot = try put(s, 0, .zealot, &.{}, &.{at(1000 + distance, 1000)});
    _ = try put(s, 1, .marine, &.{}, &.{at(3500, 1000)});
    try deal(s, 0, &.{spentCard(gateway)});
    try turn(s, .movement, 1);
    var exec = engine.Exec.init(s.arena.allocator(), &s.state);
    try engine.casualties.destroy(&exec, zealot, &.{0}, false);
    try expect(unitOf(s, zealot).destroyed);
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

/// Zeratul under Darkness Descends, which comes before or after his Hold makes him HIDDEN.
fn zeratulInDarkness(darkness_first: bool) !void {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try put(&s, 0, .zeratul, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try deal(&s, 0, &.{nerazim});
    try turn(&s, .movement, 0);
    const darkness: engine.Command = .{
        .use_ability = granted(zeratul, 0, .darkness_descends),
    };
    const hold: engine.Command = .{ .hold = .{ .unit = zeratul } };
    const order: [2]engine.Command =
        if (darkness_first) .{ darkness, hold } else .{ hold, darkness };
    for (order) |sent| try expect((try s.command(0, sent)) == .accepted);

    var exec = engine.Exec.init(s.arena.allocator(), &s.state);
    try engine.expiry.endGrants(&exec, engine.Effect.kept_by_round_cleanup);
    try expectEqual(0, unitOf(&s, zeratul).effects.len);
    try expect(unitOf(&s, zeratul).statuses.hidden);
}

test "HIDDEN from One With the Shadows outlasts Darkness Descends, in either order" {
    try zeratulInDarkness(true);
    try zeratulInDarkness(false);
}

test "R-100 Anakh Su'n leaves HIDDEN the Unit already held" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try put(&s, 0, .zealot, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try deal(&s, 0, &.{void_seeker});
    try s.apply(.{ .status_changed = .{ .unit = zealot, .status = .hidden, .on = true } });
    try turn(&s, .movement, 0);

    try expect((try send(&s, 0, granted(zealot, 0, .anakh_sun))) == .accepted);
    try expect((try s.command(0, .{ .hold = .{ .unit = zealot } })) == .accepted);
    try expect(unitOf(&s, zealot).statuses.hidden);
    // Once taken away, nothing of it is left to hold on to.
    try s.apply(.{ .status_changed = .{ .unit = zealot, .status = .hidden, .on = false } });
    try expect(!unitOf(&s, zealot).statuses_own.hidden);
}
