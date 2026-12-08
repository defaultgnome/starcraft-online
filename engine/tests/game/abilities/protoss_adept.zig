//! Game tests: the abilities of `abilities/protoss/adept.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const protoss_support = @import("protoss_support.zig");
const aimed = protoss_support.aimed;
const beginBoostTurn = protoss_support.beginBoostTurn;
const hidden = protoss_support.hidden;
const hide = protoss_support.hide;
const open_ground = protoss_support.open_ground;
const positionOf = protoss_support.positionOf;
const statsOf = protoss_support.statsOf;
const templar_caste = protoss_support.templar_caste;
const token_radius = protoss_support.token_radius;
const tokensOf = protoss_support.tokensOf;

fn useTransfer(s: *GameScenario, adept: engine.UnitId, to: Point) !void {
    const used = try aimed(s, .{
        .unit = adept,
        .ability = .psionic_transfer,
        .payment = &.{0},
    }, &.{to});
    try expect((try s.use(used)) == .accepted);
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

test "Resonating Glaives: the Glaive Cannon gains BUFF RoA (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const adept = try s.put(0, .adept, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.resonating_glaives},
    });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1600, 1000)} });
    try beginBoostTurn(&s, .assault, 0);

    const strike = try statsOf(&s, adept, .strike, enemy);
    const result = try s.command(0, .{ .use_ability = .{
        .unit = adept,
        .owner = .{ .unit = adept },
        .ability = .resonating_glaives,
        .targets = &.{},
        .payment = &.{0},
    } });
    try expect(result == .accepted);
    try expectEqual(3, (try statsOf(&s, adept, .glaive_cannon, enemy)).rate_of_attack);
    const after = try statsOf(&s, adept, .strike, enemy);
    try expectEqual(strike.rate_of_attack, after.rate_of_attack);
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
