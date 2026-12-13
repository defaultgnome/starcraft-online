//! Game tests: the abilities of `abilities/terran/nova.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const terran_support = @import("terran_support.zig");
const accept = terran_support.accept;
const accepted = terran_support.accepted;
const armed_forces = terran_support.armed_forces;
const beginHeroTurn = terran_support.beginHeroTurn;
const command_post = terran_support.command_post;
const exhausted = terran_support.exhausted;
const listed = terran_support.listed;
const movementTurn = terran_support.movementTurn;
const open_ground = terran_support.open_ground;
const refusal = terran_support.refusal;
const seat = terran_support.seat;
const windowOpen = terran_support.windowOpen;

const spent_barracks: engine.CardState = .{
    .card = .{ .tactical = .barracks },
    .exhausted = true,
};

const spent_academy: engine.CardState = .{
    .card = .{ .tactical = .academy },
    .exhausted = true,
};

/// Nova's four dice come up two CRITICAL HITs and two misses.
const two_hits: [4]engine.Event.DieFace = .{ 6, 6, 1, 1 };

const rifle = .c_20a_canister_rifle;

/// Nova's `attack_resolved` against `enemy`, as the attack sequence reports it.
fn report(
    s: *GameScenario,
    nova: engine.UnitId,
    enemy: engine.UnitId,
    weapon: data.WeaponId,
    supply_reduced: u8,
) !void {
    try s.notify(.{ .attack_resolved = .{
        .unit = nova,
        .weapon = weapon,
        .target = enemy,
        .damage_dealt = 2,
        .supply_reduced = supply_reduced,
        .destroyed = false,
    } });
}

fn hiddenAfterHold(profile: data.UnitProfileId, distance: i32) !bool {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try s.put(0, profile, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1000 + distance, 1000)} });
    try s.apply(.{ .status_changed = .{ .unit = enemy, .status = .hidden, .on = true } });
    try beginHeroTurn(&s, nova, .movement);
    try expect(try s.command(0, .{ .hold = .{ .unit = nova } }) == .accepted);
    return s.unitOf(enemy).statuses.hidden;
}

fn status(s: *GameScenario, unit: engine.UnitId, kind: engine.StatusKind, on: bool) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = kind, .on = on } });
}

/// Nova (Stealth), Stationary, 8 inches from `profile`.
const Shot = struct {
    s: GameScenario,
    nova: engine.UnitId,
    target: engine.UnitId,

    fn init(profile: data.UnitProfileId, positions: []const Point) !Shot {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const nova = try s.put(0, .nova_stealth, .{ .at = &.{at(1000, 1000)} });
        const target = try s.put(1, profile, .{ .at = positions });
        try s.deal(0, &.{command_post});
        try s.activation(.assault, 0);
        try status(&s, nova, .stationary, true);
        return .{ .s = s, .nova = nova, .target = target };
    }

    fn fire(shot: *Shot) !void {
        _ = try accepted(&shot.s, 0, .{ .ranged_attack = .{
            .unit = shot.nova,
            .weapon = 0,
            .target = shot.target,
        } });
    }

    /// The window comes before the roll to hit.
    fn headShot(shot: *Shot) !void {
        try expect(windowOpen(&shot.s));
        try shot.s.forceDice(&two_hits);
        _ = try accepted(&shot.s, 0, .{ .react = .{
            .unit = shot.nova,
            .ability = .head_shot,
            .payment = &.{0},
        } });
    }
};

fn declared(unit: engine.UnitId, weapon: data.WeaponId, target: engine.UnitId) engine.Trigger {
    return .{ .attack_declared = .{ .unit = unit, .weapon = weapon, .target = target } };
}

/// Whether the Unit's own Reaction is offered as it declares `weapon`.
fn eligible(
    s: *GameScenario,
    ability: data.AbilityId,
    unit: engine.UnitId,
    weapon: data.WeaponId,
    target: engine.UnitId,
) bool {
    const reader = s.reader();
    return engine.abilities.ability(ability).eligible.?(&reader, .{
        .player = 0,
        .owner = .{ .unit = unit },
        .ability = ability,
        .trigger = declared(unit, weapon, target),
    });
}

fn precisionOf(keywords: anytype) u8 {
    for (keywords) |keyword| {
        if (keyword == .precision) return keyword.precision;
    }
    return 0;
}

test "Tactical Stealth Suit: HIDDEN after the Unit fully resolves an Action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try s.put(0, .nova_stealth, .{ .at = &.{at(1000, 1000)} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 2000)} });
    _ = try s.put(1, .zergling, .{ .at = &.{at(3000, 1000)} });
    try beginHeroTurn(&s, nova, .movement);
    try expect(!s.unitOf(nova).statuses.hidden);
    try expect(try s.command(0, .{ .hold = .{ .unit = nova } }) == .accepted);
    try expect(s.unitOf(nova).statuses.hidden);
    try expect(!s.unitOf(marine).statuses.hidden);
}

test "Operational Efficiency: a Supply reduced by the rifle readies a non-Unique card" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try s.put(0, .nova_stealth, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    try s.deal(0, &.{ spent_academy, spent_barracks });
    try beginHeroTurn(&s, nova, .assault);
    try report(&s, nova, enemy, .c_20a_canister_rifle, 0);
    try report(&s, nova, enemy, .combat_knife, 1);
    try expect(exhausted(&s, 1));
    try report(&s, nova, enemy, .c_20a_canister_rifle, 1);
    try expect(!exhausted(&s, 1));
    // The Academy is Unique.
    try expect(exhausted(&s, 0));
}

test "R-140 Operational Efficiency: the only eligible card is readied without asking" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try s.put(0, .nova_stealth, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    try s.deal(0, &.{spent_barracks});
    try beginHeroTurn(&s, nova, .assault);
    try report(&s, nova, enemy, .c_20a_canister_rifle, 1);
    try expect(!exhausted(&s, 0));
    try expectEqual(.unit_turn, std.meta.activeTag(s.view().decisionTop().?));
}

test "Operational Efficiency R-122: the player chooses among several cards" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try s.put(0, .nova_stealth, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    try s.deal(0, &.{ spent_barracks, spent_barracks });
    try beginHeroTurn(&s, nova, .assault);
    try report(&s, nova, enemy, .c_20a_canister_rifle, 1);
    const asked = s.view().decisionTop().?.choice;
    try expectEqual(2, asked.option_count);
    try expectEqual(0, asked.option_default);
    // Only the chooser's view names each option: the card it readies.
    const named = (try engine.view(s.arena.allocator(), &s.state, 0)).choice_options;
    try expectEqual(2, named.len);
    try expectEqual(engine.ChoiceOption{ .ready_card = 0 }, named[0]);
    try expectEqual(engine.ChoiceOption{ .ready_card = 1 }, named[1]);
    try expectEqual(0, (try engine.view(s.arena.allocator(), &s.state, 1)).choice_options.len);
    try expectEqual(0, (try engine.view(s.arena.allocator(), &s.state, null)).choice_options.len);
    try expect(try s.command(0, .{ .choose = .{ .option = 1 } }) == .accepted);
    try expect(exhausted(&s, 0));
    try expect(!exhausted(&s, 1));
}

test "Ghost Visor: enemies Within 6\" lose HIDDEN" {
    for ([_]data.UnitProfileId{ .nova_assault, .nova_stealth }) |nova| {
        try expect(!try hiddenAfterHold(nova, 600));
        try expect(try hiddenAfterHold(nova, 900));
    }
}

test "Phase Reactor Suit: an Unengaged Nova resolves PLACE (6)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try s.put(0, .nova_assault, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(&s, nova, .assault);
    var used = GameScenario.Use{ .unit = nova, .ability = .phase_reactor_suit };
    used.payment = &.{0};
    used.path = .{ .to = at(1700, 1000) };
    try expect(try s.use(used) == .rejected);
    used.path = .{ .to = at(1550, 1000) };
    try accept(&s, used);
    try expectEqual(1550, s.unitOf(nova).models[0].position.x);
}

test "Phase Reactor Suit: refused while Engaged" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try s.put(0, .nova_assault, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .zergling, .{ .at = &.{at(1150, 1000)} });
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(&s, nova, .assault);
    var used = GameScenario.Use{ .unit = nova, .ability = .phase_reactor_suit };
    used.payment = &.{0};
    used.path = .{ .to = at(700, 1000) };
    try expectEqual(engine.Rejection.unit_engaged, try refusal(&s, used));
    try expect(!try listed(&s, nova, .phase_reactor_suit));
}

test "Head Shot: the C-20A Canister Rifle does 3 Damage a die, once per Game" {
    var shot = try Shot.init(.goliath, &.{at(1800, 1000)});
    defer shot.s.deinit();
    try shot.fire();
    try shot.headShot();
    // Two dice past the Armour Pool: 6 Damage, not the printed 4.
    try expectEqual(6, shot.s.unitOf(shot.target).damage);
    const nova = shot.s.unitOf(shot.nova);
    try expectEqual(data.AbilityId.head_shot, nova.used_game[0]);
}

test "Head Shot: CONCENTRATED FIRE (1) removes only one Model" {
    var shot = try Shot.init(.zergling, &.{ at(1800, 1000), at(1900, 1000), at(2000, 1000) });
    defer shot.s.deinit();
    try shot.fire();
    try shot.headShot();
    const top = shot.s.view().decisionTop().?;
    if (top == .casualties) _ = try accepted(&shot.s, 1, .timeout);
    try expectEqual(2, shot.s.unitOf(shot.target).models.len);
}

test "Head Shot needs Nova Stationary" {
    var shot = try Shot.init(.goliath, &.{at(1800, 1000)});
    defer shot.s.deinit();
    try status(&shot.s, shot.nova, .stationary, false);
    try shot.fire();
    try expect(!windowOpen(&shot.s));
}

// An Engaged Unit's Ranged Attack is refused before any window, so the ability is asked.
test "Head Shot needs Nova Unengaged" {
    var shot = try Shot.init(.goliath, &.{at(1800, 1000)});
    defer shot.s.deinit();
    try expect(eligible(&shot.s, .head_shot, shot.nova, rifle, shot.target));
    _ = try shot.s.put(1, .zergling, .{ .at = &.{at(870, 1000)} });
    try expect(!eligible(&shot.s, .head_shot, shot.nova, rifle, shot.target));
}

test "Super Stimpack: BUFF Speed (2) and PRECISION (2) on every weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try s.put(0, .nova_assault, .{ .at = &.{at(1000, 1000)} });
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);
    const before = engine.rules.characteristics.speed(&s.reader(), nova).?;

    try expect((try s.use(.{
        .unit = nova,
        .ability = .super_stimpack,
        .payment = &.{0},
    })) == .accepted);
    try expectEqual(before + 2, engine.rules.characteristics.speed(&s.reader(), nova).?);
    const reader = s.reader();
    const carried = engine.rules.loadout.loadout(reader.profile(nova), &.{}, 1);
    try expect(carried.count > 0);
    for (carried.slots()) |*slot| {
        const stats = try engine.rules.characteristics.weapon(&reader, nova, slot, null);
        try expectEqual(2, precisionOf(stats.keywords));
    }
}
