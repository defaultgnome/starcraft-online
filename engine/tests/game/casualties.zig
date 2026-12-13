//! Game tests: removing casualties.

const std = @import("std");
const engine = @import("engine");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const Point = engine.geometry.Point;
const CasualtySpec = GameScenario.CasualtySpec;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn found(s: *GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.unitOf(id);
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
) CasualtySpec {
    return .{
        .unit = unit,
        .total_damage = total_damage,
        .rule = .{ .visible_to = &.{.{ .unit = 1, .model = 0 }} },
        .removable_max = null,
        .attacker = attacker,
    };
}

fn defaultPicks(s: *GameScenario) []const engine.ModelIndex {
    return s.view().decisions[s.view().decisions.len - 1].casualties.default;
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
    try s.startCasualties(shot(target, marine, 6));
    try expectEqual(3, found(&s, target).models.len);
    // The Damage Marker shows the Total Damage while the defender picks.
    try expectEqual(6, found(&s, target).damage);
    try expectEqualSlices(engine.ModelIndex, &.{1}, defaultPicks(&s));
    try expectEqual(null, try remove(&s, &.{0}));
    try expectEqual(2, found(&s, target).models.len);
    try expectEqual(1900, found(&s, target).models[0].position.x);
    try expectEqual(1, found(&s, target).damage);
    try expectEqual(0, s.view().decisions.len);
    try expectEqual(0, s.resolvingCount());
}

test "a pick that is illegal, or a list that stops early or runs on, is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try shooter(&s);
    const target = try s.unit(1, .marauder, 3, &.{});
    try s.place(target, &.{ at(1500, 1000), at(1700, 1000), at(1900, 1000) });
    try s.startCasualties(shot(target, marine, 10));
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
    try s.startCasualties(shot(target, marine, 0));
    try expectEqual(0, found(&s, target).damage);
    try s.startCasualties(shot(target, marine, 4));
    try expectEqual(4, found(&s, target).damage);
    try s.startCasualties(shot(target, marine, 12));
    try expectEqual(0, s.view().decisions.len);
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
    try s.startCasualties(shot(target, marine, 6));
    try expectEqual(0, s.view().decisions.len);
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
    try s.startCasualties(shot(zealots, marine, 3));
    try expect(found(&s, zealots).statuses.shielded);

    // One Zealot dies of 4, and 2 stay; the first Model, though farthest, is last by default.
    try s.startCasualties(shot(zealots, marine, 6));
    try expect(!found(&s, zealots).statuses.shielded);
    try expectEqualSlices(engine.ModelIndex, &.{2}, defaultPicks(&s));
    // Its 7 Hit Points are more than the Damage, so it cannot be picked.
    try expectEqual(engine.Rejection.casualty_illegal, try remove(&s, &.{0}));
    try expectEqual(null, try remove(&s, &.{2}));
    try expectEqual(2, found(&s, zealots).damage);

    // The Shield's Hit Points outlast the Status: the first Model costs 7 of 10.
    try s.startCasualties(shot(zealots, marine, 10));
    try expectEqualSlices(engine.ModelIndex, &.{1}, defaultPicks(&s));
    try expectEqual(null, try remove(&s, &.{0}));
    try expectEqual(3, found(&s, zealots).damage);
    // The Model now at index 0 never had a Shield.
    try s.startCasualties(shot(zealots, marine, 6));
    try expect(found(&s, zealots).destroyed);
}

test "removing the first Model ends SHIELDED" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try s.unit(1, .zealot, 1, &.{});
    try s.place(zealots, &.{at(1500, 1000)});
    try s.apply(.{ .status_changed = .{ .unit = zealots, .status = .shielded, .on = true } });
    try s.startCasualties(.{
        .unit = zealots,
        .total_damage = 7,
        .rule = .any,
        .removable_max = null,
        .attacker = null,
    });
    try expect(!found(&s, zealots).statuses.shielded);
}

fn anySource(unit: engine.UnitId, total_damage: u16) CasualtySpec {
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
    try s.startCasualties(anySource(target, 10));
    try expectEqual(engine.Rejection.casualty_illegal, try remove(&s, &.{ 3, 0 }));
    try expectEqual(engine.Rejection.casualty_illegal, try remove(&s, &.{ 1, 3 }));
    try expectEqual(null, try remove(&s, &.{ 3, 1 }));
    try expectEqual(2, found(&s, target).models.len);
    try expectEqual(1800, found(&s, target).models[0].position.x);
}

test "Models out of base contact die before those in it, without Line of Sight (p23)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try shooter(&s);
    const zerglings = try s.unit(1, .zergling, 6, &.{});
    try s.place(zerglings, &.{
        at(1112, 1000), at(1180, 1000), at(1000, 1112),
        at(1000, 1180), at(888, 1000),  at(1000, 820),
    });
    try s.startCasualties(shot(zerglings, marine, 3));
    try expectEqual(0, s.view().decisions.len);
    const left = found(&s, zerglings).models;
    try expectEqual(3, left.len);
    try expectEqual(1112, left[0].position.x);
    try expectEqual(1112, left[1].position.y);
    try expectEqual(888, left[2].position.x);
}

test "a Model out of range but Visible to any attacking Model can die (FAQ)" {
    const wall: []const Point = &.{
        at(1300, 900),  at(1340, 900),
        at(1340, 1100), at(1300, 1100),
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    try s.place(marines, &.{ at(1000, 1000), at(1000, 1500) });
    const target = try s.unit(1, .marauder, 2, &.{});
    // Model 1 is 30 inches off, far past any rifle; only the second Marine sees Model 0.
    try s.place(target, &.{ at(1600, 1000), at(4000, 1500) });
    try s.startCasualties(.{
        .unit = target,
        .total_damage = 5,
        .rule = .{ .visible_to = &.{
            .{ .unit = marines, .model = 0 },
            .{ .unit = marines, .model = 1 },
        } },
        .removable_max = null,
        .attacker = marines,
    });
    try expectEqualSlices(engine.ModelIndex, &.{1}, defaultPicks(&s));
    try expectEqual(null, try remove(&s, &.{0}));
}

test "R-065 by default the farthest dies, ties go to the highest index, the Shield last" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try shooter(&s);
    const zealots = try s.unit(1, .zealot, 4, &.{});
    // The Shield's Model is farthest of all; 1 and 2 are as far as each other; 3 is nearest.
    try s.place(zealots, &.{ at(2500, 1000), at(1500, 1200), at(1500, 800), at(1300, 1000) });
    const spec = shot(zealots, marine, 12);
    try s.startCasualties(spec);
    try expectEqualSlices(engine.ModelIndex, &.{ 2, 1, 3 }, defaultPicks(&s));
}

/// Zerglings: `clear_count` out of any Engagement and one more touching a Marine.
fn skirmish(s: *GameScenario, clear_count: u8) !engine.UnitId {
    _ = try shooter(s);
    const zerglings = try s.unit(1, .zergling, clear_count + 1, &.{});
    const positions = try s.arena.allocator().alloc(Point, clear_count + 1);
    for (positions, 0..) |*position, index| {
        position.* = at(500 + 110 * @as(i32, @intCast(index)), 2000);
    }
    positions[clear_count] = at(1112, 1000);
    try s.place(zerglings, positions);
    return zerglings;
}

test "past the search's soft limit the defender is asked even for a forced outcome" {
    // All the clear Models must die. 9 make 512 partial removals, the limit; 10 make 1024.
    for ([_]u8{ 9, 10 }, [_]usize{ 0, 1 }) |clear_count, decision_count| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const zerglings = try skirmish(&s, clear_count);
        try s.startCasualties(anySource(zerglings, clear_count));
        try expectEqual(decision_count, s.view().decisions.len);
        if (decision_count > 0) {
            try expectEqual(null, try remove(&s, defaultPicks(&s)));
        }
        try expectEqual(1, found(&s, zerglings).models.len);
    }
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
    try s.startCasualties(spec);
    try expectEqual(1, s.view().decisions[0].casualties.removable_max);
    try expectEqual(null, try remove(&s, &.{1}));
    try expectEqual(2, found(&s, target).models.len);
    try expectEqual(0, found(&s, target).damage);
}

/// The amounts of `damage_dealt` since the last command or set-up step.
fn dealt(s: *GameScenario) u16 {
    var total: u16 = 0;
    for (s.emitted()) |event| {
        if (event == .damage_dealt) total += event.damage_dealt.amount;
    }
    return total;
}

test "the Damage dealt is told after reductions, even when no Damage stays on the Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const target = try s.unit(1, .marauder, 3, &.{});
    try s.place(target, &.{ at(1500, 1000), at(1700, 1000), at(1900, 1000) });
    try s.apply(.{ .damage_added = .{ .unit = target, .amount = 3, .non_lethal = false } });
    // The total counts the 3 carried: 12 new, enough to leave no Model standing.
    try s.startCasualties(anySource(target, 15));
    try expectEqual(12, dealt(&s));
}

test "the owner's lost Supply is counted as the bracket drops" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const target = try s.unit(1, .marauder, 3, &.{});
    try s.place(target, &.{ at(1500, 1000), at(1700, 1000), at(1900, 1000) });
    try s.startCasualties(anySource(target, 15));
    try expectEqual(2, s.view().players[1].supply_lost_round);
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
    try s.startCasualties(anySource(target, 5));
    try expectEqual(0, found(&s, target).effects.len);
    try expect(!found(&s, target).statuses.stationary);
    try expectEqual(1, found(&s, other).effects.len);
    try expectEqual(1, s.view().tokens.len);
    try expectEqual(1, s.view().tokens[0].id);
}

fn choices(s: *GameScenario, picked: []const engine.ModelIndex) !engine.query.CasualtyChoices {
    return engine.query.casualtyChoices(s.arena.allocator(), s.view(), picked);
}

test "the Models that may be picked are told, and a pick the rules force is made (#79)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const target = try s.unit(1, .marauder, 4, &.{});
    const first = try s.unit(0, .marine, 1, &.{});
    const second = try s.unit(0, .marine, 1, &.{});
    try s.place(first, &.{at(1000, 1000)});
    try s.place(second, &.{at(2000, 1000)});
    try s.place(target, &.{ at(1800, 1000), at(1126, 1000), at(1000, 1126), at(1500, 1000) });
    try s.startCasualties(anySource(target, 10));
    // The one clear Model must go first; then one of the two touching the first Marine.
    const opening = try choices(&s, &.{});
    try expectEqualSlices(engine.ModelIndex, &.{3}, opening.order);
    try expectEqualSlices(engine.ModelIndex, &.{ 1, 2 }, opening.next);
    const done = try choices(&s, &.{ 3, 2 });
    try expectEqualSlices(engine.ModelIndex, &.{ 3, 2 }, done.order);
    try expectEqual(0, done.next.len);
    try std.testing.expectError(error.IllegalPick, choices(&s, &.{0}));
}

test "only the Models the attacker could see may be picked (#79)" {
    const wall: []const Point = &.{
        at(1300, 1300), at(1340, 1300),
        at(1340, 2500), at(1300, 2500),
    };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const marine = try shooter(&s);
    const target = try s.unit(1, .marauder, 3, &.{});
    try s.place(target, &.{ at(1600, 1000), at(1600, 1900), at(1600, 800) });
    try s.startCasualties(shot(target, marine, 6));
    const opening = try choices(&s, &.{});
    try expectEqual(0, opening.order.len);
    try expectEqualSlices(engine.ModelIndex, &.{ 0, 2 }, opening.next);
}

test "a view asking casualties of a Unit it does not hold is refused, not trapped" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    var view = s.view().*;
    view.decisions = &.{.{ .casualties = .{
        .player = 1,
        .unit = 99,
        .removable_max = 1,
        .default = &.{},
        .eligible = 1,
    } }};
    const found_choices = engine.query.casualtyChoices(s.arena.allocator(), &view, &.{});
    try std.testing.expectError(error.UnknownUnit, found_choices);
}
