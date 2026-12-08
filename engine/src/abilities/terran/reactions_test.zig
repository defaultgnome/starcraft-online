//! Siege Tank cards that grant a weapon keyword. White-box: the attack they grant to is started
//! by hand, because a Unit in SIEGE MODE fires only its template weapon, which cannot be
//! targeted yet.

const std = @import("std");
const engine = @import("../../root.zig");
const sequence = @import("../../attack/sequence.zig");
const data = @import("data");
const GameScenario = engine.GameScenario;
const at = GameScenario.at;
const WeaponKeyword = @FieldType(engine.Effect.KeywordGrant, "keyword");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn status(s: *GameScenario, unit: engine.UnitId, kind: engine.StatusKind, on: bool) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = kind, .on = on } });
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

// Data gap (#22, D2: template sizes) blocks Smart Shells and Shaped Blast end to end: a Unit in
// SIEGE MODE fires only its Shock Cannon, a template weapon that cannot be targeted yet. So they
// are asked directly, and resolved on a hand-built attack.

/// A Siege Tank with `upgrade`, in SIEGE MODE, and Marines.
const Tank = struct {
    s: GameScenario,
    tank: engine.UnitId,
    target: engine.UnitId,

    const cannon = "Shock Cannon";

    fn init(upgrade: data.UpgradeId) !Tank {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const tank = try s.put(0, .siege_tank, .{
            .at = &.{at(1000, 1000)},
            .upgrades = &.{upgrade},
        });
        const target = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
        try s.activation(.assault, 0);
        try status(&s, tank, .siege_mode, true);
        return .{ .s = s, .tank = tank, .target = target };
    }

    fn grant(t: *Tank, ability: data.AbilityId) engine.rules.question.TargetingGrant {
        var question: engine.rules.question.Question = .{ .targeting_grant = .{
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
        const started = t.s.ctx(0, ability);
        try sequence.start(started.exec, .{
            .attacker = t.tank,
            .weapon = cannon,
            .target = t.target,
            .phase = .assault,
            .acting_models = &.{.{ .unit = t.tank, .model = 0 }},
            .long_range_models = 0,
            .casualty_rule = .any,
        });
        var ctx = t.s.ctx(0, ability);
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
