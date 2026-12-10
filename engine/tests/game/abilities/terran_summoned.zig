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
