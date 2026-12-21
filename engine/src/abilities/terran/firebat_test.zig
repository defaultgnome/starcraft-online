//! Firebat Stimpack: the Effect it leaves answers for its carrier alone.

const std = @import("std");
const engine = @import("../../root.zig");
const data = @import("data");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const Question = engine.rules.question.Question;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

const Fixture = struct {
    s: GameScenario,
    firebat: engine.UnitId,
    enemy: engine.UnitId,

    fn init() !Fixture {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const firebat = try s.put(0, .firebat, .{ .at = &.{at(1000, 1000)} });
        const enemy = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
        try s.activation(.movement, 0);
        const refused = try s.resolve(.{
            .player = 0,
            .owner = .{ .unit = firebat },
            .ability = .firebat_stimpack,
            .acting_unit = firebat,
            .targets = &.{},
        });
        try expect(refused == null);
        return .{ .s = s, .firebat = firebat, .enemy = enemy };
    }

    fn effect(f: *Fixture) engine.Effect {
        const reader = f.s.reader();
        return reader.findEffect(f.firebat, .firebat_stimpack).?;
    }

    fn ask(f: *Fixture, question: *Question, attacker: engine.UnitId) void {
        _ = attacker;
        const reader = f.s.reader();
        const holder: engine.abilities.Holder = .{ .effect = .{
            .unit = f.firebat,
            .effect = f.effect(),
        } };
        engine.abilities.ability(.firebat_stimpack).answer.?(&reader, holder, question);
    }

    fn weapon(f: *Fixture, attacker: engine.UnitId, id: data.WeaponId, phase: anytype) Question {
        var question: Question = .{ .weapon = .{
            .attacker = attacker,
            .target = f.enemy,
            .id = id,
            .phase = phase,
        } };
        f.ask(&question, attacker);
        return question;
    }
};

test "Stimpack: 2 non-lethal damage, BUFF Speed (3)" {
    var f = try Fixture.init();
    defer f.s.deinit();
    try expectEqual(2, f.s.reader().unit(f.firebat).damage);
    var question: Question = .{ .speed = .{} };
    f.ask(&question, f.firebat);
    try expectEqual(3, question.speed.buff);
}

test "Stimpack: PRECISION (3) on the Perdition Flamethrower and the Flame Strike" {
    var f = try Fixture.init();
    defer f.s.deinit();
    const ranged = f.weapon(f.firebat, .perdition_flamethrower, .assault);
    try expectEqual(1, ranged.weapon.keywords().len);
    try expectEqual(3, ranged.weapon.keywords()[0].precision);
    const melee = f.weapon(f.firebat, .flame_strike, .combat);
    try expectEqual(1, melee.weapon.keywords().len);
    try expectEqual(3, melee.weapon.keywords()[0].precision);
}

test "Stimpack: an enemy attacker's weapon gains nothing" {
    var f = try Fixture.init();
    defer f.s.deinit();
    const question = f.weapon(f.enemy, .c_14_rifle, .assault);
    try expectEqual(0, question.weapon.keywords().len);
}
