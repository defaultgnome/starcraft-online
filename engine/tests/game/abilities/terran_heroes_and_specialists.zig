//! Game tests: the abilities of `abilities/terran/heroes_and_specialists.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const characteristics = engine.characteristics;
const asking = engine.asking;
const questions = engine.questions;
const targeting = engine.targeting;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

const armed_forces: engine.CardState = .{ .card = .{ .faction = .terran_armed_forces } };
const raiders: engine.CardState = .{ .card = .{ .faction = .raynors_raiders } };
const academy: engine.CardState = .{ .card = .{ .tactical = .academy } };
const dropship: engine.CardState = .{ .card = .{ .tactical = .dropship } };
const orbital: engine.CardState = .{ .card = .{ .tactical = .orbital_command } };
const depot: engine.CardState = .{ .card = .{ .tactical = .supply_depot } };
/// Resource 2, not Unique.
const proxy: engine.CardState = .{ .card = .{ .tactical = .barracks_proxy } };
const spent_barracks: engine.CardState = .{
    .card = .{ .tactical = .barracks },
    .exhausted = true,
};
const spent_academy: engine.CardState = .{
    .card = .{ .tactical = .academy },
    .exhausted = true,
};

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    upgrades: []const data.UpgradeId,
    position: Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, 1, upgrades);
    try s.place(id, &.{position});
    return id;
}

fn deal(s: *GameScenario, player: engine.PlayerId, cards: []const engine.CardState) !void {
    s.state.public.players[player].cards =
        try s.arena.allocator().dupe(engine.CardState, cards);
}

fn turn(s: *GameScenario, unit: engine.UnitId, phase: engine.Phase) !void {
    const player = s.reader().owner(unit);
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = player } });
    try s.decide(.{ .unit_turn = .{ .player = player, .unit = unit, .stage = .before_action } });
}

fn own(unit: engine.UnitId, ability: data.AbilityId) engine.Command.UseAbility {
    return .{
        .unit = unit,
        .owner = .{ .unit = unit },
        .ability = ability,
        .targets = &.{},
        .payment = &.{},
    };
}

fn granted(
    unit: engine.UnitId,
    card: engine.CardIndex,
    ability: data.AbilityId,
) engine.Command.UseAbility {
    var used = own(unit, ability);
    used.owner = .{ .card = card };
    return used;
}

fn send(s: *GameScenario, used: engine.Command.UseAbility) !engine.StepResult {
    return s.command(s.reader().owner(used.unit), .{ .use_ability = used });
}

fn accept(s: *GameScenario, used: engine.Command.UseAbility) !void {
    try expect(try send(s, used) == .accepted);
}

fn refusal(s: *GameScenario, used: engine.Command.UseAbility) !engine.Rejection {
    return (try send(s, used)).rejected;
}

fn unitOf(s: *const GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.state.public.findUnit(id).?;
}

fn listed(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !bool {
    const usable = try engine.query.usableAbilities(s.arena.allocator(), &s.state.public, unit);
    for (usable) |option| {
        if (option.ability == ability) return true;
    }
    return false;
}

/// Whether nothing the Unit holds ignores its Disengage penalty.
fn penalised(s: *GameScenario, unit: engine.UnitId) bool {
    const reader = s.reader();
    var question: questions.Question = .{ .disengage_penalty = .{ .unit = unit } };
    asking.ask(&reader, unit, &question);
    return !question.disengage_penalty.ignored;
}

fn criticalHit(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: []const u8,
    target: engine.UnitId,
) !u8 {
    const reader = s.reader();
    const carried = reader.loadout(attacker);
    const slot = &carried.weapons[carried.slotNamed(name).?];
    const stats = try characteristics.weapon(&reader, attacker, slot, target);
    for (stats.keywords) |held| {
        if (held == .critical_hit) return held.critical_hit;
    }
    return 0;
}

test "Spec Ops Armour: HIDDEN until the Unit performs another action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marauder = try put(&s, 0, .spec_ops_marauder, &.{}, at(1000, 1000));
    _ = try put(&s, 1, .zergling, &.{}, at(3000, 1000));
    try deal(&s, 0, &.{proxy});
    try turn(&s, marauder, .movement);
    var used = own(marauder, .spec_ops_armour);
    used.payment = &.{0};
    try accept(&s, used);
    try expect(unitOf(&s, marauder).statuses.hidden);
    try expect(try s.command(0, .{ .hold = .{ .unit = marauder } }) == .accepted);
    try expect(!unitOf(&s, marauder).statuses.hidden);
}

test "Tactical Stealth Suit: HIDDEN after the Unit fully resolves an Action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try put(&s, 0, .nova_stealth, &.{}, at(1000, 1000));
    const marine = try put(&s, 0, .marine, &.{}, at(1000, 2000));
    _ = try put(&s, 1, .zergling, &.{}, at(3000, 1000));
    try turn(&s, nova, .movement);
    try expect(!unitOf(&s, nova).statuses.hidden);
    try expect(try s.command(0, .{ .hold = .{ .unit = nova } }) == .accepted);
    try expect(unitOf(&s, nova).statuses.hidden);
    try expect(!unitOf(&s, marine).statuses.hidden);
}

/// A Raven with Seeker Missile that has selected `enemy` in the Movement Phase.
fn seek(s: *GameScenario, raven: engine.UnitId, enemy: engine.UnitId) !void {
    try deal(s, 0, &.{proxy});
    try turn(s, raven, .movement);
    var used = own(raven, .seeker_missile);
    used.targets = try s.arena.allocator().dupe(engine.Target, &.{.{ .unit = enemy }});
    used.payment = &.{0};
    try accept(s, used);
}

/// Both players pass: the second pass is the End of the Phase.
fn endPhase(s: *GameScenario, phase: engine.Phase) !void {
    s.state.public.decisions = &.{};
    try s.phase(1, phase);
    s.state.public.players[1].passed = true;
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect(try s.command(0, .pass) == .accepted);
}

test "Seeker Missile: HITS 4 (2) at the End of the Assault Phase, Within 8\" of the Raven" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, &.{.seeker_missile}, at(1000, 1000));
    const enemy = try put(&s, 1, .goliath, &.{}, at(1700, 1000));
    try seek(&s, raven, enemy);
    try expectEqual(0, unitOf(&s, enemy).damage);
    // Every Armour Roll fails: four Hits of 2 Damage.
    try s.forceDice(&.{ 1, 1, 1, 1 });
    try endPhase(&s, .assault);
    try expectEqual(8, unitOf(&s, enemy).damage);
}

test "Seeker Missile: a far Unit that is not Stationary suffers nothing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, &.{.seeker_missile}, at(1000, 1000));
    const enemy = try put(&s, 1, .goliath, &.{}, at(2100, 1000));
    try seek(&s, raven, enemy);
    // Moved out of 8", but still within the 12" it was selected at.
    try s.forceDice(&.{ 1, 1, 1, 1 });
    try endPhase(&s, .assault);
    try expectEqual(0, unitOf(&s, enemy).damage);
}

test "Seeker Missile FAQ: a Stationary Unit is hit after the Raven is destroyed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, &.{.seeker_missile}, at(1000, 1000));
    const enemy = try put(&s, 1, .goliath, &.{}, at(2100, 1000));
    try seek(&s, raven, enemy);
    try s.apply(.{ .status_changed = .{ .unit = enemy, .status = .stationary, .on = true } });
    var exec = engine.Exec.init(s.arena.allocator(), &s.state);
    try engine.casualties.destroy(&exec, raven, &.{0}, false);
    s.state.public.decisions = &.{};
    try s.forceDice(&.{ 1, 1, 1, 1 });
    try endPhase(&s, .assault);
    try expectEqual(8, unitOf(&s, enemy).damage);
}

test "Seeker Missile: an Engaged target may roll Evade against the Hits" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, &.{.seeker_missile}, at(1000, 1000));
    const enemy = try put(&s, 1, .goliath, &.{}, at(1700, 1000));
    try seek(&s, raven, enemy);
    const reader = s.reader();
    var question: questions.Question = .{ .evade_granted = .{
        .defender = enemy,
        .attacker = raven,
        .attack_kind = .hits,
    } };
    asking.ask(&reader, enemy, &question);
    try expect(!question.evade_granted.granted);
    _ = try put(&s, 0, .marine, &.{}, at(1880, 1000));
    const engaged = s.reader();
    asking.ask(&engaged, enemy, &question);
    try expect(question.evade_granted.granted);
}

/// Nova's `attack_resolved` against `enemy`, as the attack sequence reports it.
fn report(
    s: *GameScenario,
    nova: engine.UnitId,
    enemy: engine.UnitId,
    weapon: []const u8,
    supply_reduced: u8,
) !void {
    var exec = engine.Exec.init(s.arena.allocator(), &s.state);
    try engine.notify.notify(&exec, .{ .attack_resolved = .{
        .unit = nova,
        .weapon = weapon,
        .target = enemy,
        .damage_dealt = 2,
        .supply_reduced = supply_reduced,
        .destroyed = false,
    } });
}

fn exhausted(s: *const GameScenario, card: usize) bool {
    return s.state.public.players[0].cards[card].exhausted;
}

test "Operational Efficiency: a Supply reduced by the rifle readies a non-Unique card" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try put(&s, 0, .nova_stealth, &.{}, at(1000, 1000));
    const enemy = try put(&s, 1, .zergling, &.{}, at(1800, 1000));
    try deal(&s, 0, &.{ spent_academy, spent_barracks });
    try turn(&s, nova, .assault);
    try report(&s, nova, enemy, "C-20A Canister Rifle", 0);
    try report(&s, nova, enemy, "Combat Knife", 1);
    try expect(exhausted(&s, 1));
    try report(&s, nova, enemy, "C-20A Canister Rifle", 1);
    try expect(!exhausted(&s, 1));
    // The Academy is Unique.
    try expect(exhausted(&s, 0));
}

test "R-140 Operational Efficiency: the only eligible card is readied without asking" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try put(&s, 0, .nova_stealth, &.{}, at(1000, 1000));
    const enemy = try put(&s, 1, .zergling, &.{}, at(1800, 1000));
    try deal(&s, 0, &.{spent_barracks});
    try turn(&s, nova, .assault);
    try report(&s, nova, enemy, "C-20A Canister Rifle", 1);
    try expect(!exhausted(&s, 0));
    try expectEqual(.unit_turn, std.meta.activeTag(s.state.public.decisionTop().?));
}

test "Operational Efficiency R-122: the player chooses among several cards" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try put(&s, 0, .nova_stealth, &.{}, at(1000, 1000));
    const enemy = try put(&s, 1, .zergling, &.{}, at(1800, 1000));
    try deal(&s, 0, &.{ spent_barracks, spent_barracks });
    try turn(&s, nova, .assault);
    try report(&s, nova, enemy, "C-20A Canister Rifle", 1);
    const asked = s.state.public.decisionTop().?.choice;
    try expectEqual(2, asked.option_count);
    try expectEqual(0, asked.option_default);
    try expect(try s.command(0, .{ .choose = .{ .option = 1 } }) == .accepted);
    try expect(exhausted(&s, 0));
    try expect(!exhausted(&s, 1));
}

fn order(raynor: engine.UnitId, option: u8, friend: *const [1]engine.Target) //
engine.Command.UseAbility {
    var used = own(raynor, .orders);
    used.option = option;
    used.targets = friend;
    used.payment = if (option == 2) &.{ 0, 1 } else &.{0};
    return used;
}

test "Orders: CRITICAL HIT (2), no Disengage penalty, or the Activation Marker removed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try put(&s, 0, .jim_raynor, &.{}, at(1000, 1000));
    const marine = try put(&s, 0, .marine, &.{}, at(1500, 1000));
    const enemy = try put(&s, 1, .zergling, &.{}, at(3000, 1000));
    try deal(&s, 0, &.{ armed_forces, armed_forces, armed_forces, armed_forces });
    try turn(&s, raynor, .movement);
    const friend: [1]engine.Target = .{.{ .unit = marine }};

    try accept(&s, order(raynor, 0, &friend));
    try expectEqual(2, try criticalHit(&s, marine, "C-14 Rifle", enemy));

    var second = order(raynor, 1, &friend);
    second.payment = &.{1};
    try accept(&s, second);
    try expect(!penalised(&s, marine));
    // Both stand, as they are different effects.
    try expectEqual(2, try criticalHit(&s, marine, "C-14 Rifle", enemy));

    // The marker option costs 2 CP and needs an activated Unit.
    var third = order(raynor, 2, &friend);
    third.payment = &.{ 2, 3 };
    try expectEqual(engine.Rejection.target_illegal, try refusal(&s, third));
    try s.apply(.{ .activation_marked = .{ .unit = marine, .phase = .movement } });
    try accept(&s, third);
    try expectEqual(null, unitOf(&s, marine).activated_in);
}

test "Orders: another Friendly Biological Unit Within 8\"" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try put(&s, 0, .jim_raynor, &.{}, at(1000, 1000));
    const far = try put(&s, 0, .marine, &.{}, at(2000, 1000));
    const tank = try put(&s, 0, .siege_tank, &.{}, at(1500, 1500));
    try deal(&s, 0, &.{armed_forces});
    try turn(&s, raynor, .movement);
    for ([_]engine.UnitId{ raynor, far, tank }) |id| {
        const friend: [1]engine.Target = .{.{ .unit = id }};
        try expect(try send(&s, order(raynor, 0, &friend)) == .rejected);
    }
}

test "Tactical Retreat: the active Unit ignores the Disengage penalty" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{}, at(1000, 1000));
    try deal(&s, 0, &.{armed_forces});
    try turn(&s, marine, .movement);
    try expect(penalised(&s, marine));
    try accept(&s, granted(marine, 0, .tactical_retreat));
    try expect(!penalised(&s, marine));
}

test "Additional Supply Depots: +1 Supply for Mission Markers and objectives" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{}, at(1000, 1000));
    try deal(&s, 0, &.{depot});
    try turn(&s, marine, .movement);
    const before = engine.supply.objectiveSupply(&s.reader(), marine, 0);
    try accept(&s, granted(marine, 0, .additional_supply_depots));
    try expectEqual(before + 1, engine.supply.objectiveSupply(&s.reader(), marine, 0));
}

test "Freedom Fighters: friends Within 8\" never count below Supply 1" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try put(&s, 0, .jim_raynor, &.{}, at(1000, 1000));
    // One Marine has Supply 0.
    const near = try put(&s, 0, .marine, &.{}, at(1500, 1000));
    const far = try put(&s, 0, .marine, &.{}, at(3000, 1000));
    const enemy = try put(&s, 1, .marine, &.{}, at(1000, 1500));
    const reader = s.reader();
    try expectEqual(1, engine.supply.objectiveSupply(&reader, near, 0));
    try expectEqual(0, engine.supply.objectiveSupply(&reader, far, 0));
    try expectEqual(0, engine.supply.objectiveSupply(&reader, enemy, 0));
    // His own Supply 1, with Commander's 1 on top.
    try expectEqual(2, engine.supply.objectiveSupply(&reader, raynor, 0));
}

fn hiddenAfterHold(profile: data.UnitProfileId, distance: i32) !bool {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try put(&s, 0, profile, &.{}, at(1000, 1000));
    const enemy = try put(&s, 1, .zergling, &.{}, at(1000 + distance, 1000));
    try s.apply(.{ .status_changed = .{ .unit = enemy, .status = .hidden, .on = true } });
    try turn(&s, nova, .movement);
    try expect(try s.command(0, .{ .hold = .{ .unit = nova } }) == .accepted);
    return unitOf(&s, enemy).statuses.hidden;
}

test "Ghost Visor: enemies Within 6\" lose HIDDEN" {
    for ([_]data.UnitProfileId{ .nova_assault, .nova_stealth }) |nova| {
        try expect(!try hiddenAfterHold(nova, 600));
        try expect(try hiddenAfterHold(nova, 900));
    }
}

test "Scanner Sweep: refused until the Faction Indicator has a size" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{}, at(1000, 1000));
    try deal(&s, 0, &.{orbital});
    try turn(&s, marine, .movement);
    var used = granted(marine, 0, .scanner_sweep);
    used.targets = &.{.{ .point = .{ .x = 2000, .y = 1000 } }};
    try expectEqual(engine.Rejection.ability_not_implemented, try refusal(&s, used));
    try expect(!try listed(&s, marine, .scanner_sweep));
}

test "Scanner Sweep: enemies Within 6\" of the Faction Indicator lose HIDDEN" {
    engine.abilities.writtenForTest(true);
    defer engine.abilities.writtenForTest(false);
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{}, at(500, 500));
    const near = try put(&s, 1, .zergling, &.{}, at(2600, 1000));
    const far = try put(&s, 1, .zergling, &.{}, at(3400, 1000));
    for ([_]engine.UnitId{ near, far }) |id| {
        try s.apply(.{ .status_changed = .{ .unit = id, .status = .hidden, .on = true } });
    }
    try s.apply(.{ .token_added = .{
        .id = 0,
        .kind = .faction_indicator,
        .owner = 0,
        .from_unit = marine,
        .circle = .{ .centre = at(2000, 1000), .radius = 50 },
        .ability = .scanner_sweep,
    } });
    try turn(&s, marine, .movement);
    try expect(try s.command(0, .{ .hold = .{ .unit = marine } }) == .accepted);
    try expect(!unitOf(&s, near).statuses.hidden);
    try expect(unitOf(&s, far).statuses.hidden);
}

test "Advanced Training: a Support Unit's CP ability costs 1 less, the card stays Ready" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, &.{}, at(1000, 1000));
    const enemy = try put(&s, 1, .zergling, &.{}, at(1800, 1000));
    try deal(&s, 0, &.{academy});
    try turn(&s, raven, .movement);
    var used = own(raven, .anti_armour_missile);
    used.targets = &.{.{ .unit = enemy }};
    used.discounts = &.{.{ .card = 0 }};
    try accept(&s, used);
    try expect(!exhausted(&s, 0));
}

test "Corvid Reactor R-120: 1 CP off the first ability, aimed at the closest Enemy Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, &.{.corvid_reactor}, at(1000, 1000));
    const closest = try put(&s, 1, .zergling, &.{}, at(1600, 1000));
    const tied = try put(&s, 1, .zergling, &.{}, at(400, 1000));
    const farther = try put(&s, 1, .zergling, &.{}, at(1000, 1900));
    try turn(&s, raven, .movement);
    var used = own(raven, .anti_armour_missile);
    used.targets = &.{.{ .unit = farther }};
    try expect(try send(&s, used) == .rejected);
    used.targets = &.{.{ .unit = tied }};
    try expect(try listed(&s, raven, .anti_armour_missile));
    try accept(&s, used);
    _ = closest;
}

test "Corvid Reactor: no discount is listed when the closest enemy cannot be selected" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, &.{.corvid_reactor}, at(1000, 1000));
    // Beyond the Raven's own Detection, so it stays HIDDEN and cannot be selected.
    const closest = try put(&s, 1, .zergling, &.{}, at(1800, 1000));
    _ = try put(&s, 1, .zergling, &.{}, at(1000, 2000));
    try turn(&s, raven, .movement);
    try expect(try listed(&s, raven, .anti_armour_missile));
    try s.apply(.{ .status_changed = .{ .unit = closest, .status = .hidden, .on = true } });
    try expect(!try listed(&s, raven, .anti_armour_missile));
}

test "R-139 Corvid Reactor: the first Special Ability of the Round spends it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, &.{ .corvid_reactor, .seeker_missile }, at(1000, 1000));
    const closest = try put(&s, 1, .zergling, &.{}, at(1600, 1000));
    const farther = try put(&s, 1, .zergling, &.{}, at(1000, 1900));
    try deal(&s, 0, &.{armed_forces});
    try turn(&s, raven, .movement);
    var first = own(raven, .anti_armour_missile);
    first.targets = &.{.{ .unit = farther }};
    first.payment = &.{0};
    try accept(&s, first);
    var second = own(raven, .seeker_missile);
    second.targets = &.{.{ .unit = closest }};
    try expect(try send(&s, second) == .rejected);
}

test "Phase Reactor Suit: an Unengaged Nova resolves PLACE (6)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try put(&s, 0, .nova_assault, &.{}, at(1000, 1000));
    try deal(&s, 0, &.{armed_forces});
    try turn(&s, nova, .assault);
    var used = own(nova, .phase_reactor_suit);
    used.payment = &.{0};
    used.path = .{ .to = at(1700, 1000) };
    try expect(try send(&s, used) == .rejected);
    used.path = .{ .to = at(1550, 1000) };
    try accept(&s, used);
    try expectEqual(1550, unitOf(&s, nova).models[0].position.x);
}

test "Phase Reactor Suit: refused while Engaged" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const nova = try put(&s, 0, .nova_assault, &.{}, at(1000, 1000));
    _ = try put(&s, 1, .zergling, &.{}, at(1150, 1000));
    try deal(&s, 0, &.{armed_forces});
    try turn(&s, nova, .assault);
    var used = own(nova, .phase_reactor_suit);
    used.payment = &.{0};
    used.path = .{ .to = at(700, 1000) };
    try expectEqual(engine.Rejection.unit_engaged, try refusal(&s, used));
    try expect(!try listed(&s, nova, .phase_reactor_suit));
}

test "Ready for Pickup?: PLACE (12) instead of an action, once, not into Engagement Range" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{}, at(1000, 1000));
    _ = try put(&s, 1, .zergling, &.{}, at(2200, 1000));
    try deal(&s, 0, &.{raiders});
    try turn(&s, marine, .movement);
    var used = granted(marine, 0, .ready_for_pickup);
    used.path = .{ .to = at(2050, 1000) };
    try expect(try send(&s, used) == .rejected);
    used.path = .{ .to = at(1900, 1000) };
    try accept(&s, used);
    try expectEqual(1900, unitOf(&s, marine).models[0].position.x);
    // It was the Unit's action, and with nothing left to do the Activation ended.
    try expectEqual(.movement, unitOf(&s, marine).activated_in.?);
    try expect(s.state.public.players[0].cards[0].used_game);
}

test "Ready for Pickup?: refused once the Unit has taken its action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // A Unit with no ability of its own to hold the Unit Turn open.
    const goliath = try put(&s, 0, .goliath, &.{}, at(1000, 1000));
    try deal(&s, 0, &.{ raiders, dropship });
    try turn(&s, goliath, .movement);
    try expect(try listed(&s, goliath, .ready_for_pickup));
    try expect(try listed(&s, goliath, .strap_in));
    try expect(try s.command(0, .{ .hold = .{ .unit = goliath } }) == .accepted);
    // Neither is left to use, so the Hold ended the Activation.
    try expectEqual(.movement, unitOf(&s, goliath).activated_in.?);
    try expect(s.state.public.decisionTop().? != .unit_turn);
}

test "Strap In!: an Unengaged Ground Unit returns to Reserves instead of an action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, &.{}, at(1000, 1000));
    const raven = try put(&s, 0, .raven, &.{}, at(2000, 2000));
    try deal(&s, 0, &.{dropship});
    try turn(&s, raven, .movement);
    try expectEqual(
        engine.Rejection.target_illegal,
        try refusal(&s, granted(raven, 0, .strap_in)),
    );
    s.state.public.decisions = &.{};
    try turn(&s, marine, .movement);
    try accept(&s, granted(marine, 0, .strap_in));
    try expect(!unitOf(&s, marine).deployed);
    try expectEqual(.movement, unitOf(&s, marine).activated_in.?);
    try expectEqual(.activation, std.meta.activeTag(s.state.public.decisionTop().?));
}
