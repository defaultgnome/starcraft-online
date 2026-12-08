//! Game tests: the abilities of `abilities/zerg/morph_and_summon.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
/// A Roach's 32 mm Base and the Ravager's 50 mm Base.
const roach_radius = 63;
const ravager_radius = engine.geometry.baseRadiusFromMillimetres(50);

const cocoon = 0;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

/// In Base contact with a Roach at (2000, 1500), on its left.
const beside = at(2000 - roach_radius - ravager_radius, 1500);

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), &.{});
    try s.place(id, positions);
    return id;
}

/// Player 0 holds the Cocoon card and has the Movement turn; an enemy Marine stands far off.
fn turn(s: *GameScenario) !void {
    _ = try put(s, 1, .marine, &.{at(4000, 2800)});
    s.state.public.players[0].cards = &.{.{ .card = .{ .tactical = .cocoon } }};
    try s.phase(1, .movement);
    try s.decide(.{ .activation = .{ .player = 0 } });
}

fn morph(
    s: *GameScenario,
    unit: engine.UnitId,
    model: engine.ModelIndex,
    to: Point,
) !engine.StepResult {
    return s.command(0, .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = cocoon },
        .ability = .ravager_morph,
        .targets = &.{.{ .model = .{ .unit = unit, .model = model } }},
        .path = .{ .to = to },
        .payment = &.{},
    } });
}

fn expectAccepted(result: engine.StepResult) !void {
    switch (result) {
        .accepted => {},
        .rejected => |why| {
            std.debug.print("refused: {t}\n", .{why});
            return error.TestUnexpectedResult;
        },
    }
}

fn listed(s: *GameScenario, unit: engine.UnitId) !bool {
    const view = &s.state.public;
    for (try engine.query.usableAbilities(s.arena.allocator(), view, unit)) |option| {
        if (option.ability == .ravager_morph) return true;
    }
    return false;
}

/// The Unit with the highest id, the one last brought into the game.
fn newest(s: *GameScenario) *const engine.Unit {
    const units = s.state.public.units;
    return &units[units.len - 1];
}

test "Ravager Morph: a Roach Unit gives up one Model for a Ravager in contact with it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try put(&s, 0, .roach, &.{ at(2000, 1500), at(2000, 1630) });
    try turn(&s);
    try expect(try listed(&s, roaches));
    try expectAccepted(try morph(&s, roaches, 1, beside));
    const view = &s.state.public;
    try expectEqual(1, view.findUnit(roaches).?.models.len);
    const ravager = newest(&s);
    try expectEqual(data.UnitProfileId.ravager, ravager.profile);
    try expectEqual(0, ravager.owner);
    try expectEqual(1, ravager.models.len);
    try expectEqual(beside, ravager.models[0].position);
    // FAQ: the Supply the Roaches lose scores.
    try expectEqual(1, view.players[0].supply_lost_round);
    try expect(view.players[0].cards[cocoon].exhausted);
}

test "Ravager Morph is Once per Game" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try put(&s, 0, .roach, &.{ at(2000, 1500), at(2000, 1630), at(2000, 1760) });
    try turn(&s);
    try expectAccepted(try morph(&s, roaches, 2, beside));
    try s.apply(.round_cleaned_up);
    try s.phase(2, .movement);
    s.state.public.decisions = &.{};
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect(!try listed(&s, roaches));
    const again = try morph(&s, roaches, 1, at(2000 + roach_radius + ravager_radius, 1500));
    try expectEqual(.ability_used_up, again.rejected);
}

test "R-165 every variant of the Roach is a Roach Unit, and no other Unit is" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const viles = try put(&s, 0, .vile, &.{ at(2000, 1500), at(2000, 1630) });
    const marines = try put(&s, 0, .marine, &.{ at(1000, 500), at(1000, 630) });
    try turn(&s);
    try expect(try listed(&s, viles));
    try expect(!try listed(&s, marines));
    const refused = try morph(&s, marines, 1, at(1000 - roach_radius - ravager_radius, 500));
    try expectEqual(.target_illegal, refused.rejected);
    try expectAccepted(try morph(&s, viles, 1, beside));
}

test "Ravager Morph refused for what it names leaves the card Ready and the Roaches whole" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try put(&s, 0, .roach, &.{ at(2000, 1500), at(2000, 1630) });
    const others = try put(&s, 0, .roach, &.{at(1000, 500)});
    try turn(&s);
    const model: engine.Target = .{ .model = .{ .unit = roaches, .model = 1 } };
    const elsewhere: engine.Target = .{ .model = .{ .unit = others, .model = 0 } };
    const Case = struct {
        targets: []const engine.Target,
        path: ?engine.LeaderPath,
        refused: engine.Rejection,
    };
    const far = at(std.math.maxInt(i32), std.math.minInt(i32));
    const cases = [_]Case{
        .{ .targets = &.{}, .path = .{ .to = beside }, .refused = .target_illegal },
        .{ .targets = &.{elsewhere}, .path = .{ .to = beside }, .refused = .target_illegal },
        .{ .targets = &.{ model, model }, .path = .{ .to = beside }, .refused = .target_illegal },
        .{ .targets = &.{model}, .path = null, .refused = .target_illegal },
        // Not in contact, and a point no distance can be measured to.
        .{ .targets = &.{model}, .path = .{ .to = at(500, 2500) }, .refused = .end_illegal },
        .{ .targets = &.{model}, .path = .{ .to = far }, .refused = .end_illegal },
    };
    for (cases) |case| {
        const result = try s.command(0, .{ .use_ability = .{
            .unit = roaches,
            .owner = .{ .card = cocoon },
            .ability = .ravager_morph,
            .targets = case.targets,
            .path = case.path,
            .payment = &.{},
        } });
        try expectEqual(case.refused, result.rejected);
    }
    try expectEqual(2, s.state.public.findUnit(roaches).?.models.len);
    try expect(!s.state.public.players[0].cards[cocoon].exhausted);
}

test "Ravager Morph keeps more than 1 inch from any Enemy Unit, on the ground or Flying" {
    const Enemy = struct { profile: data.UnitProfileId, base_mm: u8 };
    const enemies = [_]Enemy{
        .{ .profile = .marine, .base_mm = 32 },
        .{ .profile = .raven, .base_mm = 40 },
    };
    for (enemies) |enemy| {
        const radius = engine.geometry.baseRadiusFromMillimetres(enemy.base_mm);
        // Left of where the Ravager is set, 1" from its Base, then 1/100 inch more.
        const touching_x = beside.x - ravager_radius - radius;
        for ([_]i32{ 100, 101 }) |gap| {
            var s = GameScenario.init(open_ground);
            defer s.deinit();
            const roaches = try put(&s, 0, .roach, &.{ at(2000, 1500), at(2000, 1630) });
            _ = try put(&s, 1, enemy.profile, &.{at(touching_x - gap, 1500)});
            try turn(&s);
            const result = try morph(&s, roaches, 1, beside);
            if (gap == 100) {
                try expectEqual(.end_illegal, result.rejected);
            } else try expectAccepted(result);
        }
    }
}

test "Ravager Morph is not offered without the Available Supply for the Ravager" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try put(&s, 0, .roach, &.{ at(2000, 1500), at(2000, 1630) });
    // Fire in the Sky's 5 Supply, all taken: the Roaches 1, two Units of seven Marines 4.
    try s.apply(.{ .mission_set = .fire_in_the_sky });
    var column: [7]Point = undefined;
    for (&column, 0..) |*point, index| point.* = at(500, 500 + 150 * @as(i32, @intCast(index)));
    _ = try put(&s, 0, .marine, &column);
    for (&column) |*point| point.x += 300;
    _ = try put(&s, 0, .marine, &column);
    try turn(&s);
    try expect(!try listed(&s, roaches));
    const refused = try morph(&s, roaches, 1, beside);
    try expectEqual(.not_enough_supply, refused.rejected);
}

test "Ravager Morph of a last Roach ends that Unit's Activation and brings in the Ravager" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{at(2000, 1500)});
    try turn(&s);
    try expectAccepted(try morph(&s, roach, 0, beside));
    try expectEqual(0, s.state.public.findUnit(roach).?.models.len);
    try expectEqual(data.UnitProfileId.ravager, newest(&s).profile);
    // The opponent's turn: no Unit Turn is left open for a Unit with no Models.
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
}
