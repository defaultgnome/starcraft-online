//! Game tests: the abilities of `abilities/protoss/tassadar.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const protoss_support = @import("protoss_support.zig");
const aimed = protoss_support.aimed;
const exhausted = protoss_support.exhausted;
const open_ground = protoss_support.open_ground;
const templar_caste = protoss_support.templar_caste;
const token_radius = protoss_support.token_radius;
const tokensOf = protoss_support.tokensOf;

fn wall(s: *GameScenario, id: u16, owner: engine.PlayerId, centre: Point) !void {
    try s.apply(.{ .token_added = .{
        .id = id,
        .kind = .force_wall,
        .owner = owner,
        .from_unit = null,
        .circle = .{ .centre = centre, .radius = 50 },
    } });
}

fn psiLightning(s: *GameScenario, tassadar: engine.UnitId) !engine.StepResult {
    return s.command(0, .{ .use_ability = .{
        .unit = tassadar,
        .owner = .{ .unit = tassadar },
        .ability = .psi_lightning,
        .targets = &.{},
        .payment = &.{},
    } });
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

test "Psi Lightning: each Unit Within 2 inches of a friendly Force Wall suffers 1 Damage" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(500, 500)} });
    const friend = try s.put(0, .zealot, .{ .at = &.{at(2000, 1150)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(2000, 850)} });
    const far = try s.put(1, .marauder, .{ .at = &.{at(3500, 1000)} });
    try s.activation(.assault, 0);

    // An enemy's Force Wall is not a friendly one.
    try wall(&s, 1, 1, at(3500, 1100));
    try expectEqual(.target_illegal, (try psiLightning(&s, tassadar)).rejected);
    // Two walls near the same Units hurt them once.
    try wall(&s, 2, 0, at(2000, 1000));
    try wall(&s, 3, 0, at(2100, 1000));
    try expect((try psiLightning(&s, tassadar)) == .accepted);
    try expectEqual(1, s.unitOf(friend).damage);
    try expectEqual(1, s.unitOf(enemy).damage);
    try expectEqual(0, s.unitOf(far).damage);
    try expectEqual(0, s.unitOf(tassadar).damage);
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
