//! Game tests: the abilities of `abilities/protoss/zeratul.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const protoss_support = @import("protoss_support.zig");
const Shot = protoss_support.Shot;
const aimed = protoss_support.aimed;
const keywordsOf = protoss_support.keywordsOf;
const kit_cards = protoss_support.kit_cards;
const open_ground = protoss_support.open_ground;
const positionOf = protoss_support.positionOf;
const templar_caste = protoss_support.templar_caste;
const token_radius = protoss_support.token_radius;
const valueOf = protoss_support.valueOf;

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

test "Prophetic Vision: Evade is 4+ against this attack" {
    var shot = try Shot.init(.zeratul, &.{}, .marine);
    defer shot.deinit();
    try shot.s.apply(.{ .status_changed = .{
        .unit = Shot.target,
        .status = .hidden,
        .on = true,
    } });
    // Within the 4 inches a HIDDEN Unit can be targeted from.
    try shot.s.place(shot.attacker, &.{ at(1300, 1000), at(1300, 1100), at(1300, 900) });
    try shot.fire(0);
    try expect((try shot.react(Shot.target, .prophetic_vision)) == .accepted);
    try shot.declineAll();
    try expectEqual(4, shot.targetNumberOf(.evade).?);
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

test "Sentenced to Death: Zeratul's close combat gains CRITICAL HIT (2) on the chosen enemy" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    const friend = try s.put(0, .zealot, .{ .at = &.{at(1000, 1500)} });
    const sentenced = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    const spared = try s.put(1, .marine, .{ .at = &.{at(3500, 1500)} });
    try s.deal(0, kit_cards);
    try s.activation(.movement, 0);

    const own = try s.use(.{
        .unit = zeratul,
        .ability = .sentenced_to_death,
        .targets = &.{.{ .unit = friend }},
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, own.rejected);
    const chosen: []const engine.Target = &.{.{ .unit = sentenced }};
    try expect((try s.use(.{
        .unit = zeratul,
        .ability = .sentenced_to_death,
        .targets = chosen,
        .payment = &.{0},
    })) == .accepted);

    const blade = data.units[@backingInt(data.UnitProfileId.zeratul)].weapons;
    var checked: u8 = 0;
    for (blade) |weapon| {
        const against = valueOf(try keywordsOf(&s, zeratul, weapon.id, sentenced), .critical_hit);
        const other = valueOf(try keywordsOf(&s, zeratul, weapon.id, spared), .critical_hit);
        if (weapon.phase != .combat) continue;
        checked += 1;
        try expectEqual(2, against);
        try expect(other == null or other.? < 2);
    }
    try expect(checked > 0);
}

test "Sentenced to Death is refused on a HIDDEN enemy beyond 4 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    const hidden = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try s.apply(.{ .status_changed = .{ .unit = hidden, .status = .hidden, .on = true } });
    try s.deal(0, kit_cards);
    try s.activation(.movement, 0);

    const refused = try s.use(.{
        .unit = zeratul,
        .ability = .sentenced_to_death,
        .targets = &.{.{ .unit = hidden }},
        .payment = &.{0},
    });
    try expectEqual(.target_not_visible, refused.rejected);
}

test "Shadow Strike: every Engaged enemy suffers HITS 4 (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    const left = try s.put(1, .marauder, .{ .at = &.{at(850, 1000)} });
    const right = try s.put(1, .marauder, .{ .at = &.{at(1150, 1000)} });
    const clear = try s.put(1, .marauder, .{ .at = &.{at(2000, 1000)} });
    try s.deal(0, kit_cards);
    try s.activation(.combat, 0);
    try s.forceDice(&.{ 1, 1, 1, 1, 1, 1, 1, 1 });

    try expect((try s.use(.{
        .unit = zeratul,
        .ability = .shadow_strike,
        .payment = &.{0},
    })) == .accepted);
    try expectEqual(4, s.unitOf(left).damage);
    try expectEqual(4, s.unitOf(right).damage);
    try expectEqual(0, s.unitOf(clear).damage);
}

test "Shadow Strike is refused with no enemy Engaged" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marauder, .{ .at = &.{at(2000, 1000)} });
    try s.deal(0, kit_cards);
    // As after an attack that left nothing Engaged: an unengaged Unit cannot even activate.
    try s.phase(1, .combat);
    try s.apply(.{ .unit_activated = .{ .unit = zeratul } });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = zeratul, .stage = .after_action } });

    const refused = try s.use(.{ .unit = zeratul, .ability = .shadow_strike, .payment = &.{0} });
    try expectEqual(.unit_not_engaged, refused.rejected);
}
