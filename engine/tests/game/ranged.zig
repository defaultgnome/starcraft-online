//! Game tests: targeting and the Ranged Attack.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

const Dice = struct { hit: u32 = 0, long_range: u32 = 0 };

fn assault(s: *GameScenario) !void {
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
}

fn fire(
    s: *GameScenario,
    unit: engine.UnitId,
    weapon: u8,
    target: engine.UnitId,
) !engine.StepResult {
    return s.command(0, .{ .ranged_attack = .{
        .unit = unit,
        .weapon = weapon,
        .target = target,
    } });
}

/// Attack Dice rolled by an accepted Batch; the defender then takes the default casualties.
fn batch(
    s: *GameScenario,
    unit: engine.UnitId,
    weapon: u8,
    target: engine.UnitId,
) !Dice {
    const result = try fire(s, unit, weapon, target);
    var rolled: Dice = .{};
    for (result.accepted) |event| {
        if (event != .dice_rolled) continue;
        const count: u32 = @intCast(event.dice_rolled.results.len);
        if (event.dice_rolled.purpose == .hit) rolled.hit += count;
        if (event.dice_rolled.purpose == .long_range_hit) rolled.long_range += count;
    }
    for (0..8) |_| {
        const top = s.view().decisionTop() orelse break;
        if (top != .casualties) break;
        _ = try s.command(1, .timeout);
    }
    return rolled;
}

fn check(
    s: *GameScenario,
    attacker: engine.UnitId,
    weapon: u8,
    target: engine.UnitId,
) !?engine.Rejection {
    return s.checkTarget(attacker, weapon, target, null);
}

fn status(s: *GameScenario, unit: engine.UnitId, kind: engine.StatusKind) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = kind, .on = true } });
}

const Marines = struct {
    squad: engine.UnitId,
    queen: engine.UnitId,
    near: engine.UnitId,
    marker: engine.UnitId,
};

/// Rules p19-20: five C-14 Rifles, one of them out of Range of the last Zerglings, an AGG-12
/// (last Model) and a Rocket Launcher (the one before).
fn marinesOfPage19(s: *GameScenario) !Marines {
    const squad = try s.unit(0, .marine, 6, &.{ .agg_12, .rocket_launcher });
    try s.place(squad, &.{
        at(200, 1000),  at(1000, 1150), at(1000, 1300),
        at(1000, 1450), at(1000, 1600), at(1000, 1750),
    });
    const queen = try s.put(1, .queen, .{ .at = &.{at(1800, 2000)} });
    const spots = [_]Point{ at(1800, 700), at(1900, 700), at(2000, 700) };
    const near = try s.put(1, .zergling, .{ .at = &spots });
    const marker = try s.put(1, .zergling, .{ .at = &.{ at(2200, 1300), at(2200, 1400) } });
    try assault(s);
    return .{ .squad = squad, .queen = queen, .near = near, .marker = marker };
}

const c14 = 0;
const strike = 1;
const agg_12 = 2;
const rocket = 3;

test "p19 Marines fire three Batches at three targets, then the Activation ends" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try marinesOfPage19(&s);

    try expectEqual(Dice{ .hit = 2 }, try batch(&s, m.squad, agg_12, m.queen));
    try expectEqual(.in_action, s.view().decisionTop().?.unit_turn.stage);
    try expectEqual(Dice{ .hit = 4 }, try batch(&s, m.squad, rocket, m.near));
    // Only 4 of the 5 Marines with a C-14 are in Range.
    try expectEqual(Dice{ .hit = 8 }, try batch(&s, m.squad, c14, m.marker));

    try expectEqual(1, s.view().decisionTop().?.activation.player);
    try expectEqual(.assault, s.unitOf(m.squad).activated_in.?);
    try expectEqual(0, s.resolvingCount());
}

test "a weapon fires once, and the player may end the Ranged Attack early" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try marinesOfPage19(&s);
    _ = try batch(&s, m.squad, agg_12, m.queen);
    const again = try fire(&s, m.squad, agg_12, m.queen);
    try expectEqual(.weapon_already_fired, again.rejected);
    // R-060
    _ = try s.command(0, .end_activation);
    try expectEqual(1, s.view().decisionTop().?.activation.player);
}

test "R-060 the Ranged Attack ends when no unfired weapon has a legal target" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const target = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    try assault(&s);
    _ = try batch(&s, marines, c14, target);
    try expectEqual(1, s.view().decisionTop().?.activation.player);
}

test "a weapon is refused out of its Phase, out of Range, unseen or against the wrong Tag" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const far = try s.put(1, .marauder, .{ .at = &.{at(2400, 1000)} });
    const raven = try s.put(1, .raven, .{ .at = &.{at(1500, 1000)} });
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 2000)} });
    const friend = try s.put(0, .marine, .{ .at = &.{at(1000, 1500)} });
    try assault(&s);
    try expectEqual(.weapon_wrong_phase, try check(&s, marines, strike, far));
    try expectEqual(.target_out_of_range, try check(&s, marines, c14, far));
    try expectEqual(.target_illegal, try check(&s, tank, 0, raven));
    try expectEqual(null, try check(&s, marines, c14, raven));
    try expectEqual(.target_illegal, try check(&s, marines, c14, friend));
    try expectEqual(.target_illegal, try check(&s, marines, c14, 99));
    try expectEqual(.not_eligible_now, try check(&s, marines, 7, far));
    const refused = try fire(&s, marines, c14, far);
    try expectEqual(.target_out_of_range, refused.rejected);
}

test "LONG RANGE Models roll apart, with their own Target Number" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const squad = try s.unit(0, .marine, 2, &.{.agg_12});
    try s.place(squad, &.{ at(1000, 1000), at(1000, 1200) });
    const target = try s.put(1, .marauder, .{ .at = &.{at(2700, 1200)} });
    try assault(&s);
    try expectEqual(.target_out_of_range, try check(&s, squad, c14, target));
    try expectEqual(Dice{ .long_range = 2 }, try batch(&s, squad, 2, target));
}

test "HIDDEN Roaches are untargetable 5 inches away and targetable at 4" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const near = try s.put(1, .roach, .{ .at = &.{at(1500, 1000)} });
    const far = try s.put(1, .roach, .{ .at = &.{at(1000, 1640)} });
    try status(&s, near, .hidden);
    try status(&s, far, .hidden);
    try assault(&s);
    try expectEqual(null, try check(&s, marines, c14, near));
    try expectEqual(.target_not_visible, try check(&s, marines, c14, far));
}

test "engaged Marines only target the Zerglings they engage, PINPOINT or not" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const engaged = try s.put(1, .zergling, .{ .at = &.{at(1150, 1000)} });
    const other = try s.put(1, .zergling, .{ .at = &.{at(1000, 1800)} });
    const shooters = try s.put(0, .marine, .{ .at = &.{at(1600, 1000)} });
    try assault(&s);
    try expectEqual(null, try check(&s, marines, c14, engaged));
    try expectEqual(.target_illegal, try check(&s, marines, c14, other));
    try expectEqual(.target_illegal, try check(&s, shooters, c14, engaged));
    for ([_]engine.UnitId{ marines, shooters }) |unit| {
        try s.apply(.{ .effect_added = .{ .unit = unit, .effect = .{
            .source = .stimpack,
            .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .pinpoint } },
        } } });
    }
    // R-084: PINPOINT shoots into combat, not out of it.
    try expectEqual(null, try check(&s, shooters, c14, engaged));
    try expectEqual(.target_illegal, try check(&s, marines, c14, other));
}

test "R-084 against an Engaged target only the Models in Range of a seen Model roll" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const shooters = try s.put(0, .marine, .{ .at = &.{ at(1600, 1000), at(3000, 1000) } });
    const engaged = try s.put(1, .zergling, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(0, .marine, .{ .at = &.{at(850, 1000)} });
    try s.apply(.{ .effect_added = .{ .unit = shooters, .effect = .{
        .source = .stimpack,
        .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .pinpoint } },
    } } });
    try assault(&s);
    try expectEqual(Dice{ .hit = 2 }, try batch(&s, shooters, c14, engaged));
}

test "BULKY is refused while Engaged" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try s.put(0, .jim_raynor, .{ .at = &.{at(1000, 1000)} });
    const engaged = try s.put(1, .zergling, .{ .at = &.{at(1150, 1000)} });
    try assault(&s);
    try expectEqual(.unit_engaged, try check(&s, raynor, 0, engaged));
    try expectEqual(null, try check(&s, raynor, 1, engaged));
}

test "R-082 a Model that fired a weapon without SIDEARM fires no other such weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try s.put(0, .queen, .{ .at = &.{at(1000, 1000)} });
    const ground = try s.put(1, .marauder, .{ .at = &.{at(1400, 1000)} });
    const flyer = try s.put(1, .raven, .{ .at = &.{at(1000, 1500)} });
    try assault(&s);
    try expectEqual(null, try check(&s, queen, 1, flyer));
    try s.apply(.{ .attack_declared = .{
        .unit = queen,
        .weapon = 0,
        .target = ground,
        .spotter = null,
    } });
    try expectEqual(.weapon_already_fired, try check(&s, queen, 1, flyer));
}

test "the Disengage penalty and BURROWED forbid a Ranged Attack" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const roaches = try s.put(0, .roach, .{ .at = &.{at(1000, 1500)} });
    const target = try s.put(1, .marauder, .{ .at = &.{at(1400, 1000)} });
    try s.apply(.{ .disengaged = .{ .unit = marines, .penalty = true } });
    try status(&s, roaches, .burrowed);
    try assault(&s);
    try expectEqual(.not_eligible_now, try check(&s, marines, c14, target));
    try expectEqual(.not_eligible_now, try check(&s, roaches, 0, target));
}

const twin_cannon = 0;
const shock_cannon = 1;

test "SIEGE MODE swaps which Siege Tank cannon may be used" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const target = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    try assault(&s);
    try expectEqual(null, try check(&s, tank, twin_cannon, target));
    try expectEqual(.weapon_needs_siege_mode, try check(&s, tank, shock_cannon, target));
    try status(&s, tank, .siege_mode);
    try expectEqual(.not_eligible_now, try check(&s, tank, twin_cannon, target));
    try expectEqual(null, try check(&s, tank, shock_cannon, target));
    const fired = try fire(&s, tank, shock_cannon, target);
    try expect(fired == .accepted);
}

test "Shock Cannon: BT+4 on the Models under the template, Spillover with no extras (p64)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const lings = try s.put(1, .zergling, .{ .at = &.{ at(1800, 1000), at(1900, 1000) } });
    _ = try s.put(1, .roach, .{ .at = &.{at(1600, 1000)} });
    _ = try s.put(0, .marine, .{ .at = &.{at(1800, 1250)} });
    try assault(&s);
    try status(&s, tank, .siege_mode);
    const result = try fire(&s, tank, shock_cannon, lings);
    var hit_dice: [3]usize = undefined;
    var pools: usize = 0;
    for (result.accepted) |event| {
        if (event != .dice_rolled) continue;
        try expect(event.dice_rolled.purpose != .surge);
        if (event.dice_rolled.purpose != .hit) continue;
        hit_dice[pools] = event.dice_rolled.results.len;
        pools += 1;
    }
    // Two Zerglings and the Rate of Attack 4; then the Roach and the Marine, one die each.
    try expectEqual(3, pools);
    try expectEqual(6, hit_dice[0]);
    try expectEqual(1, hit_dice[1]);
    try expectEqual(1, hit_dice[2]);
}

test "Shock Cannon: a target Model out of sight is refused" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const lings = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    try assault(&s);
    try status(&s, tank, .siege_mode);
    const named = try s.command(0, .{ .ranged_attack = .{
        .unit = tank,
        .weapon = shock_cannon,
        .target = lings,
        .target_model = 4,
    } });
    try expectEqual(.target_illegal, named.rejected);
}

test "validTargets lists what may be shot, with the dice the Batch would roll" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try marinesOfPage19(&s);
    const arena = s.arena.allocator();
    const options = try engine.query.validTargets(arena, s.view(), m.squad, c14);
    for (options) |option| {
        if (option.unit == m.marker) try expectEqual(8, option.dice);
        // The Models that act against it, for a Flamer Template to name.
        try expect(option.acting.len > 0);
    }
    try expectEqual(3, options.len);
    const melee = try engine.query.validTargets(arena, s.view(), m.squad, strike);
    try expectEqual(0, melee.len);
    const upgraded = try engine.query.validTargets(arena, s.view(), m.squad, rocket);
    try expect(upgraded.len > 0);
}

test "a fired weapon is recorded by id, not by name" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const m = try marinesOfPage19(&s);
    _ = try batch(&s, m.squad, c14, m.near);
    const fired = s.view().findUnit(m.squad).?.weapons_fired;
    try std.testing.expectEqualSlices(data.WeaponId, &.{.c_14_rifle}, fired);
}

test "blastCover: the Shock Cannon's template shows each Unit and Model under it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const lings = try s.put(1, .zergling, .{ .at = &.{ at(1800, 1000), at(1900, 1000) } });
    const roach = try s.put(1, .roach, .{ .at = &.{at(1600, 1000)} });
    try assault(&s);
    try status(&s, tank, .siege_mode);
    const arena = s.arena.allocator();
    const attack: engine.Command.Attack = .{
        .unit = tank,
        .weapon = shock_cannon,
        .target = lings,
    };
    const cover = try engine.query.blastCover(arena, s.view(), null, attack);
    try expectEqual(250, cover.radius);
    try expectEqual(2, cover.units.len);
    try expectEqual(lings, cover.units[0].unit);
    try expectEqual(2, cover.units[0].models.len);
    try expect(!cover.units[0].spillover);
    try expectEqual(roach, cover.units[1].unit);
    try expect(cover.units[1].spillover);
    // An ability's template: every Model under it, none of them Spillover.
    const free = try engine.query.blastCover(arena, s.view(), at(1850, 1000), null);
    try expect(!free.units[0].spillover);
}

/// The Surge moved at the Main pool (the first `.surge` stage); Spillover must get none.
fn surgeMoved(events: []const engine.Event) !u32 {
    var surges: [2]u32 = .{ 0, 0 };
    var seen: usize = 0;
    for (events) |event| {
        if (event != .attack_pools or event.attack_pools.stage != .surge) continue;
        if (seen < 2) surges[seen] = event.attack_pools.damage;
        seen += 1;
    }
    try expectEqual(2, seen);
    try expectEqual(0, surges[1]);
    return surges[0];
}

/// A Siege Tank in SIEGE MODE fires the Shock Cannon at `profile` Models, 2 of them under the
/// template, with every die a 6.
fn shocked(profile: data.UnitProfileId, smart: bool) !u32 {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const upgrades: []const data.UpgradeId = if (smart) &.{.smart_shells} else &.{};
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)}, .upgrades = upgrades });
    const foes = try s.put(1, profile, .{ .at = &.{ at(1800, 1000), at(1900, 1000) } });
    // A Spillover Unit: it takes none of the Surge.
    _ = try s.put(1, .zergling, .{ .at = &.{at(1800, 1200)} });
    try assault(&s);
    try status(&s, tank, .siege_mode);
    try s.forceDice(&.{ 6, 6, 6, 6, 6, 6, 6, 6, 6, 6 });
    const result = try s.command(0, .{ .ranged_attack = .{
        .unit = tank,
        .weapon = shock_cannon,
        .target = foes,
        .uses = if (smart) .smart_shells else null,
    } });
    return try surgeMoved(result.accepted);
}

test "Shock Cannon: the Surge is one die for each Model under the template, for a tagged target" {
    try expectEqual(2, try shocked(.zergling, false));
    try expectEqual(0, try shocked(.jim_raynor, false));
}

test "Shock Cannon with Smart Shells keeps the BT Surge" {
    try expectEqual(2, try shocked(.zergling, true));
}

test "Shock Cannon: more Units under the template than pools are dropped, the rest resolve" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const target = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    for ([_]i32{ 1700, 1800, 1900, 2000 }) |x| {
        for ([_]i32{ 900, 1000, 1100 }) |y| {
            if (x == 1800 and y == 1000) continue;
            _ = try s.put(1, .zergling, .{ .at = &.{at(x, y)} });
        }
    }
    try assault(&s);
    try status(&s, tank, .siege_mode);
    const result = try fire(&s, tank, shock_cannon, target);
    var pools: usize = 0;
    for (result.accepted) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .hit) pools += 1;
    }
    try expectEqual(8, pools);
}

/// Damage added to each Unit by `events`, in the order it was dealt.
fn damageDealt(events: []const engine.Event, out: []u16) usize {
    var count: usize = 0;
    for (events) |event| {
        if (event != .damage_added) continue;
        out[count] = event.damage_added.amount;
        count += 1;
    }
    return count;
}

test "Aftershock Rounds: each Spillover Unit takes Damage equal to its own Size (R-179)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const main = try s.put(1, .siege_tank, .{ .at = &.{at(1800, 1000)} });
    _ = try s.put(1, .roach, .{ .at = &.{at(1600, 1000)} });
    const sieged = try s.put(0, .siege_tank, .{ .at = &.{at(1800, 1250)} });
    try assault(&s);
    try status(&s, tank, .siege_mode);
    try status(&s, sieged, .siege_mode);
    try status(&s, main, .siege_mode);
    // Every hit lands, every Armour Save fails: Damage is what Aftershock sets per die.
    try s.forceDice(&.{ 6, 6, 6, 6, 1, 6, 6, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 });
    const result = try fire(&s, tank, shock_cannon, main);
    var amounts: [4]u16 = undefined;
    const count = damageDealt(result.accepted, &amounts);
    // Each Unit's own Size a hit: the Main Siege Tank in SIEGE MODE (Size 3) four hits, the
    // Roach (Size 2) one, the other Siege Tank (Size 3) one.
    try expectEqual(3, count);
    try expectEqual(12, amounts[0]);
    try expectEqual(2, amounts[1]);
    try expectEqual(3, amounts[2]);
}

test "a Blast Template may slide on the target's base, never off what covers most of it (R-178)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.dataBaseSizes();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const lings = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    _ = try s.put(1, .roach, .{ .at = &.{at(2200, 1000)} });
    try assault(&s);
    try status(&s, tank, .siege_mode);
    const shot: engine.Command.Attack = .{ .unit = tank, .weapon = shock_cannon, .target = lings };
    // A Zergling base is smaller than the template, so the base stays wholly covered while the
    // centre is within the difference of the radii (250 - 63 = 187) of it.
    var far = shot;
    far.template_at = at(1800 + 200, 1000);
    try expectEqual(.template_misplaced, (try s.command(0, .{ .ranged_attack = far })).rejected);
    var wild = shot;
    wild.template_at = at(std.math.maxInt(i32), 0);
    try expectEqual(.template_misplaced, (try s.command(0, .{ .ranged_attack = wild })).rejected);
    var slid = shot;
    slid.template_at = at(1800 + 150, 1000);
    const result = try s.command(0, .{ .ranged_attack = slid });
    var pools: usize = 0;
    for (result.accepted) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .hit) pools += 1;
    }
    // Centred, the Roach at 400 is out of reach; slid, it is under the template.
    try expectEqual(2, pools);
}

test "a Blast Template smaller than the base stays wholly within it (R-178)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.dataBaseSizes();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const target = try s.put(1, .siege_tank, .{ .at = &.{at(1800, 1000)} });
    try assault(&s);
    try status(&s, tank, .siege_mode);
    // The target's 150 mm base has a radius of 295; the template's is 250: slack 45.
    var shot: engine.Command.Attack = .{ .unit = tank, .weapon = shock_cannon, .target = target };
    shot.template_at = at(1800 + 60, 1000);
    try expectEqual(.template_misplaced, (try s.command(0, .{ .ranged_attack = shot })).rejected);
    shot.template_at = at(1800 + 40, 1000);
    try expect((try s.command(0, .{ .ranged_attack = shot })) == .accepted);
}

/// Which of the Unit's weapon slots `unitWeapons` offers now.
fn expectUsable(s: *GameScenario, unit: engine.UnitId, wanted: []const bool) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const view = s.view();
    const listed = try engine.query.unitWeapons(arena.allocator(), view, unit);
    try expectEqual(wanted.len, listed.len);
    for (wanted, listed) |usable, held| try expectEqual(usable, held.usable);
}

test "a fired weapon is no longer listed usable; a SIDEARM stays" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try s.put(0, .jim_raynor, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zealot, .{
        .at = &.{ at(1400, 1000), at(1400, 1150), at(1400, 1300) },
    });
    try assault(&s);
    // Commando Rifle, "Justice" Revolver (SIDEARM), Bayonet.
    try expectUsable(&s, raynor, &.{ true, true, true });
    _ = try batch(&s, raynor, 0, enemy);
    try expectUsable(&s, raynor, &.{ false, true, true });
    _ = try batch(&s, raynor, 1, enemy);
}

test "Part 11 SIEGE MODE decides which weapons are listed usable" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    // Twin Cannon, Shock Cannon (Siege), Rolling Over.
    try expectUsable(&s, tank, &.{ true, false, true });
    try status(&s, tank, .siege_mode);
    try expectUsable(&s, tank, &.{ false, true, false });
}
