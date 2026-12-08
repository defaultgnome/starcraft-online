//! Game tests: the abilities of `abilities/protoss/psionic_spells.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

const templar_caste: engine.CardState = .{ .card = .{ .faction = .templar_caste } };
const warp_prism: engine.CardState = .{ .card = .{ .tactical = .warp_prism } };

/// Stands in for the token sizes the data does not give (#22, D13).
const token_radius = 50;

fn positionOf(s: *const GameScenario, id: engine.UnitId) Point {
    return s.unitOf(id).models[0].position;
}

test "Blink: PLACE (6), never Within Engagement Range" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = GameScenario.Use{ .unit = stalker, .ability = .blink, .payment = &.{0} };
    try expectEqual(.end_illegal, (try s.use(used)).rejected);
    used.path = .{ .to = at(1900, 1000) };
    try expectEqual(.target_out_of_range, (try s.use(used)).rejected);
    // A Stalker's Base is far enough from there to be within 6", but not clear of the Marine.
    used.path = .{ .to = at(1400, 1000) };
    try expect((try s.use(used)) == .accepted);
    try expectEqual(at(1400, 1000), positionOf(&s, stalker));
}

test "Blink: refused into Engagement Range even in the Assault Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1700, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = GameScenario.Use{ .unit = stalker, .ability = .blink, .payment = &.{0} };
    used.path = .{ .to = at(1550, 1000) };
    try expectEqual(.end_illegal, (try s.use(used)).rejected);
}

test "Void Blink: PLACE (6) only while Unengaged, and may engage in Assault" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1700, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.assault, 0);
    var used = GameScenario.Use{ .unit = zeratul, .ability = .void_blink, .payment = &.{0} };
    used.path = .{ .to = at(1550, 1000) };
    try expect((try s.use(used)) == .accepted);
    try expectEqual(at(1550, 1000), positionOf(&s, zeratul));
}

test "Void Blink: an Engaged Zeratul is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.assault, 0);
    var used = GameScenario.Use{ .unit = zeratul, .ability = .void_blink, .payment = &.{0} };
    used.path = .{ .to = at(600, 1000) };
    try expectEqual(.unit_engaged, (try s.use(used)).rejected);
}

test "Phase: the active Unit resolves PLACE (3)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{warp_prism});
    try s.activation(.movement, 0);
    var used = GameScenario.Use{ .unit = zealot, .ability = .phase, .owner = .{ .card = 0 } };
    used.path = .{ .to = at(1500, 1000) };
    try expectEqual(.target_out_of_range, (try s.use(used)).rejected);
    used.path = .{ .to = at(1300, 1000) };
    try expect((try s.use(used)) == .accepted);
    try expectEqual(at(1300, 1000), positionOf(&s, zealot));
}

fn aimed(
    s: *GameScenario,
    used: GameScenario.Use,
    points: []const Point,
) !GameScenario.Use {
    const targets = try s.arena.allocator().alloc(engine.Target, points.len);
    for (targets, points) |*target, point| target.* = .{ .point = point };
    var named = used;
    named.targets = targets;
    return named;
}

fn tokensOf(s: *const GameScenario) []const engine.Token {
    return s.view().tokens;
}

test "Force Field: one token Within 8\" in an unoccupied space" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const sentry = try s.put(0, .sentry, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1500, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const base = GameScenario.Use{ .unit = sentry, .ability = .force_field, .payment = &.{0} };
    const occupied = try aimed(&s, base, &.{at(1500, 1000)});
    try expectEqual(.end_illegal, (try s.use(occupied)).rejected);
    const far = try aimed(&s, base, &.{at(2200, 1000)});
    try expectEqual(.target_out_of_range, (try s.use(far)).rejected);
    try expect((try s.use(try aimed(&s, base, &.{at(1000, 1500)}))) == .accepted);
    try expectEqual(1, tokensOf(&s).len);
    try expectEqual(.force_field, tokensOf(&s)[0].kind);
}

test "Solid-Field Projectors: sets a Force Field token" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const upgrades: []const data.UpgradeId = &.{.solid_field_projectors};
    const sentry = try s.put(0, .sentry, .{ .at = &.{at(1000, 1000)}, .upgrades = upgrades });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const used = try aimed(&s, .{
        .unit = sentry,
        .ability = .solid_field_projectors,
        .payment = &.{0},
    }, &.{at(1000, 1500)});
    try expect((try s.use(used)) == .accepted);
    try expectEqual(.force_field, tokensOf(&s)[0].kind);
}

test "Force Wall: two tokens Wholly Within 8\", not on each other" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const base = GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} };
    const one = try aimed(&s, base, &.{at(1000, 1500)});
    try expectEqual(.target_illegal, (try s.use(one)).rejected);
    const stacked = try aimed(&s, base, &.{ at(1000, 1500), at(1050, 1500) });
    try expectEqual(.end_illegal, (try s.use(stacked)).rejected);
    // Within 8" but not wholly.
    const partly = try aimed(&s, base, &.{ at(1000, 1500), at(1900, 1000) });
    try expectEqual(.target_out_of_range, (try s.use(partly)).rejected);
    const used = try aimed(&s, base, &.{ at(1000, 1500), at(1500, 1000) });
    try expect((try s.use(used)) == .accepted);
    try expectEqual(2, tokensOf(&s).len);
    try expectEqual(.force_wall, tokensOf(&s)[1].kind);
    try expect(tokensOf(&s)[0].id != tokensOf(&s)[1].id);
}

test "R-149 Telekinetic Push: each Force Wall moves Wholly Within 6\", onto no Model" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1800, 1500)} });
    try s.deal(0, &.{ templar_caste, templar_caste });
    try s.activation(.movement, 0);
    const walls = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} },
        &.{ at(1200, 1500), at(1500, 1000) },
    );
    try expect((try s.use(walls)) == .accepted);
    try s.activation(.assault, 0);
    var push = GameScenario.Use{ .unit = tassadar, .ability = .telekinetic_push, .payment = &.{0} };
    push.payment = &.{1};
    const one = try aimed(&s, push, &.{at(1200, 1900)});
    try expectEqual(.target_illegal, (try s.use(one)).rejected);
    const far = try aimed(&s, push, &.{ at(1200, 2200), at(1500, 900) });
    try expectEqual(.target_out_of_range, (try s.use(far)).rejected);
    const under = try aimed(&s, push, &.{ at(1800, 1500), at(1500, 900) });
    try expectEqual(.end_illegal, (try s.use(under)).rejected);
    const used = try aimed(&s, push, &.{ at(1200, 1900), at(1500, 900) });
    try expect((try s.use(used)) == .accepted);
    try expectEqual(at(1200, 1900), tokensOf(&s)[0].circle.centre);
    try expectEqual(at(1500, 900), tokensOf(&s)[1].circle.centre);
}

test "Void Prison: Enemy Units Within 2\" of the indicator suffer DEBUFF Speed (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    const near = try s.put(1, .marine, .{ .at = &.{at(1700, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(2400, 1000)} });
    const friend = try s.put(0, .zealot, .{ .at = &.{at(1500, 1200)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const reader = s.reader();
    const speed = engine.rules.characteristics.speed;
    const printed = speed(&reader, near).?;
    const friendly = speed(&reader, friend).?;
    const used = try aimed(&s, .{
        .unit = zeratul,
        .ability = .void_prison,
        .payment = &.{0},
    }, &.{at(1500, 1000)});
    try expect((try s.use(used)) == .accepted);
    const after = s.reader();
    try expectEqual(printed - 2, speed(&after, near).?);
    try expectEqual(printed, speed(&after, far).?);
    try expectEqual(friendly, speed(&after, friend).?);
}

/// The Attack Dice one Marine's rifle would roll against `target`.
fn rangedDice(s: *GameScenario, attacker: engine.UnitId, target: engine.UnitId) !u16 {
    for (try s.validTargets(attacker, 0)) |option| {
        if (option.unit == target) return option.dice;
    }
    return error.NotATarget;
}

test "Guardian Shield: one die fewer against a Friendly Unit Within 4\"" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sentry = try s.put(0, .sentry, .{ .at = &.{at(1000, 1000)} });
    const near = try s.put(0, .zealot, .{ .at = &.{at(1400, 1000)} });
    const far = try s.put(0, .zealot, .{ .at = &.{at(2400, 1000)} });
    const marine = try s.put(1, .marine, .{ .at = &.{at(1800, 1500)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const dice = try rangedDice(&s, marine, near);
    try expect((try s.use(.{
        .unit = sentry,
        .ability = .guardian_shield,
        .payment = &.{0},
    })) == .accepted);
    try expectEqual(dice - 1, try rangedDice(&s, marine, near));
    try expectEqual(dice - 1, try rangedDice(&s, marine, sentry));
    try expectEqual(dice, try rangedDice(&s, marine, far));
}

fn hide(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = .hidden, .on = true } });
}

fn hidden(s: *const GameScenario, unit: engine.UnitId) bool {
    return s.unitOf(unit).statuses.hidden;
}

test "Surveillance: Enemy Units Within 6\" of the indicator lose HIDDEN" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(500, 500)} });
    const near = try s.put(1, .marine, .{ .at = &.{at(2000, 1500)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(3500, 1500)} });
    try hide(&s, near);
    try hide(&s, far);
    try s.deal(0, &.{.{ .card = .{ .tactical = .observer } }});
    try s.activation(.movement, 0);
    const used = try aimed(&s, .{ .unit = zealot, .ability = .surveillance, .owner = .{
        .card = 0,
    } }, &.{at(2500, 1500)});
    try expect((try s.use(used)) == .accepted);
    try expect(!hidden(&s, near));
    try expect(hidden(&s, far));
}

test "R-124 Mass Recall: Friendly Protoss Units with a Model Within 6\" return to Reserves" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(2400, 1500), at(2900, 1500) } });
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(500, 500)} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(2000, 1700)} });
    const enemy = try s.put(1, .zealot, .{ .at = &.{at(2000, 1300)} });
    try s.deal(0, &.{.{ .card = .{ .faction = .daelaam } }});
    try s.activation(.movement, 0);
    const used = try aimed(&s, .{ .unit = stalker, .ability = .mass_recall, .owner = .{
        .card = 0,
    } }, &.{at(2000, 1500)});
    try expect((try s.use(used)) == .accepted);
    try expect(!s.unitOf(zealots).onBattlefield());
    try expect(s.unitOf(stalker).onBattlefield());
    try expect(s.unitOf(marine).onBattlefield());
    try expect(s.unitOf(enemy).onBattlefield());
}

test "Strategic Recall: the active Unengaged Ground Unit returns instead of an action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    const other = try s.put(0, .zealot, .{ .at = &.{at(2000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2150, 1000)} });
    try s.deal(0, &.{.{ .card = .{ .tactical = .nexus } }});
    try s.activation(.movement, 0);
    const engaged = GameScenario.Use{ .unit = other, .ability = .strategic_recall, .owner = .{
        .card = 0,
    } };
    try expectEqual(.unit_engaged, (try s.use(engaged)).rejected);
    try expect((try s.use(.{
        .unit = zealot,
        .ability = .strategic_recall,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expect(!s.unitOf(zealot).onBattlefield());
    // The Activation is over.
    try expectEqual(.movement, s.unitOf(zealot).activated_in.?);
}

fn useTransfer(s: *GameScenario, adept: engine.UnitId, to: Point) !void {
    const used = try aimed(s, .{
        .unit = adept,
        .ability = .psionic_transfer,
        .payment = &.{0},
    }, &.{to});
    try expect((try s.use(used)) == .accepted);
}

test "Psionic Transfer: a Shade Wholly Within 12\", with DISPLACEMENT" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const adept = try s.put(0, .adept, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const far = try aimed(&s, .{
        .unit = adept,
        .ability = .psionic_transfer,
        .payment = &.{0},
    }, &.{at(2300, 1000)});
    try expectEqual(.target_out_of_range, (try s.use(far)).rejected);
    // Not asked to be unoccupied.
    try useTransfer(&s, adept, at(2000, 1000));
    try expectEqual(.shade, tokensOf(&s)[0].kind);
    try expect(tokensOf(&s)[0].displacement);
    try expectEqual(adept, tokensOf(&s)[0].from_unit.?);
}

/// Both players Pass out of the Phases until the End of the Round asks for input.
fn passToRoundEnd(s: *GameScenario) !void {
    for (0..16) |_| {
        const top = s.view().decisionTop().?;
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
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const adept = try s.put(0, .adept, .{ .at = &.{ at(1000, 1000), at(1000, 1200) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2500)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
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
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const adept = try s.put(0, .adept, .{ .at = &.{ at(1000, 1000), at(1000, 1200) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2500)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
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
    try expectEqual(at(2000, 1200), s.unitOf(adept).models[1].position);
}

test "Psionic Transfer refuses an answer with a point far off the battlefield" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const adept = try s.put(0, .adept, .{ .at = &.{ at(1000, 1000), at(1000, 1200) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2500)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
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
    const listed = try engine.query.usableAbilities(s.arena.allocator(), s.view(), unit);
    for (listed) |option| {
        if (option.ability == ability) return true;
    }
    return false;
}

test "Blink, Phase and Void Blink: listed by what no path changes" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(500, 500)} });
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    const engaged = try s.put(0, .zeratul, .{ .at = &.{at(2000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2150, 1000)} });
    try s.deal(0, &.{ templar_caste, warp_prism });
    try s.activation(.movement, 0);
    try expect(try offered(&s, stalker, .blink));
    try expect(try offered(&s, stalker, .phase));
    try s.activation(.assault, 0);
    try expect(try offered(&s, zeratul, .void_blink));
    try expect(!try offered(&s, engaged, .void_blink));
}

fn precisionOf(s: *GameScenario, attacker: engine.UnitId, target: engine.UnitId) !?u8 {
    const reader = s.reader();
    const carried = engine.rules.loadout.loadout(reader.profile(attacker), &.{}, 1);
    const stats = try engine.rules.characteristics.weapon(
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
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const adept = try s.put(0, .adept, .{ .at = &.{at(1000, 1000)} });
    const friend = try s.put(0, .zealot, .{ .at = &.{at(1000, 2000)} });
    const near = try s.put(1, .marine, .{ .at = &.{at(2300, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    try expectEqual(null, try precisionOf(&s, friend, near));
    try useTransfer(&s, adept, at(2000, 1000));
    try expectEqual(1, try precisionOf(&s, friend, near));
    try expectEqual(1, try precisionOf(&s, adept, near));
    try expectEqual(null, try precisionOf(&s, friend, far));
    // An enemy of the Shade's owner gains nothing.
    try expectEqual(null, try precisionOf(&s, near, friend));
}

test "Nerazim Farsight: Enemy Units Within 6\" of the Shade lose HIDDEN" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const watchers = try s.put(0, .nerazim_watchers, .{ .at = &.{at(500, 1000)} });
    const near = try s.put(1, .marine, .{ .at = &.{at(2100, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    try hide(&s, near);
    try hide(&s, far);
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    try useTransfer(&s, watchers, at(1600, 1000));
    try expect(!hidden(&s, near));
    try expect(hidden(&s, far));
}

test "Force Field at the data's sizes: the token keeps clear of the Sentry's Base" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.dataBaseSizes();
    const sentry = try s.put(0, .sentry, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const base = GameScenario.Use{ .unit = sentry, .ability = .force_field, .payment = &.{0} };
    // Radii of 98 (50 mm) and 157 (80 mm).
    const on_sentry = try aimed(&s, base, &.{at(1000, 1250)});
    try expectEqual(.end_illegal, (try s.use(on_sentry)).rejected);
    try expect((try s.use(try aimed(&s, base, &.{at(1000, 1260)}))) == .accepted);
    try expectEqual(157, tokensOf(&s)[0].circle.radius);
}

test "Psionic Transfer at the data's sizes: a 40 mm Shade Wholly Within 12\"" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.dataBaseSizes();
    const adept = try s.put(0, .adept, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const base = GameScenario.Use{ .unit = adept, .ability = .psionic_transfer, .payment = &.{0} };
    const far = try aimed(&s, base, &.{at(2201, 1000)});
    try expectEqual(.target_out_of_range, (try s.use(far)).rejected);
    try useTransfer(&s, adept, at(2200, 1000));
    try expectEqual(79, tokensOf(&s)[0].circle.radius);
}
