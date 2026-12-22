//! Game tests: the abilities of `abilities/protoss/tassadar.zig`.

const std = @import("std");
const data = @import("data");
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

/// A quarter turn: the wall lies along the y axis.
const quarter = 16;

test "R-195 Force Wall: each wall is the 100 x 40 mm oval, set at its own facing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} },
        &.{ at(1000, 1500), at(1500, 1000) },
    );
    used.facings = &.{ 0, quarter };
    try expect((try s.use(used)) == .accepted);
    const walls = tokensOf(&s);
    try expectEqual(2, walls.len);
    for (walls) |set| {
        try expectEqual(79, set.circle.radius);
        try expectEqual(118, set.circle.half_spine);
    }
    try expectEqual(0, walls[0].circle.facing);
    try expectEqual(quarter, walls[1].circle.facing);
}

test "R-195 Force Wall: a missing facing is 0, and one entry turns only the first wall" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} },
        &.{ at(1000, 1500), at(1500, 1000) },
    );
    used.facings = &.{quarter};
    try expect((try s.use(used)) == .accepted);
    try expectEqual(quarter, tokensOf(&s)[0].circle.facing);
    try expectEqual(0, tokensOf(&s)[1].circle.facing);
}

test "R-195 Force Wall: a wall turned to fit between two Models, refused unturned" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(800, 1500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1200, 1500)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} },
        &.{ at(1000, 1500), at(1500, 1000) },
    );
    try expectEqual(.end_illegal, (try s.use(used)).rejected);
    used.facings = &.{quarter};
    try expect((try s.use(used)) == .accepted);
}

test "R-195 Force Wall: walls that overlap lying down are set standing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    // 250 apart along x: lying along x they cross, standing along y they clear each other.
    var used = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} },
        &.{ at(1000, 1500), at(1250, 1500) },
    );
    try expectEqual(.end_illegal, (try s.use(used)).rejected);
    used.facings = &.{ quarter, quarter };
    try expect((try s.use(used)) == .accepted);
}

test "R-195 Force Wall: a tip past the table edge is refused, and turned it is set" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(400, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} },
        &.{ at(150, 1500), at(400, 1500) },
    );
    try expectEqual(.end_illegal, (try s.use(used)).rejected);
    used.facings = &.{ quarter, quarter };
    try expect((try s.use(used)) == .accepted);
}

test "R-195 Telekinetic Push: more facings than walls is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{ templar_caste, templar_caste });
    try s.activation(.movement, 0);
    const walls = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} },
        &.{ at(1200, 1500), at(1500, 1000) },
    );
    try expect((try s.use(walls)) == .accepted);
    try s.activation(.assault, 0);
    var push = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .telekinetic_push, .payment = &.{1} },
        &.{ at(1200, 1900), at(1500, 900) },
    );
    push.facings = &.{ quarter, quarter, quarter };
    try expectEqual(.target_illegal, (try s.use(push)).rejected);
    try expectEqual(0, tokensOf(&s)[0].circle.facing);
}

test "R-195 Force Wall: more facings than points is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} },
        &.{ at(1000, 1500), at(1500, 1000) },
    );
    used.facings = &.{ 0, 0, 0 };
    try expectEqual(.target_illegal, (try s.use(used)).rejected);
    try expectEqual(0, tokensOf(&s).len);
}

test "R-195 Telekinetic Push: turns one wall and keeps the other's facing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{ templar_caste, templar_caste });
    try s.activation(.movement, 0);
    var walls = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} },
        &.{ at(1200, 1500), at(1500, 1000) },
    );
    walls.facings = &.{ 0, 8 };
    try expect((try s.use(walls)) == .accepted);
    try s.activation(.assault, 0);
    var push = try aimed(
        &s,
        GameScenario.Use{ .unit = tassadar, .ability = .telekinetic_push, .payment = &.{1} },
        &.{ at(1200, 1900), at(1500, 900) },
    );
    // Only the first wall is named: it turns; the second keeps its 8.
    push.facings = &.{quarter};
    try expect((try s.use(push)) == .accepted);
    try expectEqual(at(1200, 1900), tokensOf(&s)[0].circle.centre);
    try expectEqual(quarter, tokensOf(&s)[0].circle.facing);
    try expectEqual(at(1500, 900), tokensOf(&s)[1].circle.centre);
    try expectEqual(8, tokensOf(&s)[1].circle.facing);
}

test "R-195 Force Field: a round token ignores facing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sentry = try s.put(0, .sentry, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = try aimed(
        &s,
        GameScenario.Use{ .unit = sentry, .ability = .force_field, .payment = &.{0} },
        &.{at(1000, 1500)},
    );
    used.facings = &.{quarter};
    try expect((try s.use(used)) == .accepted);
    try expectEqual(0, tokensOf(&s)[0].circle.facing);
    try expectEqual(0, tokensOf(&s)[0].circle.half_spine);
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

fn cellNear(shading: engine.query.Shading, x: i32, y: i32) u8 {
    const step: i32 = @intCast(shading.step);
    const column: usize = @intCast(@divFloor(x - shading.first.x, step));
    const row: usize = @intCast(@divFloor(y - shading.first.y, step));
    return shading.cells[row * shading.columns + column];
}

fn shadedBy(
    s: *GameScenario,
    ability: data.AbilityId,
    tassadar: engine.UnitId,
    set: []const engine.Target,
) !engine.query.Shading {
    return engine.query.pointTargets(s.arena.allocator(), s.view(), .{
        .unit = tassadar,
        .owner = .{ .unit = tassadar },
        .ability = ability,
        .targets = set,
    });
}

test "Force Wall: the ground it may go is shaded before the first wall is set" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const none = try shadedBy(&s, .force_wall, tassadar, &.{});
    try expectEqual('#', cellNear(none, 1000, 1500));
    try expectEqual('.', cellNear(none, 1000, 3000));
    // Two walls set: a third point is refused, so nothing is shaded.
    const set: [2]engine.Target = .{ .{ .point = at(1000, 1500) }, .{ .point = at(1500, 1000) } };
    const full = try shadedBy(&s, .force_wall, tassadar, &set);
    try expectEqual('.', cellNear(full, 1000, 1700));
    // One point alone is still no use.
    const base = GameScenario.Use{ .unit = tassadar, .ability = .force_wall, .payment = &.{0} };
    const one = try aimed(&s, base, &.{at(1000, 1500)});
    try expectEqual(.target_illegal, (try s.use(one)).rejected);
}

test "Telekinetic Push: the ground a wall may go is shaded before the first is aimed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try s.put(0, .tassadar, .{ .at = &.{at(1000, 1000)} });
    try wall(&s, 1, 0, at(1000, 1500));
    try wall(&s, 2, 0, at(1500, 1000));
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    const none = try shadedBy(&s, .telekinetic_push, tassadar, &.{});
    try expectEqual('#', cellNear(none, 1000, 1800));
}
