//! Game tests: the abilities of `abilities/protoss/unit_kits.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const at = GameScenario.at;
const WeaponStats = engine.rules.characteristics.WeaponStats;
const WeaponKeyword = std.meta.Child(@FieldType(WeaponStats, "keywords"));
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Both Protoss resource 1.
const protoss_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .daelaam } },
    .{ .card = .{ .tactical = .gate_chronoboosted } },
};

/// The keywords the named weapon attacks `target` with now.
fn keywordsOf(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: []const u8,
    target: engine.UnitId,
) ![]const WeaponKeyword {
    const reader = s.reader();
    const unit = reader.unit(attacker);
    const carried = engine.rules.loadout.loadout(
        reader.profile(attacker),
        unit.upgrades,
        @intCast(unit.models.len),
    );
    for (carried.slots()) |*slot| {
        if (!std.mem.eql(u8, slot.weapon.name, name)) continue;
        const stats = try engine.rules.characteristics.weapon(&reader, attacker, slot, target);
        return stats.keywords;
    }
    return error.NoSuchWeapon;
}

fn valueOf(keywords: []const WeaponKeyword, tag: std.meta.Tag(WeaponKeyword)) ?u8 {
    for (keywords) |keyword| {
        switch (keyword) {
            .precision => |value| if (tag == .precision) return value,
            .critical_hit => |value| if (tag == .critical_hit) return value,
            .instant => if (tag == .instant) return 0,
            else => {},
        }
    }
    return null;
}

fn evadeGranted(s: *GameScenario, defender: engine.UnitId, attacker: engine.UnitId) bool {
    const reader = s.reader();
    var question: engine.rules.question.Question = .{ .evade_granted = .{
        .defender = defender,
        .attacker = attacker,
    } };
    engine.rules.ask.ask(&reader, defender, &question);
    return question.evade_granted.granted;
}

test "Farsight grants a friend within 12 inches an Evade Roll" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try s.put(0, .high_templar, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.farsight},
    });
    const friend = try s.put(0, .zealot, .{ .at = &.{at(1800, 1000)} });
    const far = try s.put(0, .zealot, .{ .at = &.{at(2600, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1000, 2000)} });
    try s.deal(0, protoss_cards);
    try s.activation(.movement, 0);

    const refused = try s.use(.{
        .unit = templar,
        .ability = .farsight,
        .targets = &.{.{ .unit = far }},
        .payment = &.{0},
    });
    try expectEqual(.target_out_of_range, refused.rejected);
    const hostile = try s.use(.{
        .unit = templar,
        .ability = .farsight,
        .targets = &.{.{ .unit = enemy }},
        .payment = &.{0},
    });
    try expectEqual(.target_illegal, hostile.rejected);
    try expect(!evadeGranted(&s, friend, enemy));
    try expect((try s.use(.{
        .unit = templar,
        .ability = .farsight,
        .targets = &.{.{ .unit = friend }},
        .payment = &.{0},
    })) == .accepted);
    try expect(evadeGranted(&s, friend, enemy));
    try expect(!evadeGranted(&s, far, enemy));
}

test "Precognition: the Praetor Guard may always roll Evade" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const guard = try s.put(0, .praetor_guard, .{ .at = &.{at(1000, 1000)} });
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1300, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
    try expect(evadeGranted(&s, guard, enemy));
    try expect(!evadeGranted(&s, zealot, enemy));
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
    const name = "Particle Disruptors";
    try expectEqual(null, valueOf(try keywordsOf(&s, stalker, name, enemy), .instant));
    try s.apply(.{ .activation_marked = .{ .unit = enemy, .phase = .assault } });
    try expectEqual(0, valueOf(try keywordsOf(&s, stalker, name, enemy), .instant));
    try expectEqual(null, valueOf(try keywordsOf(&s, stalker, "Stomp", enemy), .instant));
}

test "For the Ancients: PRECISION (1) at targets more than 8 inches away" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const immortal = try s.put(0, .immortal, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.for_the_ancients},
    });
    const near = try s.put(1, .marine, .{ .at = &.{at(1600, 1000)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(2200, 1000)} });
    const gun = "Left Photon Disruptor";
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, gun, near), .precision));
    try expectEqual(1, valueOf(try keywordsOf(&s, immortal, gun, far), .precision));
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, "Stomp", far), .precision));
}

test "Fury Unyielding: CRITICAL HIT (1) when both are within 3 inches of one marker" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const immortal = try s.put(0, .immortal, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.fury_unyielding},
    });
    const contesting = try s.put(1, .marine, .{ .at = &.{at(1600, 1000)} });
    const outside = try s.put(1, .marine, .{ .at = &.{at(2400, 1000)} });
    for (0..s.view().markers.len) |index| s.marker(@intCast(index), .{
        .position = at(4000, 2800),
    });
    s.marker(0, .{ .position = at(1300, 1000) });
    // A second marker the far Marine alone is near.
    s.marker(1, .{ .position = at(2600, 1000) });
    const gun = "Left Photon Disruptor";
    const critical = .critical_hit;
    try expectEqual(1, valueOf(try keywordsOf(&s, immortal, gun, contesting), critical));
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, gun, outside), critical));
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, "Stomp", contesting), critical));
    s.marker(0, .{ .position = at(1300, 1000), .on_battlefield = false });
    try expectEqual(null, valueOf(try keywordsOf(&s, immortal, gun, contesting), critical));
}

test "We Stand as One: PRECISION (2) against an enemy a friend is also Engaged with" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.we_stand_as_one},
    });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    const blades = "Psi Blades";
    try expectEqual(null, valueOf(try keywordsOf(&s, zealot, blades, enemy), .precision));
    _ = try s.put(0, .zealot, .{ .at = &.{at(1300, 1000)} });
    try expectEqual(2, valueOf(try keywordsOf(&s, zealot, blades, enemy), .precision));
}

test "Sentenced to Death: Zeratul's close combat gains CRITICAL HIT (2) on the chosen enemy" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zeratul = try s.put(0, .zeratul, .{ .at = &.{at(1000, 1000)} });
    const friend = try s.put(0, .zealot, .{ .at = &.{at(1000, 1500)} });
    const sentenced = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    const spared = try s.put(1, .marine, .{ .at = &.{at(3500, 1500)} });
    try s.deal(0, protoss_cards);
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
        const against = valueOf(try keywordsOf(&s, zeratul, weapon.name, sentenced), .critical_hit);
        const other = valueOf(try keywordsOf(&s, zeratul, weapon.name, spared), .critical_hit);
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
    try s.deal(0, protoss_cards);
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
    try s.deal(0, protoss_cards);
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
    try s.deal(0, protoss_cards);
    // As after an attack that left nothing Engaged: an unengaged Unit cannot even activate.
    try s.phase(1, .combat);
    try s.apply(.{ .unit_activated = .{ .unit = zeratul } });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = zeratul, .stage = .after_action } });

    const refused = try s.use(.{ .unit = zeratul, .ability = .shadow_strike, .payment = &.{0} });
    try expectEqual(.unit_not_engaged, refused.rejected);
}

test "Zealous Charge: the active Unit gains BUFF Speed (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(1000, 1000), at(1000, 1200) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, protoss_cards);
    try s.activation(.movement, 0);

    const before = engine.rules.characteristics.speed(&s.reader(), zealots).?;
    const result = try s.command(0, .{ .use_ability = .{
        .unit = zealots,
        .owner = .{ .card = 1 },
        .ability = .zealous_charge,
        .targets = &.{},
        .payment = &.{},
    } });
    try expect(result == .accepted);
    try expectEqual(before + 2, engine.rules.characteristics.speed(&s.reader(), zealots).?);
}

/// Player 1 shoots player 0's Zealot; every die hits and none is saved. A second Zealot keeps
/// the Phase from ending with the attack.
const Shot = struct {
    s: GameScenario,

    const zealot = 1;
    const marauder = 2;

    fn init(attacker: data.UnitProfileId) !Shot {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        _ = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)}, .upgrades = &.{.zealous_round} });
        const second: []const Point = &.{ at(1800, 1000), at(1800, 1200) };
        _ = try s.put(1, attacker, .{ .at = second[0..if (attacker == .marauder) 2 else 1] });
        _ = try s.put(0, .zealot, .{ .at = &.{at(1000, 2500)} });
        try s.deal(0, protoss_cards);
        try s.activation(.assault, 1);
        return .{ .s = s };
    }

    fn fire(shot: *Shot) !void {
        const hits: []const engine.Event.DieFace = &.{ 6, 6, 6, 6 };
        const count: usize = if (shot.s.unitOf(marauder).models.len == 2) 4 else 2;
        const misses: []const engine.Event.DieFace = &@as([8]engine.Event.DieFace, @splat(1));
        const faces = try std.mem.concat(
            shot.s.arena.allocator(),
            engine.Event.DieFace,
            &.{ hits[0..count], misses },
        );
        try shot.s.forceDice(faces);
        const result = try shot.s.command(1, .{ .ranged_attack = .{
            .unit = marauder,
            .weapon = 0,
            .target = zealot,
        } });
        try expect(result == .accepted);
    }

    fn window(shot: *const Shot) ?engine.Decision.ReactionWindow {
        const top = shot.s.view().decisionTop() orelse return null;
        return if (top == .reaction_window) top.reaction_window else null;
    }

    fn damage(shot: *const Shot) u16 {
        return shot.s.unitOf(zealot).damage;
    }
};

/// What the Zealot takes when the window is declined.
fn unreducedDamage(attacker: data.UnitProfileId) !u16 {
    var shot = try Shot.init(attacker);
    defer shot.s.deinit();
    try shot.fire();
    try expect(shot.window() != null);
    _ = try shot.s.command(0, .decline_reaction);
    return shot.damage();
}

test "Zealous Round: count as Activated to take 2 off the Total Damage" {
    const unreduced = try unreducedDamage(.marauder);
    var shot = try Shot.init(.marauder);
    defer shot.s.deinit();
    try shot.fire();
    const result = try shot.s.command(0, .{ .react = .{
        .unit = Shot.zealot,
        .ability = .zealous_round,
    } });
    try expect(result == .accepted);
    try expectEqual(unreduced - 2, shot.damage());
    try expect(shot.s.reader().activatedThisPhase(Shot.zealot));
}

test "Zealous Round is not offered to an Activated Unit" {
    var shot = try Shot.init(.marauder);
    defer shot.s.deinit();
    try shot.s.deal(0, &.{});
    try shot.s.apply(.{ .activation_marked = .{ .unit = Shot.zealot, .phase = .assault } });
    try shot.fire();
    try expectEqual(null, shot.window());
}

test "Dae'uhl takes 2 off the Total Damage" {
    const unreduced = try unreducedDamage(.marauder);
    try expect(unreduced >= 3);
    var shot = try Shot.init(.marauder);
    defer shot.s.deinit();
    try shot.fire();
    const result = try shot.s.command(0, .{ .react = .{
        .unit = Shot.zealot,
        .ability = .daeuhl,
    } });
    try expect(result == .accepted);
    try expectEqual(unreduced - 2, shot.damage());
}

test "Dae'uhl leaves a Total Damage of at least 1" {
    try expectEqual(2, try unreducedDamage(.marine));
    var shot = try Shot.init(.marine);
    defer shot.s.deinit();
    try shot.fire();
    _ = try shot.s.command(0, .{ .react = .{ .unit = Shot.zealot, .ability = .daeuhl } });
    try expectEqual(1, shot.damage());
}

test "Dae'uhl counts the Damage Marker already on the Unit in the Total Damage" {
    var shot = try Shot.init(.marine);
    defer shot.s.deinit();
    try shot.s.apply(.{ .damage_added = .{
        .unit = Shot.zealot,
        .amount = 2,
        .non_lethal = true,
    } });
    try shot.fire();
    _ = try shot.s.command(0, .{ .react = .{ .unit = Shot.zealot, .ability = .daeuhl } });
    // 2 on the Marker and 2 from the shot, less the full 2.
    try expectEqual(2, shot.damage());
}

test "Leg Enhancements: this Unit performs a 2 inch Move action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.leg_enhancements},
    });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, protoss_cards);
    try s.activation(.movement, 0);

    var sent: engine.Command = .{ .use_ability = .{
        .unit = zealot,
        .owner = .{ .unit = zealot },
        .ability = .leg_enhancements,
        .targets = &.{},
        .payment = &.{0},
    } };
    try expectEqual(.end_illegal, (try s.command(0, sent)).rejected);
    sent.use_ability.path = .{ .to = at(1201, 1000) };
    try expectEqual(.path_too_long, (try s.command(0, sent)).rejected);
    sent.use_ability.path = .{ .to = at(1200, 1000) };
    try expect(try s.command(0, sent) == .accepted);
    try expectEqual(at(1200, 1000), s.unitOf(zealot).models[0].position);
}

test "R-131 Dae'uhl is answered only with the Unit receiving the Damage" {
    var shot = try Shot.init(.marauder);
    defer shot.s.deinit();
    try shot.fire();
    const other: engine.Command = .{ .react = .{ .unit = 3, .ability = .daeuhl } };
    try expectEqual(.not_eligible_now, (try shot.s.command(0, other)).rejected);
}
