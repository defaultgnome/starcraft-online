//! Game tests: removing casualties.

const std = @import("std");
const engine = @import("engine");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const casualties = engine.casualties;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn start(s: *GameScenario, spec: casualties.CasualtySpec) !void {
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try casualties.start(&exec, spec);
}

fn found(s: *GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.state.public.findUnit(id).?;
}

/// A Marine at x 1000 shooting.
fn shooter(s: *GameScenario) !engine.UnitId {
    const id = try s.unit(0, .marine, 1, &.{});
    try s.place(id, &.{at(1000, 1000)});
    return id;
}

fn shot(
    unit: engine.UnitId,
    attacker: engine.UnitId,
    total_damage: u16,
) casualties.CasualtySpec {
    return .{
        .unit = unit,
        .total_damage = total_damage,
        .rule = .{ .visible_to = if (attacker == 1) &.{.{ .unit = 1, .model = 0 }} else &.{} },
        .removable_max = null,
        .attacker = attacker,
    };
}

fn defaultPicks(s: *GameScenario) []const engine.ModelIndex {
    return s.state.public.decisions[s.state.public.decisions.len - 1].casualties.default;
}

/// The defender, player 1, names the casualties.
fn remove(s: *GameScenario, models: []const engine.ModelIndex) !?engine.Rejection {
    const result = try s.command(1, .{ .remove_casualties = .{ .models = models } });
    return switch (result) {
        .accepted => null,
        .rejected => |rejection| rejection,
    };
}

test "the defender picks, and the default takes the Model farthest from the attacker" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try shooter(&s);
    const target = try s.unit(1, .marauder, 3, &.{});
    try s.place(target, &.{ at(1500, 1000), at(1900, 1000), at(1700, 1000) });
    try start(&s, shot(target, marine, 6));
    try expectEqual(3, found(&s, target).models.len);
    try expectEqualSlices(engine.ModelIndex, &.{1}, defaultPicks(&s));
    try expectEqual(null, try remove(&s, &.{0}));
    try expectEqual(2, found(&s, target).models.len);
    try expectEqual(1900, found(&s, target).models[0].position.x);
    try expectEqual(1, found(&s, target).damage);
    try expectEqual(0, s.state.public.decisions.len);
    try expectEqual(0, s.state.resolving.len);
}

test "a pick that is illegal, or a list that stops early or runs on, is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try shooter(&s);
    const target = try s.unit(1, .marauder, 3, &.{});
    try s.place(target, &.{ at(1500, 1000), at(1700, 1000), at(1900, 1000) });
    try start(&s, shot(target, marine, 10));
    const illegal: engine.Rejection = .casualty_illegal;
    try expectEqual(illegal, try remove(&s, &.{0}));
    try expectEqual(illegal, try remove(&s, &.{ 0, 0 }));
    try expectEqual(illegal, try remove(&s, &.{ 0, 3 }));
    try expectEqual(illegal, try remove(&s, &.{ 0, 1, 2 }));
    try expectEqual(null, try remove(&s, &.{ 0, 2 }));
    try expectEqual(1700, found(&s, target).models[0].position.x);
}

test "R-066 no Decision when every order kills the same Models; Damage may just stay" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try shooter(&s);
    const target = try s.unit(1, .marauder, 2, &.{});
    try s.place(target, &.{ at(1500, 1000), at(1700, 1000) });
    try start(&s, shot(target, marine, 0));
    try expectEqual(0, found(&s, target).damage);
    try start(&s, shot(target, marine, 4));
    try expectEqual(4, found(&s, target).damage);
    try start(&s, shot(target, marine, 12));
    try expectEqual(0, s.state.public.decisions.len);
    try expect(found(&s, target).destroyed);
    try expectEqual(0, found(&s, target).damage);
}

test "R-067 Damage left over is discarded when no Visible Model remains (p19)" {
    const wall: []const Point = &.{
        at(1300, 1100), at(1340, 1100),
        at(1340, 1600), at(1300, 1600),
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const marine = try shooter(&s);
    const target = try s.unit(1, .marauder, 2, &.{});
    try s.place(target, &.{ at(1600, 1000), at(1600, 1500) });
    try start(&s, shot(target, marine, 6));
    try expectEqual(0, s.state.public.decisions.len);
    try expectEqual(1, found(&s, target).models.len);
    try expectEqual(1500, found(&s, target).models[0].position.y);
    try expectEqual(0, found(&s, target).damage);
}

test "the first Model carries the Shield, which goes with it (R-078)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try shooter(&s);
    const zealots = try s.unit(1, .zealot, 3, &.{});
    try s.place(zealots, &.{ at(1900, 1000), at(1500, 1000), at(1700, 1000) });
    try s.apply(.{ .status_changed = .{ .unit = zealots, .status = .shielded, .on = true } });

    // Not more than the Shield: still SHIELDED.
    try start(&s, shot(zealots, marine, 3));
    try expect(found(&s, zealots).statuses.shielded);

    // One Zealot dies of 4, and 2 stay; the first Model, though farthest, is last by default.
    try start(&s, shot(zealots, marine, 6));
    try expect(!found(&s, zealots).statuses.shielded);
    try expectEqualSlices(engine.ModelIndex, &.{2}, defaultPicks(&s));
    // Its 7 Hit Points are more than the Damage, so it cannot be picked.
    try expectEqual(engine.Rejection.casualty_illegal, try remove(&s, &.{0}));
    try expectEqual(null, try remove(&s, &.{2}));
    try expectEqual(2, found(&s, zealots).damage);

    // The Shield's Hit Points outlast the Status: the first Model costs 7 of 10.
    try start(&s, shot(zealots, marine, 10));
    try expectEqualSlices(engine.ModelIndex, &.{1}, defaultPicks(&s));
    try expectEqual(null, try remove(&s, &.{0}));
    try expectEqual(3, found(&s, zealots).damage);
    // The Model now at index 0 never had a Shield.
    try start(&s, shot(zealots, marine, 6));
    try expect(found(&s, zealots).destroyed);
}

test "removing the first Model ends SHIELDED" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try s.unit(1, .zealot, 1, &.{});
    try s.place(zealots, &.{at(1500, 1000)});
    try s.apply(.{ .status_changed = .{ .unit = zealots, .status = .shielded, .on = true } });
    try start(&s, .{
        .unit = zealots,
        .total_damage = 7,
        .rule = .any,
        .removable_max = null,
        .attacker = null,
    });
    try expect(!found(&s, zealots).statuses.shielded);
}

fn anySource(unit: engine.UnitId, total_damage: u16) casualties.CasualtySpec {
    return .{
        .unit = unit,
        .total_damage = total_damage,
        .rule = .any,
        .removable_max = null,
        .attacker = null,
    };
}

test "an Engaged Unit loses unengaged Models first and keeps every Engagement (p63)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const target = try s.unit(1, .marauder, 4, &.{});
    const first = try s.unit(0, .marine, 1, &.{});
    const second = try s.unit(0, .marine, 1, &.{});
    try s.place(first, &.{at(1000, 1000)});
    try s.place(second, &.{at(2000, 1000)});
    // Model 0 alone holds the second Marine, out of base contact; 1 and 2 touch the first;
    // 3 is clear of both.
    try s.place(target, &.{ at(1800, 1000), at(1126, 1000), at(1000, 1126), at(1500, 1000) });
    try start(&s, anySource(target, 10));
    try expectEqual(engine.Rejection.casualty_illegal, try remove(&s, &.{ 3, 0 }));
    try expectEqual(engine.Rejection.casualty_illegal, try remove(&s, &.{ 1, 3 }));
    try expectEqual(null, try remove(&s, &.{ 3, 1 }));
    try expectEqual(2, found(&s, target).models.len);
    try expectEqual(1800, found(&s, target).models[0].position.x);
}

test "Models out of base contact die before those in it (p23), without Line of Sight" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try shooter(&s);
    const zerglings = try s.unit(1, .zergling, 5, &.{});
    try s.place(zerglings, &.{
        at(1112, 1000), at(1000, 1112), at(1180, 1000), at(1000, 1180), at(888, 1000),
    });
    try start(&s, .{
        .unit = zerglings,
        .total_damage = 2,
        .rule = .{ .visible_to = &.{} },
        .removable_max = null,
        .attacker = marine,
    });
    try expectEqual(0, s.state.public.decisions.len);
    const left = found(&s, zerglings).models;
    try expectEqual(3, left.len);
    for (left) |model| try expect(model.position.x != 1180 and model.position.y != 1180);
}

test "CONCENTRATED FIRE discards the rest and the old Damage once its limit dies" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try shooter(&s);
    const target = try s.unit(1, .marauder, 3, &.{});
    try s.place(target, &.{ at(1500, 1000), at(1700, 1000), at(1900, 1000) });
    try s.apply(.{ .damage_added = .{ .unit = target, .amount = 3, .non_lethal = false } });
    var spec = shot(target, marine, 14);
    spec.removable_max = 1;
    try start(&s, spec);
    try expectEqual(1, s.state.public.decisions[0].casualties.removable_max);
    try expectEqual(null, try remove(&s, &.{1}));
    try expectEqual(2, found(&s, target).models.len);
    try expectEqual(0, found(&s, target).damage);
}

test "the owner's lost Supply is counted as the bracket drops" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const target = try s.unit(1, .marauder, 3, &.{});
    try s.place(target, &.{ at(1500, 1000), at(1700, 1000), at(1900, 1000) });
    try start(&s, anySource(target, 15));
    try expectEqual(2, s.state.public.players[1].supply_lost_round);
}

test "a destroyed Unit's effects, statuses and tokens end; what it made on others stays" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const other = try shooter(&s);
    const target = try s.unit(1, .marauder, 1, &.{});
    try s.place(target, &.{at(1500, 1000)});
    const slow: engine.Effect = .{
        .source = .concussive_shells,
        .from_unit = target,
        .kind = .{ .debuff = .{ .characteristic = .speed, .amount = 2 } },
    };
    try s.apply(.{ .effect_added = .{ .unit = target, .effect = slow } });
    try s.apply(.{ .effect_added = .{ .unit = other, .effect = slow } });
    try s.apply(.{ .status_changed = .{ .unit = target, .status = .stationary, .on = true } });
    for ([_]bool{ false, true }, 0..) |stays, id| {
        try s.apply(.{ .token_added = .{
            .id = @intCast(id),
            .kind = .faction_indicator,
            .owner = 1,
            .from_unit = target,
            .circle = .{ .centre = at(1500, 1000), .radius = 63 },
            .stay_in_play = stays,
        } });
    }
    try start(&s, anySource(target, 5));
    try expectEqual(0, found(&s, target).effects.len);
    try expect(!found(&s, target).statuses.stationary);
    try expectEqual(1, found(&s, other).effects.len);
    try expectEqual(1, s.state.public.tokens.len);
    try expectEqual(1, s.state.public.tokens[0].id);
}
