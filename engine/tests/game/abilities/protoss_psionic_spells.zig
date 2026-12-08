//! Game tests: the abilities of `abilities/protoss/psionic_spells.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

const templar_caste: engine.CardState = .{ .card = .{ .faction = .templar_caste } };
const warp_prism: engine.CardState = .{ .card = .{ .tactical = .warp_prism } };

/// Stands in for the token sizes the data does not give (D13).
const token_radius = 50;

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
        .payment = &.{0},
    };
}

/// A card's ability, which costs no resources.
fn granted(
    unit: engine.UnitId,
    card: engine.CardIndex,
    ability: data.AbilityId,
) engine.Command.UseAbility {
    var used = own(unit, ability);
    used.owner = .{ .card = card };
    used.payment = &.{};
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

fn positionOf(s: *const GameScenario, id: engine.UnitId) Point {
    return unitOf(s, id).models[0].position;
}

test "Blink: PLACE (6), never Within Engagement Range" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(2000, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    var used = own(stalker, .blink);
    try expectEqual(.end_illegal, (try send(&s, 0, used)).rejected);
    used.path = .{ .to = at(1900, 1000) };
    try expectEqual(.target_out_of_range, (try send(&s, 0, used)).rejected);
    // A Stalker's Base is far enough from there to be within 6", but not clear of the Marine.
    used.path = .{ .to = at(1400, 1000) };
    try expect((try send(&s, 0, used)) == .accepted);
    try expectEqual(at(1400, 1000), positionOf(&s, stalker));
}

test "Blink: refused into Engagement Range even in the Assault Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(1700, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    var used = own(stalker, .blink);
    used.path = .{ .to = at(1550, 1000) };
    try expectEqual(.end_illegal, (try send(&s, 0, used)).rejected);
}

test "Void Blink: PLACE (6) only while Unengaged, and may engage in Assault" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try put(&s, 0, .zeratul, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(1700, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .assault, 0);
    var used = own(zeratul, .void_blink);
    used.path = .{ .to = at(1550, 1000) };
    try expect((try send(&s, 0, used)) == .accepted);
    try expectEqual(at(1550, 1000), positionOf(&s, zeratul));
}

test "Void Blink: an Engaged Zeratul is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try put(&s, 0, .zeratul, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(1150, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .assault, 0);
    var used = own(zeratul, .void_blink);
    used.path = .{ .to = at(600, 1000) };
    try expectEqual(.unit_engaged, (try send(&s, 0, used)).rejected);
}

test "Phase: the active Unit resolves PLACE (3)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try put(&s, 0, .zealot, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    try deal(&s, 0, &.{warp_prism});
    try turn(&s, .movement, 0);
    var used = granted(zealot, 0, .phase);
    used.path = .{ .to = at(1500, 1000) };
    try expectEqual(.target_out_of_range, (try send(&s, 0, used)).rejected);
    used.path = .{ .to = at(1300, 1000) };
    try expect((try send(&s, 0, used)) == .accepted);
    try expectEqual(at(1300, 1000), positionOf(&s, zealot));
}

/// Gives every token a size for one test.
fn sizeTokens() void {
    engine.abilities.sizeTokensForTest(token_radius);
}

fn aimed(
    s: *GameScenario,
    used: engine.Command.UseAbility,
    points: []const Point,
) !engine.Command.UseAbility {
    const targets = try s.arena.allocator().alloc(engine.Target, points.len);
    for (targets, points) |*target, point| target.* = .{ .point = point };
    var named = used;
    named.targets = targets;
    return named;
}

fn tokensOf(s: *const GameScenario) []const engine.Token {
    return s.state.public.tokens;
}

test "Force Field: refused while the data gives the token no size" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sentry = try put(&s, 0, .sentry, &.{}, &.{at(1000, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    const used = try aimed(&s, own(sentry, .force_field), &.{at(1500, 1000)});
    try expectEqual(.ability_not_implemented, (try send(&s, 0, used)).rejected);
}

test "Force Field: one token Within 8\" in an unoccupied space" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sentry = try put(&s, 0, .sentry, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(1500, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    const base = own(sentry, .force_field);
    const occupied = try aimed(&s, base, &.{at(1500, 1000)});
    try expectEqual(.end_illegal, (try send(&s, 0, occupied)).rejected);
    const far = try aimed(&s, base, &.{at(2200, 1000)});
    try expectEqual(.target_out_of_range, (try send(&s, 0, far)).rejected);
    try expect((try send(&s, 0, try aimed(&s, base, &.{at(1000, 1500)}))) == .accepted);
    try expectEqual(1, tokensOf(&s).len);
    try expectEqual(.force_field, tokensOf(&s)[0].kind);
}

test "Solid-Field Projectors: sets a Force Field token" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const upgrades: []const data.UpgradeId = &.{.solid_field_projectors};
    const sentry = try put(&s, 0, .sentry, upgrades, &.{at(1000, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    const used = try aimed(&s, own(sentry, .solid_field_projectors), &.{at(1000, 1500)});
    try expect((try send(&s, 0, used)) == .accepted);
    try expectEqual(.force_field, tokensOf(&s)[0].kind);
}

test "Force Wall: two tokens Wholly Within 8\", not on each other" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try put(&s, 0, .tassadar, &.{}, &.{at(1000, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    const base = own(tassadar, .force_wall);
    const one = try aimed(&s, base, &.{at(1000, 1500)});
    try expectEqual(.target_illegal, (try send(&s, 0, one)).rejected);
    const stacked = try aimed(&s, base, &.{ at(1000, 1500), at(1050, 1500) });
    try expectEqual(.end_illegal, (try send(&s, 0, stacked)).rejected);
    // Within 8" but not wholly.
    const partly = try aimed(&s, base, &.{ at(1000, 1500), at(1900, 1000) });
    try expectEqual(.target_out_of_range, (try send(&s, 0, partly)).rejected);
    const used = try aimed(&s, base, &.{ at(1000, 1500), at(1500, 1000) });
    try expect((try send(&s, 0, used)) == .accepted);
    try expectEqual(2, tokensOf(&s).len);
    try expectEqual(.force_wall, tokensOf(&s)[1].kind);
    try expect(tokensOf(&s)[0].id != tokensOf(&s)[1].id);
}

test "R-149 Telekinetic Push: each Force Wall moves Wholly Within 6\", onto no Model" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try put(&s, 0, .tassadar, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(1800, 1500)});
    try deal(&s, 0, &.{ templar_caste, templar_caste });
    try turn(&s, .movement, 0);
    const walls = try aimed(
        &s,
        own(tassadar, .force_wall),
        &.{ at(1200, 1500), at(1500, 1000) },
    );
    try expect((try send(&s, 0, walls)) == .accepted);
    try turn(&s, .assault, 0);
    var push = own(tassadar, .telekinetic_push);
    push.payment = &.{1};
    const one = try aimed(&s, push, &.{at(1200, 1900)});
    try expectEqual(.target_illegal, (try send(&s, 0, one)).rejected);
    const far = try aimed(&s, push, &.{ at(1200, 2200), at(1500, 900) });
    try expectEqual(.target_out_of_range, (try send(&s, 0, far)).rejected);
    const under = try aimed(&s, push, &.{ at(1800, 1500), at(1500, 900) });
    try expectEqual(.end_illegal, (try send(&s, 0, under)).rejected);
    const used = try aimed(&s, push, &.{ at(1200, 1900), at(1500, 900) });
    try expect((try send(&s, 0, used)) == .accepted);
    try expectEqual(at(1200, 1900), tokensOf(&s)[0].circle.centre);
    try expectEqual(at(1500, 900), tokensOf(&s)[1].circle.centre);
}

test "Void Prison: Enemy Units Within 2\" of the indicator suffer DEBUFF Speed (2)" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try put(&s, 0, .zeratul, &.{}, &.{at(1000, 1000)});
    const near = try put(&s, 1, .marine, &.{}, &.{at(1700, 1000)});
    const far = try put(&s, 1, .marine, &.{}, &.{at(2400, 1000)});
    const friend = try put(&s, 0, .zealot, &.{}, &.{at(1500, 1200)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    const reader = s.reader();
    const speed = engine.characteristics.speed;
    const printed = speed(&reader, near).?;
    const friendly = speed(&reader, friend).?;
    const used = try aimed(&s, own(zeratul, .void_prison), &.{at(1500, 1000)});
    try expect((try send(&s, 0, used)) == .accepted);
    const after = s.reader();
    try expectEqual(printed - 2, speed(&after, near).?);
    try expectEqual(printed, speed(&after, far).?);
    try expectEqual(friendly, speed(&after, friend).?);
}

/// The Attack Dice one Marine's rifle would roll against `target`.
fn rangedDice(s: *GameScenario, attacker: engine.UnitId, target: engine.UnitId) !u16 {
    const reader = s.reader();
    return engine.sequence.attackDice(&reader, .{
        .attacker = attacker,
        .weapon = "C-14 Rifle",
        .target = target,
        .phase = .assault,
        .acting_models = &.{.{ .unit = attacker, .model = 0 }},
        .long_range_models = 0,
        .casualty_rule = .any,
    });
}

test "Guardian Shield: one die fewer against a Friendly Unit Within 4\"" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sentry = try put(&s, 0, .sentry, &.{}, &.{at(1000, 1000)});
    const near = try put(&s, 0, .zealot, &.{}, &.{at(1400, 1000)});
    const far = try put(&s, 0, .zealot, &.{}, &.{at(2400, 1000)});
    const marine = try put(&s, 1, .marine, &.{}, &.{at(1800, 1500)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    const dice = try rangedDice(&s, marine, near);
    try expect((try send(&s, 0, own(sentry, .guardian_shield))) == .accepted);
    try expectEqual(dice - 1, try rangedDice(&s, marine, near));
    try expectEqual(dice - 1, try rangedDice(&s, marine, sentry));
    try expectEqual(dice, try rangedDice(&s, marine, far));
}

fn hide(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = .hidden, .on = true } });
}

fn hidden(s: *const GameScenario, unit: engine.UnitId) bool {
    return unitOf(s, unit).statuses.hidden;
}

test "Surveillance: Enemy Units Within 6\" of the indicator lose HIDDEN" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try put(&s, 0, .zealot, &.{}, &.{at(500, 500)});
    const near = try put(&s, 1, .marine, &.{}, &.{at(2000, 1500)});
    const far = try put(&s, 1, .marine, &.{}, &.{at(3500, 1500)});
    try hide(&s, near);
    try hide(&s, far);
    try deal(&s, 0, &.{.{ .card = .{ .tactical = .observer } }});
    try turn(&s, .movement, 0);
    const used = try aimed(&s, granted(zealot, 0, .surveillance), &.{at(2500, 1500)});
    try expect((try send(&s, 0, used)) == .accepted);
    try expect(!hidden(&s, near));
    try expect(hidden(&s, far));
}

test "R-124 Mass Recall: Friendly Protoss Units with a Model Within 6\" return to Reserves" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try put(&s, 0, .zealot, &.{}, &.{ at(2400, 1500), at(2900, 1500) });
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(500, 500)});
    const marine = try put(&s, 0, .marine, &.{}, &.{at(2000, 1700)});
    const enemy = try put(&s, 1, .zealot, &.{}, &.{at(2000, 1300)});
    try deal(&s, 0, &.{.{ .card = .{ .faction = .daelaam } }});
    try turn(&s, .movement, 0);
    const used = try aimed(&s, granted(stalker, 0, .mass_recall), &.{at(2000, 1500)});
    try expect((try send(&s, 0, used)) == .accepted);
    try expect(!unitOf(&s, zealots).onBattlefield());
    try expect(unitOf(&s, stalker).onBattlefield());
    try expect(unitOf(&s, marine).onBattlefield());
    try expect(unitOf(&s, enemy).onBattlefield());
}

test "Strategic Recall: the active Unengaged Ground Unit returns instead of an action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try put(&s, 0, .zealot, &.{}, &.{at(1000, 1000)});
    const other = try put(&s, 0, .zealot, &.{}, &.{at(2000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(2150, 1000)});
    try deal(&s, 0, &.{.{ .card = .{ .tactical = .nexus } }});
    try turn(&s, .movement, 0);
    const engaged = granted(other, 0, .strategic_recall);
    try expectEqual(.unit_engaged, (try send(&s, 0, engaged)).rejected);
    try expect((try send(&s, 0, granted(zealot, 0, .strategic_recall))) == .accepted);
    try expect(!unitOf(&s, zealot).onBattlefield());
    // The Activation is over.
    try expectEqual(.movement, unitOf(&s, zealot).activated_in.?);
}

fn useTransfer(s: *GameScenario, adept: engine.UnitId, to: Point) !void {
    const used = try aimed(s, own(adept, .psionic_transfer), &.{to});
    try expect((try send(s, 0, used)) == .accepted);
}

test "Psionic Transfer: a Shade Wholly Within 12\", with DISPLACEMENT" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const adept = try put(&s, 0, .adept, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(2000, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    const far = try aimed(&s, own(adept, .psionic_transfer), &.{at(2300, 1000)});
    try expectEqual(.target_out_of_range, (try send(&s, 0, far)).rejected);
    // Not asked to be unoccupied.
    try useTransfer(&s, adept, at(2000, 1000));
    try expectEqual(.shade, tokensOf(&s)[0].kind);
    try expect(tokensOf(&s)[0].displacement);
    try expectEqual(adept, tokensOf(&s)[0].from_unit.?);
}

/// Both players Pass out of the Phases until the End of the Round asks for input.
fn passToRoundEnd(s: *GameScenario) !void {
    for (0..16) |_| {
        const top = s.state.public.decisionTop().?;
        if (top == .ability_input) return;
        const command: engine.Command = switch (top) {
            .activation => .pass,
            .unit_turn => .end_activation,
            else => .timeout,
        };
        try expect((try s.command(top.player(), command)) == .accepted);
    }
    return error.TestUnexpectedResult;
}

test "R-106 Psionic Transfer: at the End of the Round the Unit may be set on its Shade" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const adept = try put(&s, 0, .adept, &.{}, &.{ at(1000, 1000), at(1000, 1200) });
    _ = try put(&s, 1, .marine, &.{}, &.{at(4000, 2500)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    try useTransfer(&s, adept, at(2000, 1000));
    // The Hold is the Activation's Action; with nothing left to use, it ends.
    try expect((try s.command(0, .{ .hold = .{ .unit = adept } })) == .accepted);
    try passToRoundEnd(&s);
    const answer: engine.Command = .{ .ability_input = .{} };
    try expect((try s.command(0, answer)) == .accepted);
    try expectEqual(at(2000, 1000), positionOf(&s, adept));
    try expectEqual(0, tokensOf(&s).len);
}

test "Psionic Transfer: the player may set the Followers, and nothing else is read" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const adept = try put(&s, 0, .adept, &.{}, &.{ at(1000, 1000), at(1000, 1200) });
    _ = try put(&s, 1, .marine, &.{}, &.{at(4000, 2500)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    try useTransfer(&s, adept, at(2000, 1000));
    try expect((try s.command(0, .{ .hold = .{ .unit = adept } })) == .accepted);
    try passToRoundEnd(&s);
    const named: engine.LeaderPath = .{ .to = at(2000, 1000), .followers = &.{at(2000, 1200)} };
    const aimless: engine.Command = .{ .ability_input = .{
        .targets = &.{.{ .unit = adept }},
    } };
    try expectEqual(.target_illegal, (try s.command(0, aimless)).rejected);
    const both: engine.Command = .{ .ability_input = .{ .decline = true, .path = named } };
    try expectEqual(.end_illegal, (try s.command(0, both)).rejected);
    const elsewhere: engine.Command = .{ .ability_input = .{ .path = .{ .to = at(2100, 1000) } } };
    try expectEqual(.end_illegal, (try s.command(0, elsewhere)).rejected);
    const answer: engine.Command = .{ .ability_input = .{ .path = named } };
    try expect((try s.command(0, answer)) == .accepted);
    try expectEqual(at(2000, 1000), positionOf(&s, adept));
    try expectEqual(at(2000, 1200), unitOf(&s, adept).models[1].position);
}

test "Psionic Transfer refuses an answer with a point far off the battlefield" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const adept = try put(&s, 0, .adept, &.{}, &.{ at(1000, 1000), at(1000, 1200) });
    _ = try put(&s, 1, .marine, &.{}, &.{at(4000, 2500)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    try useTransfer(&s, adept, at(2000, 1000));
    try expect((try s.command(0, .{ .hold = .{ .unit = adept } })) == .accepted);
    try passToRoundEnd(&s);
    const centre = at(2000, 1000);
    const far = at(std.math.maxInt(i32), std.math.minInt(i32));
    const aimed_far: engine.Command = .{ .ability_input = .{ .path = .{ .to = far } } };
    try expectEqual(.end_illegal, (try s.command(0, aimed_far)).rejected);
    const routed: engine.Command = .{ .ability_input = .{
        .path = .{ .to = centre, .waypoints = &.{far} },
    } };
    try expectEqual(.end_illegal, (try s.command(0, routed)).rejected);
    const followed: engine.Command = .{ .ability_input = .{
        .path = .{ .to = centre, .followers = &.{far} },
    } };
    try expectEqual(.end_illegal, (try s.command(0, followed)).rejected);
}

fn offered(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !bool {
    const listed = try engine.query.usableAbilities(s.arena.allocator(), &s.state.public, unit);
    for (listed) |option| {
        if (option.ability == ability) return true;
    }
    return false;
}

test "Blink, Phase and Void Blink: listed by what no path changes" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, &.{}, &.{at(500, 500)});
    const zeratul = try put(&s, 0, .zeratul, &.{}, &.{at(1000, 1000)});
    const engaged = try put(&s, 0, .zeratul, &.{}, &.{at(2000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(2150, 1000)});
    try deal(&s, 0, &.{ templar_caste, warp_prism });
    try turn(&s, .movement, 0);
    try expect(try offered(&s, stalker, .blink));
    try expect(try offered(&s, stalker, .phase));
    try turn(&s, .assault, 0);
    try expect(try offered(&s, zeratul, .void_blink));
    try expect(!try offered(&s, engaged, .void_blink));
}

fn precisionOf(s: *GameScenario, attacker: engine.UnitId, target: engine.UnitId) !?u8 {
    const reader = s.reader();
    const carried = engine.loadout.loadout(reader.profile(attacker), &.{}, 1);
    const stats = try engine.characteristics.weapon(
        &reader,
        attacker,
        &carried.weapons[0],
        target,
    );
    for (stats.keywords) |keyword| {
        if (keyword == .precision) return keyword.precision;
    }
    return null;
}

test "Psionic Presence: PRECISION (1) against Enemy Units Within 4\" of the Shade" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const adept = try put(&s, 0, .adept, &.{}, &.{at(1000, 1000)});
    const friend = try put(&s, 0, .zealot, &.{}, &.{at(1000, 2000)});
    const near = try put(&s, 1, .marine, &.{}, &.{at(2300, 1000)});
    const far = try put(&s, 1, .marine, &.{}, &.{at(3500, 1000)});
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    try expectEqual(null, try precisionOf(&s, friend, near));
    try useTransfer(&s, adept, at(2000, 1000));
    try expectEqual(1, try precisionOf(&s, friend, near));
    try expectEqual(1, try precisionOf(&s, adept, near));
    try expectEqual(null, try precisionOf(&s, friend, far));
    // An enemy of the Shade's owner gains nothing.
    try expectEqual(null, try precisionOf(&s, near, friend));
}

test "Nerazim Farsight: Enemy Units Within 6\" of the Shade lose HIDDEN" {
    sizeTokens();
    defer engine.abilities.sizeTokensForTest(null);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const watchers = try put(&s, 0, .nerazim_watchers, &.{}, &.{at(500, 1000)});
    const near = try put(&s, 1, .marine, &.{}, &.{at(2100, 1000)});
    const far = try put(&s, 1, .marine, &.{}, &.{at(3500, 1000)});
    try hide(&s, near);
    try hide(&s, far);
    try deal(&s, 0, &.{templar_caste});
    try turn(&s, .movement, 0);
    try useTransfer(&s, watchers, at(1600, 1000));
    try expect(!hidden(&s, near));
    try expect(hidden(&s, far));
}
