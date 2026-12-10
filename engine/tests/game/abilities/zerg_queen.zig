//! Game tests: the abilities of `abilities/zerg/queen.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const zerg_support = @import("zerg_support.zig");
const open_ground = zerg_support.open_ground;
const radius = zerg_support.radius;

/// Player 0's Marine attacks player 1's `hurt`; a Queen's Base is `gap` from the target's.
const HurtNearQueen = struct {
    s: GameScenario,
    marine: engine.UnitId,
    hurt: engine.UnitId,
    queen: engine.UnitId,

    fn init(hurt: data.UnitProfileId, gap: i32) !HurtNearQueen {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
        const target = try s.put(1, hurt, .{ .at = &.{at(1600, 1000)} });
        const y = 1000 + gap + radius(hurt) + radius(.queen);
        const queen = try s.put(1, .queen, .{ .at = &.{at(1600, y)} });
        try s.deal(1, &.{.{ .card = .{ .faction = .zerg_swarm } }});
        try s.activation(.assault, 0);
        return .{ .s = s, .marine = marine, .hurt = target, .queen = queen };
    }

    /// Every Attack Die hits and every other die fails. Returns the open window, if any.
    fn attack(w: *HurtNearQueen, target: engine.UnitId) !?engine.Decision.ReactionWindow {
        const dice = data.units[@backingInt(data.UnitProfileId.marine)]
            .weapons[0].rate_of_attack.dice;
        var faces: [32]engine.Event.DieFace = @splat(1);
        @memset(faces[0..dice], 6);
        try w.s.forceDice(&faces);
        const result = try w.s.command(0, .{ .ranged_attack = .{
            .unit = w.marine,
            .weapon = 0,
            .target = target,
        } });
        try expect(result == .accepted);
        const top = w.s.view().decisionTop() orelse return null;
        return if (top == .reaction_window) top.reaction_window else null;
    }
};

test "Transfusion: another friendly Biological Unit within 4 inches suffers 2 less Damage" {
    var w = try HurtNearQueen.init(.kerrigan, 400);
    defer w.s.deinit();
    const window = (try w.attack(w.hurt)).?;
    const amount = window.trigger.damage_total.amount;
    try expectEqual(1, window.player);
    const result = try w.s.command(1, .{ .react = .{
        .unit = w.queen,
        .ability = .transfusion,
        .payment = &.{0},
    } });
    try expect(result == .accepted);
    try expectEqual(amount -| 2, w.s.unitOf(w.hurt).damage);
}

test "Transfusion: a friendly Omega Worm may be the Unit, as the text says so" {
    var worm = try HurtNearQueen.init(.omega_worm, 400);
    defer worm.s.deinit();
    try expect(try worm.attack(worm.hurt) != null);
}

test "Transfusion: not offered past 4 inches, for the Queen herself, or a non-Biological Unit" {
    var far = try HurtNearQueen.init(.kerrigan, 401);
    defer far.s.deinit();
    try expectEqual(null, try far.attack(far.hurt));

    var own = try HurtNearQueen.init(.kerrigan, 400);
    defer own.s.deinit();
    try expectEqual(null, try own.attack(own.queen));

    var machine = try HurtNearQueen.init(.goliath, 400);
    defer machine.s.deinit();
    try expectEqual(null, try machine.attack(machine.hurt));
}
