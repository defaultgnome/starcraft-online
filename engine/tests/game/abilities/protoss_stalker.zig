//! Game tests: the abilities of `abilities/protoss/stalker.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const protoss_support = @import("protoss_support.zig");
const terran_support = @import("terran_support.zig");
const begin = terran_support.begin;
const keywordsOf = protoss_support.keywordsOf;
const open_ground = protoss_support.open_ground;
const positionOf = protoss_support.positionOf;
const table = terran_support.table;
const templar_caste = protoss_support.templar_caste;
const valueOf = protoss_support.valueOf;
const warp_prism = protoss_support.warp_prism;

fn offered(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !bool {
    const listed = try engine.query.usableAbilities(s.arena.allocator(), s.view(), unit);
    for (listed) |option| {
        if (option.ability == ability) return true;
    }
    return false;
}

test "R-172 two Stalkers or two Ravagers deploy with Squadron's 4\" Coherency" {
    for ([_]data.UnitProfileId{ .stalker, .ravager }) |profile| {
        var s = GameScenario.init(table);
        defer s.deinit();
        s.dataBaseSizes();
        try begin(&s, 0);
        const unit = try s.unit(0, profile, 2, &.{});
        // 80 mm Bases: a radius of 157.
        const deploy: engine.Command = .{ .deploy = .{
            .unit = unit,
            .from = at(900, -157),
            .to = at(900, 157),
        } };
        try expect(try s.command(0, deploy) == .accepted);
        try expect(s.unitOf(unit).in_coherency);
        try expectEqual(2, s.unitOf(unit).models.len);
    }
}

test "Blink: PLACE (6), never Within Engagement Range" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = GameScenario.Use{ .unit = stalker, .ability = .blink, .payment = &.{0} };
    try expectEqual(.end_illegal, (try s.use(used)).rejected);
    used.path = .{ .to = at(1900, 1000) };
    try expectEqual(.target_out_of_range, (try s.use(used)).rejected);
    // A Stalker's Base is far enough from there to be within 6", but not clear of the Marine.
    used.path = .{ .to = at(1400, 1000) };
    try expect((try s.use(used)) == .accepted);
    try expectEqual(at(1400, 1000), positionOf(&s, stalker));
}

test "Blink: refused into Engagement Range even in the Assault Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1700, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);
    var used = GameScenario.Use{ .unit = stalker, .ability = .blink, .payment = &.{0} };
    used.path = .{ .to = at(1550, 1000) };
    try expectEqual(.end_illegal, (try s.use(used)).rejected);
}

test "Blink, Phase and Void Blink: listed by what no path changes" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(500, 500)} });
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    const engaged = try s.put(0, .zeratul, .{ .at = &.{at(2000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2150, 1000)} });
    try s.deal(0, &.{ templar_caste, warp_prism });
    try s.activation(.movement, 0);
    try expect(try offered(&s, stalker, .blink));
    try expect(try offered(&s, stalker, .phase));
    try s.activation(.assault, 0);
    try expect(try offered(&s, zeratul, .void_blink));
    try expect(!try offered(&s, engaged, .void_blink));
}

test "R-100 Path of Shadows: HIDDEN until the Unit performs another action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.path_of_shadows},
    });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{templar_caste});
    try s.activation(.movement, 0);

    var used = GameScenario.Use{ .unit = stalker, .ability = .path_of_shadows };
    used.payment = &.{0};
    try expect((try s.use(used)) == .accepted);
    try expect(s.unitOf(stalker).statuses.hidden);
    try expect((try s.command(0, .{ .hold = .{ .unit = stalker } })) == .accepted);
    try expect(!s.unitOf(stalker).statuses.hidden);
}

test "Fury of the Nerazim: INSTANT against an enemy already Activated this Phase" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.fury_of_the_nerazim},
    });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1800, 1000)} });
    try s.phase(1, .assault);
    const name = .particle_disruptors;
    try expectEqual(null, valueOf(try keywordsOf(&s, stalker, name, enemy), .instant));
    try s.apply(.{ .activation_marked = .{ .unit = enemy, .phase = .assault } });
    try expectEqual(0, valueOf(try keywordsOf(&s, stalker, name, enemy), .instant));
    try expectEqual(null, valueOf(try keywordsOf(&s, stalker, .stomp, enemy), .instant));
}
