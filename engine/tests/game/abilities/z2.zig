//! Game tests: the abilities of batch Z2.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const WeaponStats = engine.characteristics.WeaponStats;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Card 0 pays; the others own the abilities under test.
const zerg_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .zerg_swarm } },
    .{ .card = .{ .tactical = .lair } },
    .{ .card = .{ .tactical = .spawning_pool } },
    .{ .card = .{ .tactical = .hydralisk_den } },
    .{ .card = .{ .faction = .zagaras_swarm } },
    .{ .card = .{ .tactical = .evolution_chamber } },
};
const swarm = 0;
const lair = 1;
const pool = 2;
const den = 3;
const zagaras = 4;
const chamber = 5;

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

fn turn(s: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    s.state.public.players[0].cards = zerg_cards;
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = player } });
}

fn useCard(
    s: *GameScenario,
    unit: engine.UnitId,
    card: u8,
    ability: data.AbilityId,
) !engine.StepResult {
    return s.command(0, .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = card },
        .ability = ability,
        .targets = &.{},
        .payment = &.{},
    } });
}

/// The stats of the Unit's first weapon of `phase` against `target`.
fn statsOf(
    s: *GameScenario,
    attacker: engine.UnitId,
    phase: engine.Phase,
    target: engine.UnitId,
) !WeaponStats {
    const reader = s.reader();
    const carried = engine.targeting.loadoutOf(&reader, attacker);
    for (carried.slots()) |*slot| {
        if (!std.mem.eql(u8, @tagName(slot.weapon.phase), @tagName(phase))) continue;
        return engine.characteristics.weapon(&reader, attacker, slot, target);
    }
    return error.NoSuchWeapon;
}

fn keyword(
    stats: WeaponStats,
    tag: std.meta.Tag(std.meta.Child(@FieldType(WeaponStats, "keywords"))),
) ?u8 {
    for (stats.keywords) |held| {
        if (held != tag) continue;
        return switch (held) {
            .precision, .critical_hit => |value| value,
            else => 0,
        };
    }
    return null;
}

test "Predation: the active Unit's Close Combat Weapons gain INSTANT" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(1150, 1000)});
    try turn(&s, .combat, 0);
    try expectEqual(null, keyword(try statsOf(&s, roach, .combat, enemy), .instant));

    try expect((try useCard(&s, roach, lair, .predation)) == .accepted);
    try expectEqual(0, keyword(try statsOf(&s, roach, .combat, enemy), .instant));
    try expectEqual(null, keyword(try statsOf(&s, roach, .assault, enemy), .instant));
}

test "Feral Rage: the first Close Combat Weapon used gains PRECISION (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(1150, 1000)});
    try turn(&s, .combat, 0);

    try expect((try useCard(&s, roach, pool, .feral_rage)) == .accepted);
    const claws = try statsOf(&s, roach, .combat, enemy);
    try expectEqual(2, keyword(claws, .precision));
    try expectEqual(1, claws.spends.len);
    try expectEqual(null, keyword(try statsOf(&s, roach, .assault, enemy), .precision));
}

test "Missile Attacks: the first Ranged Weapon used gains PRECISION (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(1600, 1000)});
    try turn(&s, .assault, 0);

    try expect((try useCard(&s, roach, den, .missile_attacks)) == .accepted);
    const spines = try statsOf(&s, roach, .assault, enemy);
    try expectEqual(1, keyword(spines, .precision));
    try expectEqual(1, spines.spends.len);
    try expectEqual(null, keyword(try statsOf(&s, roach, .combat, enemy), .precision));
}

test "Scourge Queen: outnumbering the Engaged enemies gives INSTANT and PRECISION (4)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const lings = try put(&s, 0, .zergling, &.{}, &.{ at(1000, 1000), at(1000, 1120) });
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(1150, 1000)});
    try turn(&s, .combat, 0);

    try expect((try useCard(&s, lings, zagaras, .scourge_queen)) == .accepted);
    const claws = try statsOf(&s, lings, .combat, enemy);
    try expectEqual(0, keyword(claws, .instant));
    try expectEqual(4, keyword(claws, .precision));
}

test "Scourge Queen is refused without more models than the Engaged enemies" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const lings = try put(&s, 0, .zergling, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(1150, 1000)});
    try turn(&s, .combat, 0);

    const refused = try useCard(&s, lings, zagaras, .scourge_queen);
    try expectEqual(.target_illegal, refused.rejected);
}

fn evadeGranted(s: *GameScenario, defender: engine.UnitId, attacker: engine.UnitId) bool {
    const reader = s.reader();
    var question: engine.characteristics.Question = .{ .evade_granted = .{
        .defender = defender,
        .attacker = attacker,
        .attack_kind = .ranged,
    } };
    engine.characteristics.ask(&reader, defender, &question);
    return question.evade_granted.granted;
}

fn evadeModifier(s: *GameScenario, defender: engine.UnitId, attacker: engine.UnitId) i16 {
    const reader = s.reader();
    var question: engine.characteristics.Question = .{ .evade_roll = .{
        .defender = defender,
        .attacker = attacker,
    } };
    engine.characteristics.ask(&reader, defender, &question);
    return question.evade_roll.tally.modifier;
}

test "Mutating Carapace: Evade with +2 against the selected enemy alone" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const kerrigan = try put(&s, 0, .kerrigan, &.{}, &.{at(1000, 1000)});
    const chosen = try put(&s, 1, .marine, &.{}, &.{at(1800, 1000)});
    const other = try put(&s, 1, .marine, &.{}, &.{at(1800, 1500)});
    const far = try put(&s, 1, .marine, &.{}, &.{at(3500, 1000)});
    try turn(&s, .movement, 0);
    const use: engine.Command.UseAbility = .{
        .unit = kerrigan,
        .owner = .{ .unit = kerrigan },
        .ability = .mutating_carapace,
        .targets = &.{.{ .unit = far }},
        .payment = &.{swarm},
    };
    const refused = try s.command(0, .{ .use_ability = use });
    try expectEqual(.target_out_of_range, refused.rejected);

    var near = use;
    near.targets = &.{.{ .unit = chosen }};
    try expect((try s.command(0, .{ .use_ability = near })) == .accepted);
    try expect(evadeGranted(&s, kerrigan, chosen));
    try expectEqual(2, evadeModifier(&s, kerrigan, chosen));
    try expect(!evadeGranted(&s, kerrigan, other));
    try expectEqual(0, evadeModifier(&s, kerrigan, other));
}

/// Player 1 attacks player 0's Unit 1. Roaches stand by as Unit 3, so that the Phase does not
/// end with the attack.
const Attacked = struct {
    s: GameScenario,

    const victim = 1;
    const attacker = 2;

    fn init(
        phase: engine.Phase,
        profile: data.UnitProfileId,
        upgrades: []const data.UpgradeId,
        enemy: data.UnitProfileId,
    ) !Attacked {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        _ = try put(&s, 0, profile, upgrades, &.{at(1000, 1000)});
        const x: i32 = if (phase == .combat) 1150 else 1700;
        _ = try put(&s, 1, enemy, &.{}, &.{at(x, 1000)});
        _ = try put(&s, 0, .roach, &.{}, &.{at(1000, 2500)});
        try turn(&s, phase, 1);
        return .{ .s = s };
    }

    /// Leaves player 0 only this card, so that no other card's Reaction opens a window. The
    /// Faction Card of `zerg_cards` also pays.
    fn hold(a: *Attacked, card: u8) void {
        a.s.state.public.players[0].cards = zerg_cards[card..][0..1];
    }

    /// Every die to hit succeeds and every later one fails.
    fn forceHits(a: *Attacked, hit_count: usize) !void {
        const faces = try a.s.arena.allocator().alloc(engine.Event.DieFace, 40);
        @memset(faces[0..hit_count], 6);
        @memset(faces[hit_count..], 1);
        try a.s.forceDice(faces);
    }

    fn attack(a: *Attacked, weapon: u8) !engine.StepResult {
        const sent: engine.Command = if (a.s.state.public.phase == .combat)
            .{ .close_combat_attack = .{ .unit = attacker, .target = victim, .weapon = weapon } }
        else
            .{ .ranged_attack = .{ .unit = attacker, .target = victim, .weapon = weapon } };
        const result = try a.s.command(1, sent);
        try expect(result == .accepted);
        return result;
    }

    fn window(a: *const Attacked) ?engine.Decision.ReactionWindow {
        const top = a.s.state.public.decisionTop() orelse return null;
        return if (top == .reaction_window) top.reaction_window else null;
    }

    fn react(
        a: *Attacked,
        unit: engine.UnitId,
        ability: data.AbilityId,
        payment: []const engine.CardIndex,
    ) !engine.StepResult {
        return a.s.command(0, .{ .react = .{
            .unit = unit,
            .ability = ability,
            .payment = payment,
        } });
    }

    fn decline(a: *Attacked) !engine.StepResult {
        return a.s.command(0, .decline_reaction);
    }

    fn damage(a: *const Attacked) u16 {
        return a.s.state.public.findUnit(victim).?.damage;
    }
};

/// The Target Number of the first roll made for `purpose`; null when none is.
fn targetNumber(result: engine.StepResult, purpose: anytype) ?u4 {
    for (result.accepted) |event| {
        if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
        return event.dice_rolled.target_number;
    }
    return null;
}

test "Debilitating Saliva: DEBUFF Hit (1) on the shooting Unit's Ranged Weapons" {
    var a = try Attacked.init(.assault, .zergling, &.{}, .marine);
    defer a.s.deinit();
    a.hold(swarm);
    const vile = try put(&a.s, 0, .vile, &.{}, &.{at(1700, 1500)});
    const ranged = (try statsOf(&a.s, Attacked.attacker, .assault, Attacked.victim)).hit;
    const melee = (try statsOf(&a.s, Attacked.attacker, .combat, Attacked.victim)).hit;
    _ = try a.attack(0);
    try expect(a.window() != null);

    try expect((try a.react(vile, .debilitating_saliva, &.{swarm})) == .accepted);
    const after = try statsOf(&a.s, Attacked.attacker, .assault, Attacked.victim);
    try expectEqual(ranged + 1, after.hit);
    const claws = try statsOf(&a.s, Attacked.attacker, .combat, Attacked.victim);
    try expectEqual(melee, claws.hit);
}

test "Debilitating Saliva does not answer a shooter beyond 8 inches" {
    var a = try Attacked.init(.assault, .zergling, &.{}, .marine);
    defer a.s.deinit();
    a.hold(swarm);
    _ = try put(&a.s, 0, .vile, &.{}, &.{at(3000, 1000)});
    _ = try a.attack(0);
    try expectEqual(null, a.window());
}

test "Instinctive Reaction: an Evade Roll against a Close Combat Attack" {
    var a = try Attacked.init(.combat, .zergling, &.{}, .marine);
    defer a.s.deinit();
    a.hold(zagaras);
    // A Marine strikes with one die.
    try a.forceHits(1);
    _ = try a.attack(1);
    try expect(a.window() != null);
    // R-131: only the attacked Unit may be named.
    const other = try a.react(3, .instinctive_reaction, &.{});
    try expectEqual(.not_eligible_now, other.rejected);

    const result = try a.react(Attacked.victim, .instinctive_reaction, &.{});
    try expect(targetNumber(result, .evade) != null);
}

test "Instinctive Reaction is not offered against a Ranged Attack" {
    var a = try Attacked.init(.assault, .zergling, &.{}, .marine);
    defer a.s.deinit();
    a.hold(zagaras);
    _ = try a.attack(0);
    try expectEqual(null, a.window());
}

test "Brood Instinct: +1 to the Evade Roll" {
    var a = try Attacked.init(.assault, .zergling, &.{}, .marine);
    defer a.s.deinit();
    a.hold(swarm);
    try a.s.apply(.{ .status_changed = .{
        .unit = Attacked.victim,
        .status = .hidden,
        .on = true,
    } });
    // HIDDEN is targeted only within 4 inches.
    try a.s.place(Attacked.attacker, &.{at(1300, 1000)});
    try a.forceHits(2);
    _ = try a.attack(0);
    try expectEqual(.evade_roll, std.meta.activeTag(a.window().?.trigger));

    const printed = data.units[@backingInt(data.UnitProfileId.zergling)].evade.?;
    const result = try a.react(Attacked.victim, .brood_instinct, &.{});
    try expectEqual(printed - 1, targetNumber(result, .evade).?);
}

/// What the Roach takes from two hits that it fails to save, answering no window.
fn unreducedDamage() !u16 {
    var a = try Attacked.init(.assault, .roach, &.{}, .marine);
    defer a.s.deinit();
    a.hold(chamber);
    try a.forceHits(2);
    _ = try a.attack(0);
    while (a.window() != null) _ = try a.decline();
    return a.damage();
}

test "Carapace: TOUGH (1) for this Armour Roll, for the Unit rolling" {
    const unreduced = try unreducedDamage();
    var a = try Attacked.init(.assault, .roach, &.{}, .marine);
    defer a.s.deinit();
    a.hold(chamber);
    try a.forceHits(2);
    _ = try a.attack(0);
    try expectEqual(.armour_roll, std.meta.activeTag(a.window().?.trigger));
    // R-131: "That Unit gains".
    const other = try a.react(3, .carapace, &.{});
    try expectEqual(.not_eligible_now, other.rejected);

    try expect((try a.react(Attacked.victim, .carapace, &.{})) == .accepted);
    while (a.window() != null) _ = try a.decline();
    try expect(unreduced > 0);
    try expect(a.damage() < unreduced);
}

/// The Damage a Hydralisk takes from two failed saves, with or without the upgrade.
fn hydraliskDamage(upgrades: []const data.UpgradeId, instant: bool) !u16 {
    var a = try Attacked.init(.assault, .hydralisk, upgrades, .marine);
    defer a.s.deinit();
    a.s.state.public.players[0].cards = &.{};
    if (instant) try a.s.apply(.{ .effect_added = .{
        .unit = Attacked.attacker,
        .effect = .{
            .source = .predation,
            .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .instant } },
        },
    } });
    try a.forceHits(2);
    _ = try a.attack(0);
    return a.damage();
}

test "Ancillary Carapace: TOUGH (1) on an Armour Roll, INSTANT or not" {
    for ([_]bool{ false, true }) |instant| {
        const plain = try hydraliskDamage(&.{}, instant);
        const hardened = try hydraliskDamage(&.{.ancillary_carapace}, instant);
        try expect(plain > 0);
        try expect(hardened < plain);
    }
}

/// The events of the Hydralisk's carapace being spent by an Armour Roll made now.
fn armourRoll(exec: *engine.Exec, unit: engine.UnitId) !usize {
    const before = exec.events.items.len;
    try engine.notify.notify(exec, .{ .armour_roll = .{
        .unit = unit,
        .attacker = null,
        .amount = 2,
    } });
    return exec.events.items.len - before;
}

test "R-118 Ancillary Carapace: once per Activation, once per Phase outside one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const hydra = try put(&s, 0, .hydralisk, &.{.ancillary_carapace}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(1700, 1000)});
    try turn(&s, .assault, 1);
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };

    try expectEqual(1, try armourRoll(&exec, hydra));
    try expectEqual(0, try armourRoll(&exec, hydra));
    // An Activation starts, of either player.
    try exec.emit(.{ .unit_activated = .{ .unit = enemy } });
    try engine.notify.notify(&exec, .{ .activation_started = .{ .unit = enemy } });
    try expectEqual(1, try armourRoll(&exec, hydra));
    try expectEqual(0, try armourRoll(&exec, hydra));
    try exec.emit(.{ .unit_activated = .{ .unit = hydra } });
    try engine.notify.notify(&exec, .{ .activation_started = .{ .unit = hydra } });
    try expectEqual(1, try armourRoll(&exec, hydra));
    // Outside again, in the same Phase: already used there.
    try exec.pushDecision(.{ .activation = .{ .player = 0 } });
    try expectEqual(0, try armourRoll(&exec, hydra));
}

test "Debilitating Claws: an enemy it damages gets DEBUFF Hit (1) on every weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const vileling = try put(&s, 0, .vileling, &.{}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marauder, &.{}, &.{at(1150, 1000)});
    try turn(&s, .combat, 0);
    const ranged = (try statsOf(&s, enemy, .assault, vileling)).hit;
    const melee = (try statsOf(&s, enemy, .combat, vileling)).hit;
    const faces = try s.arena.allocator().alloc(engine.Event.DieFace, 40);
    @memset(faces, 1);
    // Both dice of the Claws hit; no save is made.
    @memset(faces[0..2], 6);
    try s.forceDice(faces);

    const result = try s.command(0, .{ .close_combat_attack = .{
        .unit = vileling,
        .target = enemy,
        .weapon = 0,
    } });
    try expect(result == .accepted);
    try expect(s.state.public.findUnit(enemy).?.damage > 0);
    try expectEqual(ranged + 1, (try statsOf(&s, enemy, .assault, vileling)).hit);
    try expectEqual(melee + 1, (try statsOf(&s, enemy, .combat, vileling)).hit);
}

/// The Roach's Damage after it is Activated with 3 on it.
fn activatedDamage(phase: engine.Phase, burrowed: bool) !u16 {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    _ = try put(&s, 1, .marine, &.{}, &.{at(3000, 1000)});
    if (burrowed) try s.apply(.{ .status_changed = .{
        .unit = roach,
        .status = .burrowed,
        .on = true,
    } });
    try s.apply(.{ .damage_added = .{ .unit = roach, .amount = 3, .non_lethal = true } });
    try turn(&s, phase, 0);
    const result = try s.command(0, .{ .hold = .{ .unit = roach } });
    try expect(result == .accepted);
    return s.state.public.findUnit(roach).?.damage;
}

test "Regeneration: HEAL (2) when a Burrowed Unit becomes Activated" {
    try expectEqual(1, try activatedDamage(.assault, true));
    try expectEqual(3, try activatedDamage(.assault, false));
    // The card prints it in the Assault Phase.
    try expectEqual(3, try activatedDamage(.movement, true));
}
