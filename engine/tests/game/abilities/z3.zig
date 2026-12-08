//! Game tests: the abilities of batch Z3.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const Question = engine.characteristics.Question;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
/// Any size: the cards' token sizes are not in the data.
const token_radius = 50;

const cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .zerg_swarm } },
    .{ .card = .{ .creep = .accelerating_creep } },
    .{ .card = .{ .faction = .kerrigans_swarm } },
    .{ .card = .{ .tactical = .hatchery } },
    .{ .card = .{ .tactical = .overlord } },
};
const swarm = 0;
const accelerating = 1;
const kerrigans = 2;
const hatchery = 3;
const overlord = 4;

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
    s.state.public.players[0].cards = cards;
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = 0 } });
}

fn tumor(s: *GameScenario, owner: engine.PlayerId, x: i32, y: i32) !void {
    try s.apply(.{ .token_added = .{
        .id = engine.tokens.nextId(&s.state.public),
        .kind = .creep_tumor,
        .owner = owner,
        .from_unit = null,
        .circle = .{ .centre = at(x, y), .radius = token_radius },
    } });
}

fn use(
    s: *GameScenario,
    unit: engine.UnitId,
    owner: engine.AbilityOwner,
    ability: data.AbilityId,
    targets: []const engine.Target,
    paid: []const u16,
) !engine.StepResult {
    return s.command(0, .{ .use_ability = .{
        .unit = unit,
        .owner = owner,
        .ability = ability,
        .targets = targets,
        .payment = paid,
    } });
}

fn speed(s: *GameScenario, unit: engine.UnitId) ?u8 {
    const reader = s.reader();
    return engine.characteristics.speed(&reader, unit);
}

test "Source of Creep: a Ground Zerg Unit within 6 inches of the Bile Launcher is ON CREEP" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try put(&s, 1, .bile_launcher, &.{}, &.{at(1000, 1000)});
    const near = try put(&s, 0, .roach, &.{}, &.{at(1600, 1000)});
    const far = try put(&s, 0, .roach, &.{}, &.{at(2500, 1000)});
    try expect(s.reader().onCreep(near));
    try expect(!s.reader().onCreep(far));
}

test "Speed on Creep: +1 Speed for a Friendly Zerg Unit ON CREEP" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    const printed = speed(&s, roach).?;
    s.state.public.players[0].cards = cards;
    try expectEqual(printed, speed(&s, roach).?);
    try tumor(&s, 1, 1400, 1000);
    try expectEqual(printed + 1, speed(&s, roach).?);
}

test "R-147 Speed on Creep: none during another Unit's turn" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    const other = try put(&s, 0, .roach, &.{}, &.{at(1000, 1400)});
    const printed = speed(&s, roach).?;
    s.state.public.players[0].cards = cards;
    try tumor(&s, 0, 1400, 1200);
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = other, .stage = .before_action } });
    try expectEqual(printed, speed(&s, roach).?);
    try expectEqual(printed + 1, speed(&s, other).?);
}

test "Creep Speed: +2 Speed while the Queen is ON CREEP, with Speed on Creep (FAQ)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try put(&s, 0, .queen, &.{.creep_speed}, &.{at(1000, 1000)});
    try expectEqual(4, speed(&s, queen).?);
    try tumor(&s, 0, 1400, 1000);
    try expectEqual(6, speed(&s, queen).?);
    s.state.public.players[0].cards = cards;
    try expectEqual(7, speed(&s, queen).?);
}

fn dodge(s: *GameScenario, defender: engine.UnitId) u8 {
    const reader = s.reader();
    var question: Question = .{ .target_keywords = .{ .defender = defender, .attacker = null } };
    engine.characteristics.ask(&reader, defender, &question);
    return question.target_keywords.dodge;
}

test "Reactive Tissue: DODGE (1) while ON CREEP" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    s.state.public.players[0].cards = &.{.{ .card = .{ .creep = .reactive_creep } }};
    try expectEqual(0, dodge(&s, roach));
    try tumor(&s, 0, 1400, 1000);
    try expectEqual(1, dodge(&s, roach));
}

test "Glial Reconstitution: BUFF SPEED (1), or (2) ON CREEP" {
    for ([_]bool{ false, true }) |on_creep| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const roach = try put(&s, 0, .roach, &.{.glial_reconstitution}, &.{at(1000, 1000)});
        if (on_creep) try tumor(&s, 0, 1400, 1000);
        s.state.public.players[0].cards = &.{.{ .card = .{ .faction = .zerg_swarm } }};
        try s.phase(1, .movement);
        try s.decide(.{ .activation = .{ .player = 0 } });
        const printed = speed(&s, roach).?;
        const owner: engine.AbilityOwner = .{ .unit = roach };
        const result = try use(&s, roach, owner, .glial_reconstitution, &.{}, &.{0});
        try expect(result == .accepted);
        const buff: u8 = if (on_creep) 2 else 1;
        try expectEqual(printed + buff, speed(&s, roach).?);
    }
}

/// The stats of the Unit's first weapon of `phase` against `target`.
fn statsOf(
    s: *GameScenario,
    attacker: engine.UnitId,
    phase: engine.Phase,
    target: engine.UnitId,
) !engine.characteristics.WeaponStats {
    const reader = s.reader();
    const carried = engine.targeting.loadoutOf(&reader, attacker);
    for (carried.slots()) |*slot| {
        if (!std.mem.eql(u8, @tagName(slot.weapon.phase), @tagName(phase))) continue;
        return engine.characteristics.weapon(&reader, attacker, slot, target);
    }
    return error.NoSuchWeapon;
}

test "Wild Mutation: ON CREEP, BUFF Speed (1) and PRECISION (1) on the first used Weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    const enemy = try put(&s, 1, .marine, &.{}, &.{at(1600, 1000)});
    try turn(&s, .assault);
    const owner: engine.AbilityOwner = .{ .card = kerrigans };
    const off_creep = try use(&s, roach, owner, .wild_mutation, &.{}, &.{});
    try expectEqual(.target_illegal, off_creep.rejected);

    try tumor(&s, 0, 1000, 1400);
    const before = speed(&s, roach).?;
    try expect((try use(&s, roach, owner, .wild_mutation, &.{}, &.{})) == .accepted);
    try expectEqual(before + 1, speed(&s, roach).?);
    const spines = try statsOf(&s, roach, .assault, enemy);
    try expectEqual(1, spines.once_keywords.len);
    try expectEqual(1, spines.once_keywords[0].precision);

    const shot = try s.command(0, .{ .ranged_attack = .{
        .unit = roach,
        .weapon = 0,
        .target = enemy,
    } });
    try expect(shot == .accepted);
    // The grant is spent (R-099); the Speed stays.
    try expectEqual(0, (try statsOf(&s, roach, .combat, enemy)).once_keywords.len);
    try expectEqual(before + 1, speed(&s, roach).?);
}

test "Domineering Presence: another Friendly Unit within 6 inches counts 1 more Supply" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try put(&s, 0, .queen, &.{.domineering_presence}, &.{at(1000, 1000)});
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1600, 1000)});
    const far = try put(&s, 0, .roach, &.{}, &.{at(2500, 1000)});
    try turn(&s, .movement);
    const owner: engine.AbilityOwner = .{ .unit = queen };
    for ([_]engine.UnitId{ queen, far }) |wrong| {
        const refused = try use(
            &s,
            queen,
            owner,
            .domineering_presence,
            &.{.{ .unit = wrong }},
            &.{swarm},
        );
        try expect(refused == .rejected);
    }
    const reader = s.reader();
    const before = engine.supply.objectiveSupply(&reader, roach, 0);
    const targets: []const engine.Target = &.{.{ .unit = roach }};
    const done = try use(&s, queen, owner, .domineering_presence, targets, &.{swarm});
    try expect(done == .accepted);
    try expectEqual(before + 1, engine.supply.objectiveSupply(&s.reader(), roach, 0));
}

fn linkReduction(s: *GameScenario, queen: engine.UnitId, cost: u8) u8 {
    const reader = s.reader();
    var question: Question = .{ .ability_cost = .{
        .unit = queen,
        .ability = .spawn_creep_tumor,
        .cost = cost,
    } };
    engine.characteristics.ask(&reader, queen, &question);
    return question.ability_cost.reduction;
}

test "Psionic Link: 1 BM off once a Round with 7 Friendly models within 6 inches" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try put(&s, 0, .queen, &.{.domineering_presence}, &.{at(1000, 1000)});
    const five = [_]Point{
        at(1200, 1000), at(1300, 1000), at(1400, 1000), at(1500, 1000), at(1600, 1000),
    };
    _ = try put(&s, 0, .zergling, &.{}, &five);
    // The Queen and five make six.
    try expectEqual(0, linkReduction(&s, queen, 1));
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1400)});
    try expectEqual(1, linkReduction(&s, queen, 1));
    // A free ability does not use it up.
    try expectEqual(0, linkReduction(&s, queen, 0));

    try turn(&s, .movement);
    const owner: engine.AbilityOwner = .{ .unit = queen };
    const targets: []const engine.Target = &.{.{ .unit = roach }};
    const free = try use(&s, queen, owner, .domineering_presence, targets, &.{});
    try expect(free == .accepted);
    try expectEqual(0, linkReduction(&s, queen, 1));
}

fn removalMove(s: *GameScenario, player: engine.PlayerId, unit: engine.UnitId, to: Point) !void {
    try s.decide(.{ .activation = .{ .player = player } });
    const moved = try s.command(player, .{ .move = .{ .unit = unit, .leader = 0, .to = to } });
    try expect(moved == .accepted);
}

test "Creep Removal: an Enemy Unit ending a Move within 1 inch removes the tumor" {
    // 1.01 inches between the token's edge and the Base, then well within.
    const ends = [_]Point{ at(1500 - 101 - 50 - 63, 1000), at(1500, 1125) };
    for (ends, [_]usize{ 3, 2 }) |end, left| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const marine = try put(&s, 1, .marine, &.{}, &.{at(1000, 1000)});
        s.state.public.players[0].cards = cards;
        try tumor(&s, 0, 1500, 1000);
        try tumor(&s, 0, 1500, 2000);
        // The enemy's own tumor is not Friendly to the card.
        try tumor(&s, 1, 1500, 1250);
        try s.phase(1, .movement);
        try removalMove(&s, 1, marine, end);
        try expectEqual(left, s.state.public.tokens.len);
    }
}

test "Creep Removal: a Friendly Unit's Move removes nothing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{}, &.{at(1000, 1000)});
    s.state.public.players[0].cards = cards;
    try tumor(&s, 0, 1500, 1000);
    try s.phase(1, .movement);
    try removalMove(&s, 0, roach, at(1500, 1150));
    try expectEqual(1, s.state.public.tokens.len);
}

test "R-148 Living Glob of Tissue: only the card holder's Creep Tumors get it" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.state.public.players[0].cards = cards;
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    var ctx: engine.Ctx = .{
        .exec = &exec,
        .reader = s.reader(),
        .player = 0,
        .ability = .creep_spread,
        .resolving_floor = 0,
    };
    for ([_]engine.PlayerId{ 0, 1 }) |owner| {
        try ctx.addToken(.{
            .id = owner,
            .kind = .creep_tumor,
            .owner = owner,
            .from_unit = null,
            .circle = .{ .centre = at(1000, 1000), .radius = token_radius },
        });
    }
    const placed = s.state.public.tokens;
    try expect(placed[0].stay_in_play);
    try expect(placed[0].displacement);
    // The card is player 0's.
    try expect(!placed[1].stay_in_play);
    try expect(!placed[1].displacement);
}

test "Spawn Creep Tumor, Creep Spread and Excrete Creep wait for the token's size" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const queen = try put(&s, 0, .queen, &.{}, &.{at(1000, 1000)});
    const spot: []const engine.Target = &.{.{ .point = at(1113, 1000) }};
    try turn(&s, .movement);
    const own: engine.AbilityOwner = .{ .unit = queen };
    const spawned = try use(&s, queen, own, .spawn_creep_tumor, spot, &.{swarm});
    try expectEqual(.ability_not_implemented, spawned.rejected);
    const card: engine.AbilityOwner = .{ .card = hatchery };
    const spread = try use(&s, queen, card, .creep_spread, spot, &.{});
    try expectEqual(.ability_not_implemented, spread.rejected);
    try turn(&s, .assault);
    const sac: engine.AbilityOwner = .{ .card = overlord };
    const excreted = try use(&s, queen, sac, .excrete_creep, spot, &.{});
    try expectEqual(.ability_not_implemented, excreted.rejected);
}

fn lurkingEvade(s: *GameScenario, defender: engine.UnitId, attacker: engine.UnitId) struct {
    granted: bool,
    modifier: i16,
} {
    const reader = s.reader();
    var grant: Question = .{ .evade_granted = .{
        .defender = defender,
        .attacker = attacker,
        .attack_kind = .ranged,
    } };
    engine.characteristics.ask(&reader, defender, &grant);
    var roll: Question = .{ .evade_roll = .{
        .defender = defender,
        .attacker = attacker,
        .attack_kind = .ranged,
    } };
    engine.characteristics.ask(&reader, defender, &roll);
    return .{
        .granted = grant.evade_granted.granted,
        .modifier = roll.evade_roll.tally.modifier,
    };
}

test "R-146 Lurking: Stationary, Evade against the first Ranged Attack, +1 ON CREEP" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const hydra = try put(&s, 0, .hydralisk, &.{.lurking}, &.{ at(1600, 1000), at(1600, 1100) });
    const first = try put(&s, 1, .marine, &.{}, &.{at(1000, 1000)});
    const second = try put(&s, 1, .marine, &.{}, &.{at(1000, 1400)});
    try expect(!lurkingEvade(&s, hydra, first).granted);
    try s.apply(.{ .status_changed = .{ .unit = hydra, .status = .stationary, .on = true } });
    try expect(lurkingEvade(&s, hydra, first).granted);
    try expectEqual(0, lurkingEvade(&s, hydra, first).modifier);
    try tumor(&s, 0, 2000, 1000);
    try expectEqual(1, lurkingEvade(&s, hydra, first).modifier);

    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 1 } });
    const shot = try s.command(1, .{ .ranged_attack = .{
        .unit = first,
        .weapon = 0,
        .target = hydra,
    } });
    try expect(shot == .accepted);
    const after = lurkingEvade(&s, hydra, second);
    try expect(!after.granted);
    try expectEqual(0, after.modifier);
}

test "FAQ: Wild Mutation and Glial Reconstitution are both BUFF Speed and do not stack" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roach = try put(&s, 0, .roach, &.{.glial_reconstitution}, &.{at(1000, 1000)});
    try tumor(&s, 1, 1400, 1000);
    try turn(&s, .movement);
    const before = speed(&s, roach).?;
    const own: engine.AbilityOwner = .{ .unit = roach };
    const glial = try use(&s, roach, own, .glial_reconstitution, &.{}, &.{swarm});
    try expect(glial == .accepted);
    const card: engine.AbilityOwner = .{ .card = kerrigans };
    try expect((try use(&s, roach, card, .wild_mutation, &.{}, &.{})) == .accepted);
    try expectEqual(before + 2, speed(&s, roach).?);
}
