//! Game tests: the abilities of `abilities/terran/firebat.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const data = @import("data");
const terran_support = @import("terran_support.zig");
const accepted = terran_support.accepted;
const command_post = terran_support.command_post;
const open_ground = terran_support.open_ground;
const rolled = terran_support.rolled;
const sixes = terran_support.sixes;

/// A 28 mm token.
const wall_radius = 55;

/// A Firebat with Incinerator Gauntlets at (1000, 1000), its Fire Wall at (2000, 1000).
const Wall = struct {
    s: GameScenario,
    firebat: engine.UnitId,

    fn init() !Wall {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const firebat = try s.put(0, .firebat, .{
            .at = &.{at(1000, 1000)},
            .upgrades = &.{.incinerator_gauntlets},
        });
        try s.apply(.{ .token_added = .{
            .id = s.view().token_id_next,
            .kind = .fire_wall,
            .owner = 0,
            .from_unit = firebat,
            .circle = .{ .centre = at(2000, 1000), .radius = wall_radius },
            .ability = .incinerator_gauntlets,
        } });
        return .{ .s = s, .firebat = firebat };
    }

    fn standing(w: *const Wall) usize {
        return w.s.view().tokens.len;
    }
};

fn move(
    s: *GameScenario,
    player: engine.PlayerId,
    unit: engine.UnitId,
    to: Point,
) ![]const engine.Event {
    return accepted(s, player, .{ .move = .{ .unit = unit, .to = to } });
}

fn gauntlets(s: *GameScenario, firebat: engine.UnitId, to: Point) !engine.StepResult {
    return s.use(.{
        .unit = firebat,
        .ability = .incinerator_gauntlets,
        .payment = &.{0},
        .targets = &.{.{ .point = to }},
    });
}

test "Incinerator Gauntlets: a Fire Wall within 4 inches in unoccupied space" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const firebat = try s.put(0, .firebat, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.incinerator_gauntlets},
    });
    _ = try s.put(1, .marine, .{ .at = &.{at(1600, 1000)} });
    try s.deal(0, &.{command_post});
    try s.activation(.movement, 0);
    try expect((try gauntlets(&s, firebat, at(1300, 1300))) == .accepted);
    try expectEqual(1, s.view().tokens.len);
    try expectEqual(.fire_wall, s.view().tokens[0].kind);
}

test "Incinerator Gauntlets: not 5 inches away, nor on a Model" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const firebat = try s.put(0, .firebat, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.incinerator_gauntlets},
    });
    _ = try s.put(1, .marine, .{ .at = &.{at(1600, 1000)} });
    try s.deal(0, &.{command_post});
    try s.activation(.movement, 0);
    const far = try gauntlets(&s, firebat, at(1700, 1300));
    try expectEqual(.target_out_of_range, far.rejected);
    const occupied = try gauntlets(&s, firebat, at(1600, 1000));
    try expectEqual(.end_illegal, occupied.rejected);
}

test "Fire Wall: an Enemy Move ending within 1 inch burns it" {
    var w = try Wall.init();
    defer w.s.deinit();
    const marine = try w.s.put(1, .marine, .{ .at = &.{at(2000, 1600)} });
    try w.s.activation(.movement, 1);
    const events = try move(&w.s, 1, marine, at(2000, 1200));
    try expectEqual(0, w.standing());
    try expectEqual(5, rolled(events, .armour));
}

test "Fire Wall: a Unit 2 inches away leaves it" {
    var w = try Wall.init();
    defer w.s.deinit();
    const marine = try w.s.put(1, .marine, .{ .at = &.{at(2000, 1700)} });
    try w.s.activation(.movement, 1);
    _ = try move(&w.s, 1, marine, at(2000, 1300));
    try expectEqual(1, w.standing());
}

test "Fire Wall: a Friendly Unit that passes through it burns too" {
    var w = try Wall.init();
    defer w.s.deinit();
    const marine = try w.s.put(0, .marine, .{ .at = &.{at(1700, 1000)} });
    try w.s.activation(.movement, 0);
    // From 1700 to 2300, 3 inches past it and clear of its 1 inch.
    const events = try move(&w.s, 0, marine, at(2300, 1000));
    try expectEqual(0, w.standing());
    try expectEqual(5, rolled(events, .armour));
}

test "Fire Wall: Hold beside it burns nothing" {
    var w = try Wall.init();
    defer w.s.deinit();
    const marine = try w.s.put(1, .marine, .{ .at = &.{at(2000, 1200)} });
    try w.s.activation(.movement, 1);
    const held = try w.s.command(1, .{ .hold = .{ .unit = marine } });
    try expect(held == .accepted);
    try expectEqual(1, w.standing());
}

test "Fire Wall: a Charge that ends beside it burns, and rolls no IMPACT" {
    var w = try Wall.init();
    defer w.s.deinit();
    // Zealots print IMPACT; the token lies on the way to the target.
    const zealot = try w.s.put(1, .zealot, .{ .at = &.{at(2000, 1700)} });
    const target = try w.s.put(0, .marine, .{ .at = &.{at(2000, 400)} });
    try w.s.activation(.assault, 1);
    try w.s.forceDice(&.{6});
    const targets = try w.s.arena.allocator().dupe(engine.UnitId, &.{target});
    _ = try accepted(&w.s, 1, .{ .declare_charge = .{ .unit = zealot, .targets = targets } });
    try w.s.forceDice(&sixes);
    const events = try accepted(&w.s, 1, .{ .charge_move = .{ .to = at(2000, 400 + 126) } });
    try expectEqual(0, w.standing());
    try expectEqual(5, rolled(events, .armour));
    try expectEqual(0, rolled(events, .impact));
}

const Flaming = struct {
    s: GameScenario,
    firebat: engine.UnitId,
    enemy: engine.UnitId,
    aimed: ?engine.ModelIndex = null,

    /// `firebats` Firebats in a row at x 1000; three Marines in a row from 1400, covered by a
    /// template pointed straight at them.
    fn init(firebats: usize, upgrades: []const data.UpgradeId) !Flaming {
        const row: []const Point = &.{ at(1400, 1500), at(1400, 1620), at(1600, 1500) };
        return initOn(open_ground, row, firebats, upgrades);
    }

    fn initOn(
        map: engine.Battlefield,
        enemy_at: []const Point,
        firebats: usize,
        upgrades: []const data.UpgradeId,
    ) !Flaming {
        var s = GameScenario.init(map);
        errdefer s.deinit();
        const positions = [_]Point{ at(1000, 1500), at(1000, 1700), at(1000, 1900) } ++
            [_]Point{ at(1000, 2100), at(1000, 2300) };
        const at_all = positions[0..firebats];
        const firebat = try s.put(0, .firebat, .{ .at = at_all, .upgrades = upgrades });
        const enemy = try s.put(1, .marine, .{ .at = enemy_at });
        try s.activation(.assault, 0);
        return .{ .s = s, .firebat = firebat, .enemy = enemy };
    }

    fn fire(f: *Flaming, flamers: []const engine.ModelIndex) !engine.StepResult {
        const slot = f.s.reader().loadout(f.firebat).slotOf(.perdition_flamethrower).?;
        try f.s.forceDice(&@as([24]engine.Event.DieFace, @splat(1)));
        return f.s.command(0, .{ .ranged_attack = .{
            .unit = f.firebat,
            .weapon = slot,
            .target = f.enemy,
            .flamers = flamers,
            .target_model = f.aimed,
        } });
    }
};

test "Fire It Up: a Flamer Template rolls a die for each Model under it" {
    for ([_]struct { flamers: []const engine.ModelIndex, dice: usize }{
        .{ .flamers = &.{}, .dice = 2 },
        .{ .flamers = &.{0}, .dice = 3 },
    }) |case| {
        var f = try Flaming.init(1, &.{});
        defer f.s.deinit();
        const result = try f.fire(case.flamers);
        try expect(result == .accepted);
        try expectEqual(case.dice, rolled(result.accepted, .hit));
    }
}

test "Fire It Up: 2 Models flame at Supply 2, only 1 below it" {
    for ([_]struct { firebats: usize, ok: bool }{
        .{ .firebats = 5, .ok = true },
        .{ .firebats = 2, .ok = false },
    }) |case| {
        var f = try Flaming.init(case.firebats, &.{});
        defer f.s.deinit();
        const result = try f.fire(&.{ 0, 1 });
        if (case.ok) {
            try expect(result == .accepted);
        } else {
            try expectEqual(.not_eligible_now, result.rejected);
        }
    }
}

test "Fire It Up: the same Model cannot flame twice" {
    var f = try Flaming.init(5, &.{});
    defer f.s.deinit();
    const result = try f.fire(&.{ 0, 0 });
    try expectEqual(.not_eligible_now, result.rejected);
}

test "Fire It Up: a Unit under the template besides the target is Spillover" {
    var f = try Flaming.init(1, &.{});
    defer f.s.deinit();
    _ = try f.s.put(1, .zergling, .{ .at = &.{at(1800, 1500)} });
    const result = try f.fire(&.{0});
    try expect(result == .accepted);
    try expectEqual(4, rolled(result.accepted, .hit));
}

test "Need a Light?: a Close Combat Flamer Template rolls a die for each Model under it" {
    const Case = struct {
        flamers: []const engine.ModelIndex,
        upgrades: []const data.UpgradeId,
        dice: usize,
    };
    for ([_]Case{
        .{ .flamers = &.{}, .upgrades = &.{.need_a_light}, .dice = 2 },
        .{ .flamers = &.{0}, .upgrades = &.{.need_a_light}, .dice = 3 },
        .{ .flamers = &.{0}, .upgrades = &.{}, .dice = 2 },
    }) |case| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const firebat = try s.put(0, .firebat, .{
            .at = &.{at(1000, 1500)},
            .upgrades = case.upgrades,
        });
        const touching = s.unitOf(firebat).models[0].base.circle.radius + wall_radius + 8;
        const enemy = try s.put(1, .marine, .{ .at = &.{
            at(1000 + touching, 1500),
            at(1000 + touching + 126, 1500),
            at(1000 + touching + 252, 1500),
        } });
        try s.activation(.combat, 0);
        try s.forceDice(&@as([24]engine.Event.DieFace, @splat(1)));
        const slot = s.reader().loadout(firebat).slotOf(.flame_strike).?;
        const result = try s.command(0, .{ .close_combat_attack = .{
            .unit = firebat,
            .weapon = slot,
            .target = enemy,
            .flamers = case.flamers,
        } });
        try expect(result == .accepted);
        try expectEqual(case.dice, rolled(result.accepted, .hit));
    }
}

test "Fire It Up: the aimed Model must be seen past Size 2 terrain" {
    const post: []const Point = &.{
        .{ .x = 1200, .y = 1300 }, .{ .x = 1240, .y = 1300 },
        .{ .x = 1240, .y = 1700 }, .{ .x = 1200, .y = 1700 },
    };
    for ([_]struct { model: ?engine.ModelIndex, ok: bool }{
        .{ .model = 0, .ok = false },
        .{ .model = null, .ok = false },
        .{ .model = 1, .ok = true },
    }) |case| {
        var map = open_ground;
        map.terrain = &.{.{ .kind = .wall, .size = 2, .footprint = post }};
        var f = try Flaming.initOn(map, &.{ at(1400, 1500), at(1400, 2000) }, 1, &.{});
        defer f.s.deinit();
        f.aimed = case.model;
        const result = try f.fire(&.{0});
        if (case.ok) {
            try expect(result == .accepted);
        } else {
            try expectEqual(.target_illegal, result.rejected);
        }
    }
}

/// Player 1's `charger` at (2000, 1700) charges a Marine of player 0 at (2000, 400) across the
/// Fire Wall at (2000, 1000).
fn chargeAcross(
    w: *Wall,
    charger: engine.UnitId,
    impact: []const u16,
) !engine.StepResult {
    const x = w.s.unitOf(charger).models[0].position.x;
    const target = try w.s.put(0, .marine, .{ .at = &.{at(x, 400)} });
    try w.s.activation(.assault, 1);
    try w.s.forceDice(&.{6});
    const targets = try w.s.arena.allocator().dupe(engine.UnitId, &.{target});
    _ = try accepted(&w.s, 1, .{ .declare_charge = .{ .unit = charger, .targets = targets } });
    try w.s.forceDice(&sixes);
    return w.s.command(1, .{ .charge_move = .{ .to = at(x, 400 + 126), .impact = impact } });
}

test "Fire Wall: IMPACT dice named for a Charge it burned are refused" {
    var w = try Wall.init();
    defer w.s.deinit();
    const zealot = try w.s.put(1, .zealot, .{ .at = &.{at(2000, 1700)} });
    const result = try chargeAcross(&w, zealot, &.{3});
    try expectEqual(.target_illegal, result.rejected);
}

test "Fire Wall: the same IMPACT dice are legal where no wall lies on the way" {
    var w = try Wall.init();
    defer w.s.deinit();
    const zealot = try w.s.put(1, .zealot, .{ .at = &.{at(2600, 1700)} });
    const result = try chargeAcross(&w, zealot, &.{3});
    try expect(result == .accepted);
}

test "Fire Wall: a Flying Unit burns too" {
    var w = try Wall.init();
    defer w.s.deinit();
    const raven = try w.s.put(1, .raven, .{ .at = &.{at(2000, 1600)} });
    try w.s.activation(.movement, 1);
    const events = try move(&w.s, 1, raven, at(2000, 1200));
    try expectEqual(0, w.standing());
    try expectEqual(5, rolled(events, .armour));
}

test "Fire Wall: a Biological Unit it burns on a Charge is still offered Terran Charge" {
    var w = try Wall.init();
    defer w.s.deinit();
    const marine = try w.s.put(1, .marine, .{ .at = &.{at(2000, 1700)} });
    try w.s.deal(1, &.{.{ .card = .{ .tactical = .barracks_reactor } }});
    const result = try chargeAcross(&w, marine, &.{});
    try expect(result == .accepted);
    try expectEqual(0, w.standing());
    try expect(terran_support.windowOpen(&w.s));
    try w.s.forceDice(&sixes);
    const react: engine.Command = .{ .react = .{ .unit = marine, .ability = .terran_charge } };
    try expectEqual(1, rolled(try accepted(&w.s, 1, react), .impact));
}
