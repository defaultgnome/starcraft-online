//! Game tests: the abilities of `abilities/zerg/faction_cards.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const zerg_support = @import("zerg_support.zig");
const Attacked = zerg_support.Attacked;
const beginClawsTurn = zerg_support.beginClawsTurn;
const beginKitTurn = zerg_support.beginKitTurn;
const keyword = zerg_support.keyword;
const open_ground = zerg_support.open_ground;
const radius = zerg_support.radius;
const refusedBy = zerg_support.refusedBy;
const statsOf = zerg_support.statsOf;
const statuses = zerg_support.statuses;
const swarm = zerg_support.swarm;

const zagaras = 4;

/// The Target Number of the first roll made for `purpose`; null when none is.
fn targetNumber(result: engine.StepResult, purpose: anytype) ?u4 {
    for (result.accepted) |event| {
        if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
        return event.dice_rolled.target_number;
    }
    return null;
}

fn asksForCreep(
    arena: std.mem.Allocator,
    list: engine.lists.List,
    settings: engine.lists.TableSettings,
) !bool {
    const report = try engine.lists.validate(arena, list, .current, settings);
    for (report.violations) |violation| {
        if (violation.rule == .creep_card_missing) return true;
    }
    return false;
}

test "Scourge Queen: outnumbering the Engaged enemies gives INSTANT and PRECISION (4)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const lings = try s.put(0, .zergling, .{ .at = &.{ at(1000, 1000), at(1000, 1120) } });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    try beginClawsTurn(&s, .combat, 0);

    try expect((try s.use(.{
        .unit = lings,
        .owner = .{ .card = zagaras },
        .ability = .scourge_queen,
    })) == .accepted);
    const claws = try statsOf(&s, lings, .combat, enemy);
    try expectEqual(0, keyword(claws, .instant));
    try expectEqual(4, keyword(claws, .precision));
}

test "Scourge Queen is refused without more models than the Engaged enemies" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const lings = try s.put(0, .zergling, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    try beginClawsTurn(&s, .combat, 0);

    const refused = try s.use(.{
        .unit = lings,
        .owner = .{ .card = zagaras },
        .ability = .scourge_queen,
    });
    try expectEqual(.target_illegal, refused.rejected);
}

test "Instinctive Reaction: an Evade Roll against a Close Combat Attack" {
    var a = try Attacked.init(.combat, .zergling, &.{}, .marine);
    defer a.s.deinit();
    try a.hold(zagaras);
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
    try a.hold(zagaras);
    _ = try a.attack(0);
    try expectEqual(null, a.window());
}

test "Brood Instinct: +1 to the Evade Roll" {
    var a = try Attacked.init(.assault, .zergling, &.{}, .marine);
    defer a.s.deinit();
    try a.hold(swarm);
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

test "Rapid Burrowing: a friendly Ground Zerg Unit burrows, even already Activated" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try s.put(0, .queen, .{ .at = &.{at(1000, 1000)} });
    const roach = try s.put(0, .roach, .{ .at = &.{at(3000, 2000)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    try s.apply(.{ .activation_marked = .{ .unit = roach, .phase = .movement } });
    const target: []const engine.Target = &.{.{ .unit = roach }};
    try expectEqual(null, try refusedBy(&s, .{
        .unit = queen,
        .owner = .{ .card = 0 },
        .ability = .rapid_burrowing,
        .targets = target,
    }));
    try expect(statuses(&s, roach).burrowed);
    try expect(!statuses(&s, queen).burrowed);
}

test "Rapid Burrowing: refused for an enemy, an Engaged, a non-Zerg or a Structure target" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try s.put(0, .queen, .{ .at = &.{at(500, 500)} });
    const engaged = try s.put(0, .roach, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .roach, .{ .at = &.{at(1000 + 2 * radius(.roach), 1000)} });
    const far_enemy = try s.put(1, .roach, .{ .at = &.{at(3000, 1000)} });
    const terran = try s.put(0, .marine, .{ .at = &.{at(2000, 2000)} });
    const launcher = try s.put(0, .bile_launcher, .{ .at = &.{at(3000, 2500)} });
    try beginKitTurn(&s, .movement, .roach_warren);
    for ([_]engine.UnitId{ engaged, enemy, far_enemy, terran, launcher }) |unit| {
        const target: []const engine.Target = &.{.{ .unit = unit }};
        const refused = try refusedBy(&s, .{
            .unit = queen,
            .owner = .{ .card = 0 },
            .ability = .rapid_burrowing,
            .targets = target,
        });
        try expectEqual(.target_illegal, refused);
    }
    const none = try refusedBy(&s, .{
        .unit = queen,
        .owner = .{ .card = 0 },
        .ability = .rapid_burrowing,
    });
    try expectEqual(.target_illegal, none);
}

test "Zerg Creep: the army adds exactly one Creep Card" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var list: engine.lists.List = .{ .faction_card = .zerg_swarm };
    const settings: engine.lists.TableSettings = .{ .scale = .standard };
    try expect(try asksForCreep(arena.allocator(), list, settings));
    list.creep_card = .accelerating_creep;
    try expect(!try asksForCreep(arena.allocator(), list, settings));
}
