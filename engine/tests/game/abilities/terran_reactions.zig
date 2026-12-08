//! Game tests: the abilities of `abilities/terran/reactions.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const WeaponKeyword = @FieldType(engine.Effect.KeywordGrant, "keyword");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
const sixes: [24]engine.Event.DieFace = @splat(6);
const ones: [24]engine.Event.DieFace = @splat(1);
/// Resource 1.
const command_post: engine.CardState = .{ .card = .{ .faction = .terran_armed_forces } };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    upgrades: []const data.UpgradeId,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, @intCast(positions.len), upgrades);
    try s.place(id, positions);
    return id;
}

fn turn(s: *GameScenario, phase: engine.Phase) !void {
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = 0 } });
}

fn status(s: *GameScenario, unit: engine.UnitId, kind: engine.StatusKind, on: bool) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = kind, .on = on } });
}

fn accepted(
    s: *GameScenario,
    player: engine.PlayerId,
    sent: engine.Command,
) ![]const engine.Event {
    const result = try s.command(player, sent);
    if (result == .rejected) return error.CommandRejected;
    return result.accepted;
}

fn rolled(events: []const engine.Event, purpose: engine.DicePurpose) usize {
    var count: usize = 0;
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == purpose) {
            count += event.dice_rolled.results.len;
        }
    }
    return count;
}

/// The Damage Pool after the Armour Roll.
fn failedSaves(events: []const engine.Event) ?u8 {
    for (events) |event| {
        if (event == .attack_pools and event.attack_pools.stage == .armour) {
            return event.attack_pools.damage;
        }
    }
    return null;
}

fn windowOpen(s: *const GameScenario) bool {
    const top = s.state.public.decisionTop() orelse return false;
    return top == .reaction_window;
}

/// Four Marines fire on `profile`, whose owner holds `card` and has Marines out of the way.
const Volley = struct {
    s: GameScenario,
    marines: engine.UnitId,
    target: engine.UnitId,
    bystanders: engine.UnitId,

    fn init(profile: data.UnitProfileId, card: data.TacticalCardId) !Volley {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const marines = try put(&s, 0, .marine, &.{}, &.{
            at(1000, 1000), at(1000, 1150), at(1000, 1300), at(1000, 1450),
        });
        const target = try put(&s, 1, profile, &.{}, &.{at(1800, 1200)});
        const bystanders = try put(&s, 1, .marine, &.{}, &.{at(3000, 2500)});
        // The scenario outlives this frame, and `card` is not comptime-known.
        const held: engine.CardState = .{ .card = .{ .tactical = card } };
        s.state.public.players[1].cards = try s.arena.allocator().dupe(engine.CardState, &.{held});
        try turn(&s, .assault);
        return .{ .s = s, .marines = marines, .target = target, .bystanders = bystanders };
    }

    /// Every die hits.
    fn fire(v: *Volley) !void {
        try v.s.forceDice(&sixes);
        _ = try accepted(&v.s, 0, .{ .ranged_attack = .{
            .unit = v.marines,
            .weapon = 0,
            .target = v.target,
        } });
    }

    /// Answers the `armour_roll` window; every save fails.
    fn answer(v: *Volley, sent: engine.Command) ![]const engine.Event {
        try v.s.forceDice(&ones);
        return accepted(&v.s, 1, sent);
    }

    fn react(v: *const Volley, ability: data.AbilityId) engine.Command {
        return .{ .react = .{ .unit = v.target, .ability = ability } };
    }
};

fn savedByTough(profile: data.UnitProfileId, card: data.TacticalCardId, id: data.AbilityId) !u8 {
    var plain = try Volley.init(profile, card);
    defer plain.s.deinit();
    try plain.fire();
    const without = failedSaves(try plain.answer(.decline_reaction)).?;
    var used = try Volley.init(profile, card);
    defer used.s.deinit();
    try used.fire();
    try expect(windowOpen(&used.s));
    const with = failedSaves(try used.answer(used.react(id))).?;
    return without - with;
}

test "Infantry Armor: a Biological Unit gains TOUGH (1) for this roll" {
    try expectEqual(1, try savedByTough(.marauder, .engineering_bay, .infantry_armor));
}

test "Vehicle Plating: a Mechanical Unit gains TOUGH (1) for this roll" {
    try expectEqual(1, try savedByTough(.goliath, .armory, .vehicle_plating));
}

test "the plating cards are for their own Combat Tag" {
    var bio = try Volley.init(.marauder, .armory);
    defer bio.s.deinit();
    try bio.fire();
    try expect(!windowOpen(&bio.s));
    var tank = try Volley.init(.goliath, .engineering_bay);
    defer tank.s.deinit();
    try tank.fire();
    try expect(!windowOpen(&tank.s));
}

test "R-131 an armour card is used for the Unit making the roll, and no other" {
    var v = try Volley.init(.marauder, .engineering_bay);
    defer v.s.deinit();
    try v.fire();
    const other: engine.Command = .{ .react = .{
        .unit = v.bystanders,
        .ability = .infantry_armor,
    } };
    try expectEqual(.not_eligible_now, (try v.s.command(1, other)).rejected);
    _ = try v.answer(v.react(.infantry_armor));
    const target = v.s.state.public.findUnit(v.target).?;
    try expectEqual(data.AbilityId.infantry_armor, target.used_round[0]);
}

test "Crystalline Alloy: DODGE (2) takes two CRITICAL HIT dice back for this roll" {
    var v = try Volley.init(.goliath, .vanadium_plating);
    defer v.s.deinit();
    try v.s.apply(.{ .effect_added = .{ .unit = v.marines, .effect = .{
        .source = .infantry_weapons,
        .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .{ .critical_hit = 2 } } },
    } } });
    try v.fire();
    const events = try v.answer(v.react(.crystalline_alloy));
    // All 8 hits are saved against: none stayed past the Armour Pool.
    try expectEqual(8, rolled(events, .armour));
}

/// Nova's four dice come up two CRITICAL HITs and two misses.
const two_hits: [4]engine.Event.DieFace = .{ 6, 6, 1, 1 };
const rifle = "C-20A Canister Rifle";

/// Nova (Stealth), Stationary, 8 inches from `profile`.
const Shot = struct {
    s: GameScenario,
    nova: engine.UnitId,
    target: engine.UnitId,

    fn init(profile: data.UnitProfileId, positions: []const Point) !Shot {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const nova = try put(&s, 0, .nova_stealth, &.{}, &.{at(1000, 1000)});
        const target = try put(&s, 1, profile, &.{}, positions);
        s.state.public.players[0].cards = &.{command_post};
        try turn(&s, .assault);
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

test "Head Shot: the C-20A Canister Rifle does 3 Damage a die, once per Game" {
    var shot = try Shot.init(.goliath, &.{at(1800, 1000)});
    defer shot.s.deinit();
    try shot.fire();
    try shot.headShot();
    // Two dice past the Armour Pool: 6 Damage, not the printed 4.
    try expectEqual(6, shot.s.state.public.findUnit(shot.target).?.damage);
    const nova = shot.s.state.public.findUnit(shot.nova).?;
    try expectEqual(data.AbilityId.head_shot, nova.used_game[0]);
}

test "Head Shot: CONCENTRATED FIRE (1) removes only one Model" {
    var shot = try Shot.init(.zergling, &.{ at(1800, 1000), at(1900, 1000), at(2000, 1000) });
    defer shot.s.deinit();
    try shot.fire();
    try shot.headShot();
    const top = shot.s.state.public.decisionTop().?;
    if (top == .casualties) _ = try accepted(&shot.s, 1, .timeout);
    try expectEqual(2, shot.s.state.public.findUnit(shot.target).?.models.len);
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
    _ = try put(&shot.s, 1, .zergling, &.{}, &.{at(870, 1000)});
    try expect(!eligible(&shot.s, .head_shot, shot.nova, rifle, shot.target));
}

fn declared(unit: engine.UnitId, weapon: []const u8, target: engine.UnitId) engine.Trigger {
    return .{ .attack_declared = .{ .unit = unit, .weapon = weapon, .target = target } };
}

/// Whether the Unit's own Reaction is offered as it declares `weapon`.
fn eligible(
    s: *GameScenario,
    ability: data.AbilityId,
    unit: engine.UnitId,
    weapon: []const u8,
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

// Data gap D2 (template sizes) blocks Smart Shells and Shaped Blast end to end: a Unit in SIEGE
// MODE fires only its Shock Cannon, a template weapon that cannot be targeted yet. So they are
// asked directly, and resolved on a hand-built attack.

/// A Siege Tank with `upgrade`, in SIEGE MODE, and Marines.
const Tank = struct {
    s: GameScenario,
    tank: engine.UnitId,
    target: engine.UnitId,

    const cannon = "Shock Cannon";

    fn init(upgrade: data.UpgradeId) !Tank {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const tank = try put(&s, 0, .siege_tank, &.{upgrade}, &.{at(1000, 1000)});
        const target = try put(&s, 1, .marine, &.{}, &.{at(2000, 1000)});
        try turn(&s, .assault);
        try status(&s, tank, .siege_mode, true);
        return .{ .s = s, .tank = tank, .target = target };
    }

    fn grant(t: *Tank, ability: data.AbilityId) engine.questions.TargetingGrant {
        var question: engine.questions.Question = .{ .targeting_grant = .{
            .attacker = t.tank,
            .target = t.target,
            .weapon_name = cannon,
        } };
        const reader = t.s.reader();
        const holder: engine.abilities.Holder = .{
            .owner = .{ .player = 0, .owner = .{ .unit = t.tank } },
        };
        engine.abilities.ability(ability).answer.?(&reader, holder, &question);
        return question.targeting_grant;
    }

    /// The keywords the attack waiting on the Reaction has once it resolves.
    fn resolved(t: *Tank, ability: data.AbilityId) ![]const WeaponKeyword {
        var exec = engine.Exec.init(t.s.arena.allocator(), &t.s.state);
        try engine.sequence.start(&exec, .{
            .attacker = t.tank,
            .weapon = cannon,
            .target = t.target,
            .phase = .assault,
            .acting_models = &.{.{ .unit = t.tank, .model = 0 }},
            .long_range_models = 0,
            .casualty_rule = .any,
        });
        var ctx: engine.Ctx = .{
            .exec = &exec,
            .reader = t.s.reader(),
            .player = 0,
            .ability = ability,
            .resolving_floor = @intCast(t.s.state.resolving.len),
        };
        try engine.abilities.ability(ability).resolve.?(&ctx, .{
            .player = 0,
            .owner = .{ .unit = t.tank },
            .ability = ability,
            .acting_unit = null,
            .targets = &.{},
            .trigger = declared(t.tank, cannon, t.target),
        });
        return t.s.state.resolving[t.s.state.resolving.len - 1].kind.attack.keywords_added;
    }
};

test "Smart Shells: INDIRECT FIRE and LONG RANGE (24), in SIEGE MODE only" {
    var t = try Tank.init(.smart_shells);
    defer t.s.deinit();
    try expect(eligible(&t.s, .smart_shells, t.tank, Tank.cannon, t.target));
    const grant = t.grant(.smart_shells);
    try expect(grant.indirect_fire);
    try expectEqual(24, grant.long_range_inches);
    const keywords = try t.resolved(.smart_shells);
    try expectEqual(2, keywords.len);
    try expect(keywords[0] == .indirect_fire);
    try expectEqual(24, keywords[1].long_range_inches);
    try status(&t.s, t.tank, .siege_mode, false);
    try expect(!eligible(&t.s, .smart_shells, t.tank, Tank.cannon, t.target));
}

test "Shaped Blast: PINPOINT and LOCKED IN (4), in SIEGE MODE only" {
    var t = try Tank.init(.shaped_blast);
    defer t.s.deinit();
    try expect(eligible(&t.s, .shaped_blast, t.tank, Tank.cannon, t.target));
    try expect(t.grant(.shaped_blast).pinpoint);
    const keywords = try t.resolved(.shaped_blast);
    try expectEqual(2, keywords.len);
    try expect(keywords[0] == .pinpoint);
    try expectEqual(4, keywords[1].locked_in);
    try status(&t.s, t.tank, .siege_mode, false);
    try expect(!eligible(&t.s, .shaped_blast, t.tank, Tank.cannon, t.target));
}

/// Marines with Combat Shield, used or not in the Movement Phase, and an enemy beside them.
const Shielded = struct {
    s: GameScenario,
    marines: engine.UnitId,
    enemy: engine.UnitId,

    fn init(profile: data.UnitProfileId, used: bool) !Shielded {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const marines = try put(&s, 0, .marine, &.{.combat_shield}, &.{
            at(1000, 1000), at(1000, 1150),
        });
        const enemy = try put(&s, 1, profile, &.{}, &.{at(1130, 1000)});
        s.state.public.players[0].cards = &.{command_post};
        try turn(&s, .movement);
        if (used) {
            _ = try accepted(&s, 0, .{ .use_ability = .{
                .unit = marines,
                .owner = .{ .unit = marines },
                .ability = .combat_shield,
                .targets = &.{},
                .payment = &.{0},
            } });
        }
        return .{ .s = s, .marines = marines, .enemy = enemy };
    }
};

fn evadeDiceInCloseCombat(used: bool) !usize {
    var game = try Shielded.init(.zergling, used);
    defer game.s.deinit();
    game.s.state.public.decisions = &.{};
    game.s.state.resolving = &.{};
    try game.s.phase(1, .combat);
    try game.s.decide(.{ .activation = .{ .player = 1 } });
    try game.s.forceDice(&(sixes[0..2].* ++ ones[0..12].*));
    const events = try accepted(&game.s, 1, .{ .close_combat_attack = .{
        .unit = game.enemy,
        .weapon = 0,
        .target = game.marines,
    } });
    return rolled(events, .evade);
}

test "Combat Shield: an Evade Roll against a Close Combat Attack" {
    try expectEqual(0, try evadeDiceInCloseCombat(false));
    try expect(try evadeDiceInCloseCombat(true) > 0);
}
