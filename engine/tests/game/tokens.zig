//! Game tests: the tokens abilities set.

const std = @import("std");
const engine = @import("engine");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const tokens = engine.tokens;
const Point = engine.geometry.Point;
const Circle = engine.geometry.Circle;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
/// Any size: the cards' token sizes are not in the data.
const token_radius = 50;

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn spot(x: i32, y: i32) Circle {
    return .{ .centre = at(x, y), .radius = token_radius };
}

fn token(id: u16, circle: Circle) engine.Token {
    return .{ .id = id, .kind = .creep_tumor, .owner = 0, .from_unit = null, .circle = circle };
}

test "the 65th token is refused, and a removed token's id is never used again" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    for (0..engine.tokens.tokens_max) |index| {
        try expectEqual(null, tokens.refusal(&s.state.public, 1));
        const id = tokens.nextId(&s.state.public);
        try expectEqual(index, id);
        try s.apply(.{ .token_added = token(id, spot(1000, 1000)) });
    }
    try expectEqual(engine.Rejection.too_many_tokens, tokens.refusal(&s.state.public, 1));
    try s.apply(.{ .token_removed = .{ .id = 5 } });
    try expectEqual(null, tokens.refusal(&s.state.public, 1));
    // Force Wall sets two at once.
    try expectEqual(engine.Rejection.too_many_tokens, tokens.refusal(&s.state.public, 2));
    try expectEqual(engine.tokens.tokens_max, tokens.nextId(&s.state.public));
    const reused = s.apply(.{ .token_added = token(5, spot(1000, 1000)) });
    try std.testing.expectError(error.TokenIdReused, reused);
}

fn entry(y_from: i32, y_to: i32) tokens.Anchor {
    return .{ .edge = .{ .a = at(0, y_from), .b = at(0, y_to) } };
}

test "Creep Spread: within 6 inches of the Entry Edge or of a tumor, at any elevation" {
    const mesa: []const Point = &.{ at(1100, 900), at(1500, 900), at(1500, 1200), at(1100, 1200) };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .platform, .size = 3, .footprint = mesa }};
    var s = GameScenario.init(map);
    defer s.deinit();
    var rule: tokens.Rule = .{
        .anchors = &.{entry(0, 3000)},
        .proximity = .{ .within = 600 },
    };
    const reader = s.reader();
    // The near side of the token exactly 6 inches from the edge, then 1/100 inch farther.
    try expectEqual(null, tokens.placeable(&reader, spot(650, 1000), rule));
    const far = tokens.placeable(&reader, spot(651, 1000), rule);
    try expectEqual(engine.Rejection.target_out_of_range, far);

    // A tumor on the ground reaches up onto the platform (FAQ).
    try s.apply(.{ .token_added = token(0, spot(600, 1000)) });
    rule.anchors = &.{ entry(0, 3000), .{ .token = 0 } };
    try expectEqual(null, tokens.placeable(&reader, spot(1300, 1000), rule));
    const past = tokens.placeable(&reader, spot(1301, 1000), rule);
    try expectEqual(engine.Rejection.target_out_of_range, past);
}

test "a token goes wholly on the battlefield" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const reader = s.reader();
    try expectEqual(null, tokens.placeable(&reader, spot(50, 2950), .{}));
    for ([_]Circle{ spot(49, 1000), spot(4351, 1000), spot(1000, 49), spot(1000, 2951) }) |off| {
        try expectEqual(engine.Rejection.end_illegal, tokens.placeable(&reader, off, .{}));
    }
}

test "an unoccupied space has no Model, token or IMPASSABLE terrain in it" {
    const block: []const Point = &.{ at(2000, 900), at(2200, 900), at(2200, 1100), at(2000, 1100) };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .platform, .size = 3, .footprint = block }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const marine = try s.unit(0, .marine, 1, &.{});
    try s.place(marine, &.{at(1000, 1000)});
    try s.apply(.{ .token_added = token(3, spot(1500, 1000)) });
    const reader = s.reader();
    const free: tokens.Rule = .{ .unoccupied = true };
    // A Marine's Base is 63 in radius: touching is not overlapping.
    for ([_]Circle{ spot(1113, 1000), spot(1600, 1000), spot(1950, 1000) }) |touching| {
        try expectEqual(null, tokens.placeable(&reader, touching, free));
    }
    for ([_]Circle{ spot(1112, 1000), spot(1599, 1000), spot(1951, 1000) }) |on| {
        try expectEqual(engine.Rejection.end_illegal, tokens.placeable(&reader, on, free));
        try expectEqual(null, tokens.placeable(&reader, on, .{}));
    }
    // The token being moved does not occupy its own space.
    const moving: tokens.Rule = .{ .unoccupied = true, .moving = 3 };
    try expectEqual(null, tokens.placeable(&reader, spot(1510, 1000), moving));
    try s.apply(.{ .terrain_removed = .{ .terrain = 0 } });
    try expectEqual(null, tokens.placeable(&s.reader(), spot(2100, 1000), free));
}

test "Within and Wholly Within a Unit or one of its Models, and in base contact" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.unit(0, .marine, 2, &.{});
    const waiting = try s.unit(0, .marine, 1, &.{});
    try s.place(marines, &.{ at(1000, 1000), at(1000, 1500) });
    const reader = s.reader();
    const unit: []const tokens.Anchor = &.{.{ .unit = marines }};
    const first: []const tokens.Anchor = &.{.{ .model = .{ .unit = marines, .model = 0 } }};
    const out = engine.Rejection.target_out_of_range;

    const within: tokens.Rule = .{ .anchors = unit, .proximity = .{ .within = 800 } };
    // 8 inches past the second Model: 1500 + 63 + 800 + 50.
    try expectEqual(null, tokens.placeable(&reader, spot(1000, 2413), within));
    try expectEqual(out, tokens.placeable(&reader, spot(1000, 2414), within));
    const of_first: tokens.Rule = .{ .anchors = first, .proximity = .{ .within = 800 } };
    try expectEqual(out, tokens.placeable(&reader, spot(1000, 2413), of_first));

    const wholly: tokens.Rule = .{ .anchors = unit, .proximity = .{ .wholly_within = 800 } };
    try expectEqual(null, tokens.placeable(&reader, spot(1000, 2313), wholly));
    try expectEqual(out, tokens.placeable(&reader, spot(1000, 2314), wholly));

    const touching: tokens.Rule = .{ .anchors = unit, .proximity = .base_contact };
    try expectEqual(null, tokens.placeable(&reader, spot(1113, 1000), touching));
    try expectEqual(out, tokens.placeable(&reader, spot(1116, 1000), touching));
    try expectEqual(out, tokens.placeable(&reader, spot(1112, 1000), touching));

    for ([_]tokens.Anchor{
        .{ .unit = waiting },
        .{ .unit = 99 },
        .{ .model = .{ .unit = marines, .model = 2 } },
        .{ .token = 9 },
    }) |missing| {
        const rule: tokens.Rule = .{ .anchors = &.{missing}, .proximity = .{ .within = 800 } };
        try expectEqual(out, tokens.placeable(&reader, spot(1000, 1200), rule));
    }
}

test "Wholly Within a distance of a token and of a table edge" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.apply(.{ .token_added = token(0, spot(1000, 1000)) });
    const reader = s.reader();
    const out = engine.Rejection.target_out_of_range;
    // Force Wall: "Wholly Within 6" of its current position".
    const own: tokens.Rule = .{
        .anchors = &.{.{ .token = 0 }},
        .proximity = .{ .wholly_within = 600 },
        .moving = 0,
    };
    try expectEqual(null, tokens.placeable(&reader, spot(1600, 1000), own));
    try expectEqual(out, tokens.placeable(&reader, spot(1601, 1000), own));
    const edge: tokens.Rule = .{
        .anchors = &.{entry(0, 3000)},
        .proximity = .{ .wholly_within = 600 },
    };
    try expectEqual(null, tokens.placeable(&reader, spot(550, 1000), edge));
    try expectEqual(out, tokens.placeable(&reader, spot(551, 1000), edge));
}

test "Line of Sight is needed only where the text says (rules 10.1)" {
    const wall: []const Point = &.{ at(1200, 600), at(1240, 600), at(1240, 1400), at(1200, 1400) };
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var s = GameScenario.init(map);
    defer s.deinit();
    const marine = try s.unit(0, .marine, 1, &.{});
    try s.place(marine, &.{at(1000, 1000)});
    const reader = s.reader();
    var rule: tokens.Rule = .{
        .anchors = &.{.{ .unit = marine }},
        .proximity = .{ .within = 800 },
    };
    try expectEqual(null, tokens.placeable(&reader, spot(1500, 1000), rule));
    rule.seen_by = marine;
    const behind = tokens.placeable(&reader, spot(1500, 1000), rule);
    try expectEqual(engine.Rejection.target_not_visible, behind);
    try expectEqual(null, tokens.placeable(&reader, spot(1000, 1500), rule));
}

test "no token size is known yet" {
    for (std.enums.values(engine.Token.Kind)) |kind| {
        try expectEqual(null, tokens.radius(kind));
    }
}

test "a token is moved once as an event; one that is gone is left alone" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.apply(.{ .token_added = token(0, spot(1000, 1000)) });
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    var ctx: engine.Ctx = .{
        .exec = &exec,
        .reader = s.reader(),
        .player = 0,
        .ability = .force_wall,
        .resolving_floor = 0,
    };
    try ctx.moveToken(0, spot(1600, 1000));
    try ctx.moveToken(9, spot(1600, 1000));
    try expectEqual(1600, s.state.public.tokens[0].circle.centre.x);
    try expectEqual(1, exec.events.items.len);
}

test "a destroyed maker takes its tokens, save STAY IN PLAY and those its text keeps" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const ravager = try s.unit(1, .ravager, 1, &.{});
    try s.place(ravager, &.{at(1500, 1000)});
    var set = token(0, spot(1000, 1000));
    set.owner = 1;
    set.from_unit = ravager;
    set.kind = .ravager_burrow;
    try s.apply(.{ .token_added = set });
    set.id = 1;
    set.kind = .corrosive_bile;
    set.survives_destruction = true;
    try s.apply(.{ .token_added = set });
    set.id = 2;
    set.kind = .creep_tumor;
    set.survives_destruction = false;
    set.stay_in_play = true;
    try s.apply(.{ .token_added = set });

    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try engine.casualties.destroy(&exec, ravager, &.{0}, false);
    try expect(s.state.public.findUnit(ravager).?.destroyed);
    try expectEqual(2, s.state.public.tokens.len);
    try expectEqual(1, s.state.public.tokens[0].id);
    try expectEqual(2, s.state.public.tokens[1].id);

    // Only STAY IN PLAY outlasts the Round (8.9.5).
    try s.apply(.round_cleaned_up);
    try expectEqual(1, s.state.public.tokens.len);
    try expectEqual(2, s.state.public.tokens[0].id);
}
