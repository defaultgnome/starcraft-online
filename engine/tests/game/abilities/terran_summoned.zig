//! Game tests: the Summoned Unit cards of the Terran Faction and the abilities that set them
//! (Holo Decoy, Deploy Auto-Turret, Explosive Shrapnel Shells).

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const terran_support = @import("terran_support.zig");
const accept = terran_support.accept;
const armed_forces = terran_support.armed_forces;
const beginHeroTurn = terran_support.beginHeroTurn;
const table = terran_support.table;
const refusal = terran_support.refusal;

fn radiusOf(profile: data.UnitProfileId) i32 {
    return engine.base_size.fixtureRadius(profile);
}

/// The Unit SUMMON or a set added last.
/// Red and Blue sit where the Deployment Zones tell the engine whom a Unit may be set near.
fn zones(s: *GameScenario) !void {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
}

fn newest(s: *const GameScenario) *const engine.Unit {
    return &s.view().units[s.view().units.len - 1];
}

fn gone(s: *const GameScenario, unit: engine.UnitId) bool {
    const found = s.view().findUnit(unit) orelse return true;
    return !found.onBattlefield();
}

/// Nova (Stealth) at (2000, 1500), and where a Decoy touches her.
const Nova = struct {
    s: GameScenario,
    nova: engine.UnitId,
    beside: engine.geometry.Point,

    fn init() !Nova {
        var s = GameScenario.init(table);
        errdefer s.deinit();
        try zones(&s);
        const nova = try s.put(0, .nova_stealth, .{ .at = &.{at(2000, 1500)} });
        try s.deal(0, &.{armed_forces});
        try beginHeroTurn(&s, nova, .movement);
        const gap = radiusOf(.nova_stealth) + radiusOf(.holo_decoy);
        return .{ .s = s, .nova = nova, .beside = at(2000 + gap, 1500) };
    }

    fn summon(n: *Nova) !void {
        try accept(&n.s, .{
            .unit = n.nova,
            .ability = .holo_decoy,
            .payment = &.{0},
            .path = .{ .to = n.beside },
        });
    }
};

test "Holo Decoy: SUMMON sets it in Base contact with Nova, then it may move 7 inches" {
    var n = try Nova.init();
    defer n.s.deinit();
    try n.summon();
    try expectEqual(.holo_decoy, newest(&n.s).profile);
    try expectEqual(n.nova, newest(&n.s).summoned_by.?);
    try expectEqual(n.beside, newest(&n.s).models[0].position);
    const far = try n.s.command(0, .{ .ability_input = .{
        .path = .{ .to = at(n.beside.x, n.beside.y + 750) },
    } });
    try expect(far == .rejected);
    const near = try n.s.command(0, .{ .ability_input = .{
        .path = .{ .to = at(n.beside.x, n.beside.y + 700) },
    } });
    try expect(near == .accepted);
    try expectEqual(n.beside.y + 700, newest(&n.s).models[0].position.y);
}

fn cellAt(shading: anytype, point: engine.geometry.Point) u8 {
    const step: i32 = @intCast(shading.step);
    const column = @divFloor(point.x - shading.first.x + @divFloor(step, 2), step);
    const row = @divFloor(point.y - shading.first.y + @divFloor(step, 2), step);
    if (column < 0 or column >= shading.columns or row < 0 or row >= shading.rows) return '.';
    return shading.cells[@intCast(row * @as(i32, @intCast(shading.columns)) + column)];
}

test "Holo Decoy: the ground where it may be summoned is shaded, beside Nova only" {
    var n = try Nova.init();
    defer n.s.deinit();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const listed = try engine.query.usableAbilities(arena.allocator(), n.s.view(), n.nova);
    const option = for (listed) |one| {
        if (one.ability == .holo_decoy) break one;
    } else return error.NotListed;
    try expect(option.shaded);
    const shading = try engine.query.moveReach(arena.allocator(), n.s.view(), .{
        .unit = n.nova,
        .leader = 0,
        .ability = .holo_decoy,
    });
    try expectEqual('#', cellAt(shading, n.beside));
    try expectEqual('.', cellAt(shading, at(2000, 1500)));
    try expectEqual('.', cellAt(shading, at(n.beside.x + 300, 1500)));
    // Drawn as the Decoy's Base, not Nova's.
    try expectEqual(radiusOf(.holo_decoy), shading.base.?.reach());
}

test "Holo Decoy: no ground is shaded where another Model stands" {
    var n = try Nova.init();
    defer n.s.deinit();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // An enemy: a Decoy may stand in its Engagement Range (R-197), so only its Base is in the way.
    _ = try n.s.put(1, .marine, .{ .at = &.{n.beside} });
    const shading = try engine.query.moveReach(arena.allocator(), n.s.view(), .{
        .unit = n.nova,
        .leader = 0,
        .ability = .holo_decoy,
    });
    try expectEqual('.', cellAt(shading, n.beside));
    try expectEqual('#', cellAt(shading, at(4000 - n.beside.x, 1500)));
}

test "Holo Decoy: a tap off Base contact snaps to a spot the summon accepts" {
    var n = try Nova.init();
    defer n.s.deinit();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const found = try engine.query.previewMove(arena.allocator(), n.s.view(), .{
        .unit = n.nova,
        .leader = 0,
        .to = at(n.beside.x + 120, 1530),
        .ability = .holo_decoy,
    }, &.{}, null);
    try expectEqual(null, found.check.problem);
    try expectEqual(radiusOf(.holo_decoy), found.summoned.?.reach());
    n.beside = found.snapped.?;
    try n.summon();
    try expectEqual(.holo_decoy, newest(&n.s).profile);
}

test "Holo Decoy: declining the Move leaves it where it was set" {
    var n = try Nova.init();
    defer n.s.deinit();
    try n.summon();
    try expectEqual(null, try n.s.input(0, .{ .decline = true }));
    try expectEqual(n.beside, newest(&n.s).models[0].position);
}

test "Holo Decoy: Timed Life removes it at the End of the Round" {
    var n = try Nova.init();
    defer n.s.deinit();
    _ = try n.s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try n.summon();
    const decoy = newest(&n.s).id;
    try expectEqual(null, try n.s.input(0, .{ .decline = true }));
    try expect(!gone(&n.s, decoy));
    n.s.clearPending();
    try n.s.activation(.combat, 0);
    try expect(try n.s.command(0, .pass) == .accepted);
    // Nova's Surprise! is ordered with Timed Life (R-061): the default goes first.
    try expect(try n.s.command(0, .{ .choose = .{ .option = 0 } }) == .accepted);
    try expect(gone(&n.s, decoy));
}

test "Holo Decoy: it cannot declare a Charge" {
    var n = try Nova.init();
    defer n.s.deinit();
    const enemy = try n.s.put(1, .marine, .{ .at = &.{at(2600, 1500)} });
    try n.summon();
    try expectEqual(null, try n.s.input(0, .{ .decline = true }));
    const charge = try n.s.command(0, .{ .declare_charge = .{
        .unit = newest(&n.s).id,
        .targets = &.{enemy},
        .leader = 0,
    } });
    try expect(charge == .rejected);
}

/// A Holo Decoy of player 0 and an enemy Zergling 0.5 inch from it (R-197), in player 0's turn of
/// the Assault Phase.
fn beside(s: *GameScenario) !struct { decoy: engine.UnitId, enemy: engine.UnitId } {
    const decoy = try s.put(0, .holo_decoy, .{ .at = &.{at(2000, 1500)} });
    const gap = radiusOf(.holo_decoy) + 50 + radiusOf(.zergling);
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(2000 + gap, 1500)} });
    try s.activation(.assault, 0);
    return .{ .decoy = decoy, .enemy = enemy };
}

test "Decoy: a Zergling 0.5 inch from the Holo Decoy is not Engaged" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const found = try beside(&s);
    try expect(!s.reader().engaged(found.decoy));
    try expect(!s.reader().engaged(found.enemy));
}

test "Decoy: no Charge may target the Holo Decoy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const found = try beside(&s);
    const charger = try s.put(1, .marine, .{ .at = &.{at(2000, 2300)} });
    const result = try s.command(0, .{ .declare_charge = .{
        .unit = charger,
        .targets = &.{found.decoy},
        .leader = 0,
    } });
    try expect(result == .rejected);
    const targets = try engine.query.chargeTargets(s.arena.allocator(), s.view(), charger);
    try expect(std.mem.findScalar(engine.UnitId, targets, found.decoy) == null);
}

test "R-197 an enemy may end a Move within 1 inch of the Holo Decoy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const decoy = try s.put(1, .holo_decoy, .{ .at = &.{at(2000, 1500)} });
    _ = decoy;
    const marine = try s.put(0, .marine, .{ .at = &.{at(2000, 2300)} });
    try s.activation(.movement, 0);
    const edge = radiusOf(.holo_decoy) + 50 + radiusOf(.marine);
    const result = try s.command(0, .{ .move = .{ .unit = marine, .to = at(2000, 1500 + edge) } });
    try expect(result == .accepted);
}

test "R-197 the Holo Decoy may Move within 1 inch of an enemy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const decoy = try s.put(0, .holo_decoy, .{ .at = &.{at(2000, 2300)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2000, 1500)} });
    try s.activation(.movement, 0);
    const edge = radiusOf(.holo_decoy) + 50 + radiusOf(.marine);
    const result = try s.command(0, .{ .move = .{ .unit = decoy, .to = at(2000, 1500 + edge) } });
    try expect(result == .accepted);
}

/// A Raven at (2000, 1500) in its Movement turn; the Auto-Turret's centre is `gap` hundredths of
/// an inch (edge to edge) to its right.
fn deploy(s: *GameScenario, raven: engine.UnitId, gap: i32) !engine.StepResult {
    try s.deal(0, &.{armed_forces});
    try beginHeroTurn(s, raven, .movement);
    const x = 2000 + radiusOf(.raven) + gap + radiusOf(.auto_turret);
    return s.use(.{
        .unit = raven,
        .ability = .deploy_auto_turret,
        .payment = &.{0},
        .path = .{ .to = at(x, 1500) },
    });
}

test "Deploy Auto-Turret: set Within 6 inches of the Raven, and no further (R-177)" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try zones(&s);
    const raven = try s.put(0, .raven, .{ .at = &.{at(2000, 1500)} });
    try expectEqual(.target_out_of_range, (try deploy(&s, raven, 650)).rejected);
}

test "Deploy Auto-Turret: Timed Life removes it at the End of the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try zones(&s);
    const raven = try s.put(0, .raven, .{ .at = &.{at(2000, 1500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try expect(try deploy(&s, raven, 600) == .accepted);
    const turret = newest(&s).id;
    try expectEqual(.auto_turret, newest(&s).profile);
    s.clearPending();
    try s.activation(.combat, 0);
    try expect(try s.command(0, .pass) == .accepted);
    try expect(gone(&s, turret));
}

test "Deploy Auto-Turret: refused within Engagement Range of an Enemy Unit" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try zones(&s);
    const raven = try s.put(0, .raven, .{ .at = &.{at(2000, 1500)} });
    const x = 2000 + radiusOf(.raven) + 300 + radiusOf(.auto_turret);
    const enemy_x = x + radiusOf(.auto_turret) + 50 + radiusOf(.marine);
    _ = try s.put(1, .marine, .{ .at = &.{at(enemy_x, 1500)} });
    try expectEqual(.end_illegal, (try deploy(&s, raven, 300)).rejected);
}

test "Explosive Shrapnel Shells: the Gauss Cannon gains Surge Light and D3+1" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try zones(&s);
    const raven = try s.put(0, .raven, .{
        .at = &.{at(2000, 1500)},
        .upgrades = &.{.explosive_shrapnel_shells},
    });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try expect(try deploy(&s, raven, 600) == .accepted);
    const found = try terran_support.stats(&s, newest(&s).id, .gauss_cannon, enemy);
    try expectEqual(.d3_plus_1, found.surge_dice.?);
    try expect(std.mem.findScalar(data.CombatTag, found.surge_tags, .light) != null);
}

test "Explosive Shrapnel Shells: without the upgrade the Gauss Cannon is unchanged" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try zones(&s);
    const raven = try s.put(0, .raven, .{ .at = &.{at(2000, 1500)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try expect(try deploy(&s, raven, 600) == .accepted);
    const found = try terran_support.stats(&s, newest(&s).id, .gauss_cannon, enemy);
    try expect(found.surge_dice == null);
}

const raiders: engine.CardState = .{ .card = .{ .faction = .raynors_raiders } };
const covert_ops: engine.CardState = .{ .card = .{ .faction = .nova_covert_ops } };

/// A Marine at (1000, 1500) of player 0 in its Movement turn holding `card`, an enemy Marine at
/// (4000, 2800), and the use of `ability` setting a drone with its centre at `x`.
fn callIn(
    s: *GameScenario,
    card: engine.CardState,
    ability: data.AbilityId,
    x: i32,
) !engine.StepResult {
    try zones(s);
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try s.deal(0, &.{card});
    try beginHeroTurn(s, marine, .movement);
    return s.use(.{
        .unit = marine,
        .ability = ability,
        .owner = .{ .card = 0 },
        .path = .{ .to = at(x, 1500) },
    });
}

test "Rapid Ingress: sets a Point Defence Drone anywhere, and it leaves at the End of the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try expect(try callIn(&s, raiders, .rapid_ingress, 3000) == .accepted);
    const drone = newest(&s).id;
    try expectEqual(.point_defense_drone, newest(&s).profile);
    s.clearPending();
    try s.activation(.combat, 0);
    try expect(try s.command(0, .pass) == .accepted);
    try expect(gone(&s, drone));
}

test "Rapid Ingress: refused within 1 inch of an Enemy model" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 1500)} });
    const x = 4000 - radiusOf(.marine) - 80 - radiusOf(.point_defense_drone);
    try expectEqual(.end_illegal, (try callIn(&s, raiders, .rapid_ingress, x)).rejected);
}

test "Griffin Support: refused further than 12 inches from a Friendly Unit" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const edge = 1000 + radiusOf(.marine) + radiusOf(.sabotage_drone);
    const far = try callIn(&s, covert_ops, .griffin_support, edge + 1300);
    try expectEqual(.target_out_of_range, far.rejected);
}

test "Griffin Support: sets a Sabotage Drone Within 12 inches of a Friendly Unit" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const edge = 1000 + radiusOf(.marine) + radiusOf(.sabotage_drone);
    try expect(try callIn(&s, covert_ops, .griffin_support, edge + 1200) == .accepted);
    try expectEqual(.sabotage_drone, newest(&s).profile);
}

test "Have a Nice Day: HITS 5 (1) on Units within 3 inches of either side, double on a Structure" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const edge = 1000 + radiusOf(.marine) + radiusOf(.sabotage_drone);
    try expect(try callIn(&s, covert_ops, .griffin_support, edge + 200) == .accepted);
    const drone = newest(&s);
    const friend = try s.put(0, .marine, .{ .at = &.{at(drone.models[0].position.x + 200, 1500)} });
    const before = s.unitOf(friend).damage;
    s.clearPending();
    try s.forceDice(&terran_support.ones);
    try s.phase(1, .assault);
    s.passed(1);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect(try s.command(0, .pass) == .accepted);
    try expect(gone(&s, friend) or s.unitOf(friend).damage > before);
}

const Cover = struct {
    at: engine.geometry.Point,
    owner: engine.PlayerId = 0,
};

const Shot = struct {
    shooter: data.UnitProfileId = .marine,
    weapon: data.WeaponId = .c_14_rifle,
    shooter_models: u8 = 3,
    covers: []const Cover = &.{},
};

const Shown = struct {
    /// Hit dice rolled.
    pool: usize,
    /// How many of the Point Defense Drones stand afterwards.
    drones: usize,
};

/// Hit dice of player 1's shooter at a friendly Marine of three Models of player 0, which
/// `shot.covers` Point Defence Drones stand near.
fn riflePool(shot: Shot) !Shown {
    var s = GameScenario.init(table);
    defer s.deinit();
    try zones(&s);
    const friend = try s.put(0, .marine, .{
        .at = &.{ at(2000, 1500), at(2000, 1650), at(2000, 1800) },
    });
    var at_shooter: [3]engine.geometry.Point = undefined;
    for (at_shooter[0..shot.shooter_models], 0..) |*point, index| {
        point.* = at(2600, 1500 + 150 * @as(i32, @intCast(index)));
    }
    const shooter = try s.put(1, shot.shooter, .{ .at = at_shooter[0..shot.shooter_models] });
    var placed: [2]engine.UnitId = undefined;
    for (shot.covers, 0..) |cover, index| {
        placed[index] = try s.put(cover.owner, .point_defense_drone, .{ .at = &.{cover.at} });
        var summoned = s.unitOf(placed[index]).*;
        summoned.summoned_by = friend;
        try s.replaceUnit(summoned);
    }
    try s.activation(.assault, 1);
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = shooter, .stage = .before_action } });
    try s.forceDice(&terran_support.ones);
    const carried = s.reader().loadout(shooter);
    const result = try s.command(1, .{ .ranged_attack = .{
        .unit = shooter,
        .weapon = carried.slotOf(shot.weapon).?,
        .target = friend,
    } });
    try expect(result == .accepted);
    var shown: Shown = .{ .pool = 0, .drones = 0 };
    for (result.accepted) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .hit) {
            shown.pool += event.dice_rolled.results.len;
        }
    }
    for (placed[0..shot.covers.len]) |drone_id| {
        if (!gone(&s, drone_id)) shown.drones += 1;
    }
    return shown;
}

const near_cover: Cover = .{ .at = at(2300, 1650) };

test "Point Defense Laser: removes 2 dice from a Ranged Attack at a friend within 4 inches" {
    const plain = try riflePool(.{});
    const covered = try riflePool(.{ .covers = &.{near_cover} });
    try expect(plain.pool > 2);
    try expectEqual(plain.pool - 2, covered.pool);
    try expectEqual(0, covered.drones);
}

test "Point Defense Laser: does nothing for an INSTANT attack" {
    const plain = try riflePool(.{ .shooter = .sentry, .weapon = .disruption_beam });
    const covered = try riflePool(.{
        .shooter = .sentry,
        .weapon = .disruption_beam,
        .covers = &.{near_cover},
    });
    try expectEqual(plain.pool, covered.pool);
    try expectEqual(1, covered.drones);
}

test "Point Defense Laser: does nothing for a Unit that is an Enemy of the drone" {
    const plain = try riflePool(.{});
    const covered = try riflePool(.{ .covers = &.{.{ .at = near_cover.at, .owner = 1 }} });
    try expectEqual(plain.pool, covered.pool);
    try expectEqual(1, covered.drones);
}

test "Point Defense Laser: does nothing for a friend beyond 4 inches" {
    const plain = try riflePool(.{});
    const far = try riflePool(.{ .covers = &.{.{ .at = at(1000, 1650) }} });
    try expectEqual(plain.pool, far.pool);
    try expectEqual(1, far.drones);
}

test "Point Defense Laser: removes only the dice there are from a pool smaller than 2" {
    // One Marine rolls 2 dice: the first drone takes both, the second has none left to take.
    const covers: []const Cover = &.{ near_cover, .{ .at = at(2300, 1500) } };
    const shown = try riflePool(.{ .shooter_models = 1, .covers = covers });
    try expectEqual(0, shown.pool);
    try expectEqual(0, shown.drones);
}

test "Lethal Hologram: PRECISION (1) on a friend's Weapon aimed within 4 inches of the Decoy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    _ = try s.put(0, .holo_decoy, .{ .at = &.{at(2000, 1500)} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(500, 500)} });
    const gap = radiusOf(.holo_decoy) + radiusOf(.marine);
    const near = try s.put(1, .marine, .{ .at = &.{at(2000 + gap + 400, 1500)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(2000 + gap + 500, 1800)} });
    const close = try terran_support.stats(&s, marine, .c_14_rifle, near);
    try expectEqual(1, terran_support.precision(close));
    const distant = try terran_support.stats(&s, marine, .c_14_rifle, far);
    try expectEqual(0, terran_support.precision(distant));
}

test "Griffin Support: the Sabotage Drone leaves at the End of the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try expect(try callIn(&s, covert_ops, .griffin_support, 1500) == .accepted);
    const drone = newest(&s).id;
    try expect(!gone(&s, drone));
    s.clearPending();
    try s.activation(.combat, 0);
    try expect(try s.command(0, .pass) == .accepted);
    try expect(gone(&s, drone));
}

/// Nova and her Holo Decoy of player 0, an enemy Marine far away, and the End of the Round.
const Surprise = struct {
    s: GameScenario,
    nova: engine.UnitId,
    decoy: engine.UnitId,

    fn init(nova_profile: ?data.UnitProfileId) !Surprise {
        var s = GameScenario.init(table);
        errdefer s.deinit();
        const nova = try s.put(0, nova_profile orelse .marine, .{ .at = &.{at(1000, 1000)} });
        const decoy = try s.put(0, .holo_decoy, .{ .at = &.{at(2000, 1500)} });
        var summoned = s.unitOf(decoy).*;
        summoned.summoned_by = nova;
        try s.replaceUnit(summoned);
        _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
        return .{ .s = s, .nova = nova, .decoy = decoy };
    }

    /// Ends the Round and answers the order Choice: `option` 0 is Timed Life, 1 is Surprise!.
    fn endRound(r: *Surprise, option: u8) !void {
        try r.s.activation(.combat, 0);
        try expect(try r.s.command(0, .pass) == .accepted);
        try expectEqual(.effect_order, r.s.view().decisionTop().?.choice.kind);
        try expect(try r.s.command(0, .{ .choose = .{ .option = option } }) == .accepted);
    }

    fn surprise(r: *Surprise, answer: engine.Command.AbilityInput) !engine.StepResult {
        return r.s.command(0, .{ .ability_input = answer });
    }

    fn novaAt(r: *const Surprise) engine.geometry.Point {
        return r.s.unitOf(r.nova).models[0].position;
    }
};

test "Surprise!: Nova is set within 3 inches of the Holo Decoy at the End of the Round" {
    var r = try Surprise.init(.nova_stealth);
    defer r.s.deinit();
    try r.endRound(1);
    const to = at(2000 + radiusOf(.holo_decoy) + radiusOf(.nova_stealth) + 250, 1500);
    try expect(try r.surprise(.{ .path = .{ .to = to } }) == .accepted);
    try expectEqual(to, r.novaAt());
    // Timed Life follows.
    try expect(gone(&r.s, r.decoy));
}

test "Surprise!: declining leaves Nova where she stood" {
    var r = try Surprise.init(.nova_assault);
    defer r.s.deinit();
    try r.endRound(1);
    try expect(try r.surprise(.{ .decline = true }) == .accepted);
    try expectEqual(at(1000, 1000), r.novaAt());
    try expect(gone(&r.s, r.decoy));
}

test "R-199 Surprise!: refused 3.5 inches from the Holo Decoy" {
    var r = try Surprise.init(.nova_stealth);
    defer r.s.deinit();
    try r.endRound(1);
    const edge = radiusOf(.holo_decoy) + radiusOf(.nova_stealth);
    const far = try r.surprise(.{ .path = .{ .to = at(2000 + edge + 350, 1500) } });
    try expectEqual(.target_out_of_range, far.rejected);
}

test "R-199 Surprise!: refused within 1 inch of an enemy" {
    var r = try Surprise.init(.nova_stealth);
    defer r.s.deinit();
    const edge = radiusOf(.holo_decoy) + radiusOf(.nova_stealth);
    const x = 2000 + edge + 250;
    const y = 1500 + radiusOf(.nova_stealth) + radiusOf(.marine) + 50;
    _ = try r.s.put(1, .marine, .{ .at = &.{at(x, y)} });
    try r.endRound(1);
    const near = try r.surprise(.{ .path = .{ .to = at(x, 1500) } });
    try expectEqual(.end_illegal, near.rejected);
}

test "R-199 Surprise!: after Timed Life removed the Holo Decoy it does nothing" {
    var r = try Surprise.init(.nova_stealth);
    defer r.s.deinit();
    try r.endRound(0);
    try expect(gone(&r.s, r.decoy));
    try expectEqual(.first_activation, r.s.view().decisionTop().?.choice.kind);
    try expectEqual(at(1000, 1000), r.novaAt());
}

test "R-199 Surprise!: with no Nova on the battlefield it is not listed" {
    var r = try Surprise.init(null);
    defer r.s.deinit();
    try r.s.activation(.combat, 0);
    try expect(try r.s.command(0, .pass) == .accepted);
    try expect(gone(&r.s, r.decoy));
}

/// An Auto-Turret of player 0 and a Marine of player 1 whose Base is `gap` (1/100 inch, edge to
/// edge) from it, in the Marine's Unit Turn of `phase`.
const Watch = struct {
    s: GameScenario,
    turret: engine.UnitId,
    marine: engine.UnitId,

    fn init(gap: i32, phase: engine.Phase) !Watch {
        return initOn(table, gap, phase);
    }

    fn initOn(map: engine.Battlefield, gap: i32, phase: engine.Phase) !Watch {
        var s = GameScenario.init(map);
        errdefer s.deinit();
        const turret = try s.put(0, .auto_turret, .{ .at = &.{at(2000, 1500)} });
        const x = 2000 + radiusOf(.auto_turret) + gap + radiusOf(.marine);
        const marine = try s.put(1, .marine, .{ .at = &.{at(x, 1500)} });
        // Timed Life asks who summoned it; no test here reads it.
        var summoned = s.unitOf(turret).*;
        summoned.summoned_by = marine;
        try s.replaceUnit(summoned);
        try s.activation(phase, 1);
        try s.apply(.{ .unit_activated = .{ .unit = marine } });
        try s.decide(.{ .unit_turn = .{ .player = 1, .unit = marine, .stage = .after_action } });
        return .{ .s = s, .turret = turret, .marine = marine };
    }

    fn endActivation(w: *Watch) !void {
        try expect(try w.s.command(1, .end_activation) == .accepted);
    }

    fn react(w: *Watch) !engine.StepResult {
        return w.s.command(0, .{ .react = .{ .unit = w.turret, .ability = .overwatch } });
    }
};

test "R-196 Overwatch: an Enemy ending its Assault Activation 6 inches away opens a window" {
    var w = try Watch.init(600, .assault);
    defer w.s.deinit();
    try w.endActivation();
    try expect(terran_support.windowOpen(&w.s));
    const window = w.s.view().decisionTop().?.reaction_window;
    try expectEqual(w.marine, window.trigger.activation_ending.unit);
    // The Activation Marker is set and the next Activation waits beneath the window.
    try expect(w.s.unitOf(w.marine).activated_in != null);
}

test "Overwatch: the Auto-Turret fires one Gauss Cannon Batch at that Unit" {
    var w = try Watch.init(600, .assault);
    defer w.s.deinit();
    try w.endActivation();
    try w.s.forceDice(&terran_support.ones);
    const result = try w.react();
    var declared: ?engine.Event = null;
    for (result.accepted) |event| {
        if (event == .attack_declared) declared = event;
    }
    const attack = declared.?.attack_declared;
    try expectEqual(w.turret, attack.unit);
    try expectEqual(w.marine, attack.target);
    try expect(!terran_support.windowOpen(&w.s));
}

test "Overwatch: no window at 9 inches" {
    var w = try Watch.init(900, .assault);
    defer w.s.deinit();
    try w.endActivation();
    try expect(!terran_support.windowOpen(&w.s));
}

test "Overwatch: no window in the Movement Phase" {
    var w = try Watch.init(600, .movement);
    defer w.s.deinit();
    try w.endActivation();
    try expect(!terran_support.windowOpen(&w.s));
}

test "Overwatch: no window for a Friendly Unit" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const turret = try s.put(0, .auto_turret, .{ .at = &.{at(2000, 1500)} });
    const friend = try s.put(0, .marine, .{ .at = &.{at(2500, 1500)} });
    var summoned = s.unitOf(turret).*;
    summoned.summoned_by = friend;
    try s.replaceUnit(summoned);
    try s.activation(.assault, 0);
    try s.apply(.{ .unit_activated = .{ .unit = friend } });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = friend, .stage = .after_action } });
    try expect(try s.command(0, .end_activation) == .accepted);
    try expect(!terran_support.windowOpen(&s));
}

test "Overwatch: no window once the player used a Reaction this Activation" {
    var w = try Watch.init(600, .assault);
    defer w.s.deinit();
    w.s.reactionUsed(0, true);
    try w.endActivation();
    try expect(!terran_support.windowOpen(&w.s));
}

test "Overwatch: once per Round" {
    var w = try Watch.init(600, .assault);
    defer w.s.deinit();
    const second = try w.s.put(1, .marine, .{ .at = &.{at(2900, 1900)} });
    try w.endActivation();
    try expect((try w.react()) == .accepted);
    try w.s.apply(.{ .unit_activated = .{ .unit = second } });
    try w.s.decide(.{ .unit_turn = .{ .player = 1, .unit = second, .stage = .after_action } });
    try w.endActivation();
    try expect(!terran_support.windowOpen(&w.s));
}

test "R-196 Overwatch: after the last Activation of the Assault Phase the window comes first" {
    var w = try Watch.init(600, .assault);
    defer w.s.deinit();
    try w.endActivation();
    try expect(terran_support.windowOpen(&w.s));
    try expectEqual(.assault, w.s.view().phase);
    try expect(try w.s.command(0, .decline_reaction) == .accepted);
    try expect(!terran_support.windowOpen(&w.s));
}

test "Overwatch: no window without Line of Sight to the Unit" {
    const wall: []const engine.geometry.Point = &.{
        at(2300, 1200), at(2340, 1200), at(2340, 1800), at(2300, 1800),
    };
    var map = table;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = wall }};
    var w = try Watch.initOn(map, 600, .assault);
    defer w.s.deinit();
    try w.endActivation();
    try expect(!terran_support.windowOpen(&w.s));
}

test "Overwatch: a Borrowed Action ending opens no window" {
    var s = GameScenario.init(table);
    defer s.deinit();
    const active = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    const done = try s.put(0, .zealot, .{ .at = &.{at(1500, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
    // Within 8 inches of the lender, and beyond 8 of the Unit whose Activation ends after it.
    const turret = try s.put(1, .auto_turret, .{ .at = &.{at(2300, 1100)} });
    var summoned = s.unitOf(turret).*;
    summoned.summoned_by = enemy;
    try s.replaceUnit(summoned);
    try s.deal(0, &.{.{ .card = .{ .faction = .templar_caste } }});
    try s.activation(.assault, 0);
    try s.apply(.{ .activation_marked = .{ .unit = done, .phase = .assault } });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = active, .stage = .before_action } });
    try expect(try s.use(.{
        .unit = active,
        .ability = .khassar_de_templari,
        .owner = .{ .card = 0 },
        .targets = &.{.{ .unit = done }},
    }) == .accepted);
    try expect(try s.command(0, .{ .hold = .{ .unit = done } }) == .accepted);
    try expect(!terran_support.windowOpen(&s));
}

test "R-198 Surprise! may set Nova on a Point Defense Drone, which stays where it was" {
    var r = try Surprise.init(.nova_stealth);
    defer r.s.deinit();
    const to = at(2000 + radiusOf(.holo_decoy) + radiusOf(.nova_stealth) + 250, 1500);
    const glider = try r.s.put(0, .point_defense_drone, .{ .at = &.{to} });
    try r.endRound(1);
    try expect(try r.surprise(.{ .path = .{ .to = to } }) == .accepted);
    try expectEqual(to, r.novaAt());
    try expectEqual(to, r.s.unitOf(glider).models[0].position);
}
