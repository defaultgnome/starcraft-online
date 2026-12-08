//! Game tests: the abilities of `abilities/zerg/zagara.zig`.

const std = @import("std");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Question = engine.rules.question.Question;
const zerg_support = @import("zerg_support.zig");
const Charge = zerg_support.Charge;
const beginSpeedTurn = zerg_support.beginSpeedTurn;
const impactModifier = zerg_support.impactModifier;
const open_ground = zerg_support.open_ground;
const swarm = zerg_support.swarm;

const Brood = struct {
    zagara: engine.UnitId,
    ling: engine.UnitId,
    roach: engine.UnitId,
    enemy: engine.UnitId,
};

fn brood(s: *GameScenario) !Brood {
    const zagara = try s.put(0, .zagara, .{ .at = &.{at(1000, 1000)} });
    const ling = try s.put(0, .zergling, .{ .at = &.{at(1000, 1600)} });
    const roach = try s.put(0, .roach, .{ .at = &.{at(1000, 2200)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    try beginSpeedTurn(s, .movement);
    return .{ .zagara = zagara, .ling = ling, .roach = roach, .enemy = enemy };
}

fn tough(s: *GameScenario, defender: engine.UnitId, attacker: engine.UnitId) u8 {
    const reader = s.reader();
    var question: Question = .{ .target_keywords = .{
        .defender = defender,
        .attacker = attacker,
    } };
    engine.rules.ask.ask(&reader, defender, &question);
    return question.target_keywords.tough;
}

fn hasCritical(s: *GameScenario, attacker: engine.UnitId, target: engine.UnitId) !bool {
    const reader = s.reader();
    const carried = reader.loadout(attacker);
    const slot = &carried.slots()[0];
    const stats = try engine.rules.characteristics.weapon(&reader, attacker, slot, target);
    for (stats.keywords) |keyword| {
        if (keyword == .critical_hit) return keyword.critical_hit == 1;
    }
    return false;
}

fn choose(s: *GameScenario, units: Brood, option: u8) !engine.StepResult {
    return s.use(.{
        .unit = units.zagara,
        .ability = .broodmother,
        .payment = &.{swarm},
        .option = option,
    });
}

test "R-136 Broodmother reads the Size at each roll, not when used" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try brood(&s);
    const roach = units.roach;
    try s.apply(.{ .status_changed = .{ .unit = roach, .status = .burrowed, .on = true } });
    try expect((try choose(&s, units, 1)) == .accepted);
    try expect(!try hasCritical(&s, roach, units.enemy));
    try s.apply(.{ .status_changed = .{ .unit = roach, .status = .burrowed, .on = false } });
    try expect(try hasCritical(&s, roach, units.enemy));
}

test "Broodmother: the chosen effect reaches the friendly Units of its Size" {
    for (0..3) |option| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        const units = try brood(&s);
        try expect((try choose(&s, units, @intCast(option))) == .accepted);
        const impact: Charge = .{ .charger = units.ling, .target = units.enemy };
        try expectEqual(@as(i16, if (option == 0) 1 else 0), impactModifier(&s, impact));
        try expectEqual(option == 1, try hasCritical(&s, units.roach, units.enemy));
        try expect(!try hasCritical(&s, units.zagara, units.enemy));
        try expectEqual(@as(u8, if (option == 2) 1 else 0), tough(&s, units.zagara, units.enemy));
        try expectEqual(0, tough(&s, units.roach, units.enemy));
    }
}

test "R-121 Broodmother refuses the effect of the previous Round, and ends with the Round" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const units = try brood(&s);
    try expect((try choose(&s, units, 2)) == .accepted);
    try s.apply(.round_cleaned_up);
    try s.phase(2, .movement);
    try expectEqual(0, tough(&s, units.zagara, units.enemy));
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.target_illegal, (try choose(&s, units, 2)).rejected);
    try expect((try choose(&s, units, 0)) == .accepted);
}
