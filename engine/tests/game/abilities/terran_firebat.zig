//! Game tests: the abilities of `abilities/terran/firebat.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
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
