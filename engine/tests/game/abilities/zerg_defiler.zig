//! Game tests: the abilities of `abilities/zerg/defiler.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const zerg_support = @import("zerg_support.zig");
const beginBileTurn = zerg_support.beginBileTurn;
const open_ground = zerg_support.open_ground;
const rolls = zerg_support.rolls;
const setToken = zerg_support.setToken;
const swarm = zerg_support.swarm;

const Swarmed = struct {
    s: GameScenario,
    defiler: engine.UnitId,
    target: engine.UnitId,
    attacker: engine.UnitId,

    /// A Marine shoots a friendly Zergling beside a Dark Swarm token.
    fn init(swarmed: *Swarmed) !void {
        swarmed.s = GameScenario.init(open_ground);
        const s = &swarmed.s;
        swarmed.defiler = try s.put(0, .defiler, .{ .at = &.{at(1000, 1000)} });
        swarmed.target = try s.put(0, .zergling, .{ .at = &.{at(1300, 1000)} });
        swarmed.attacker = try s.put(1, .marine, .{ .at = &.{at(2000, 1000)} });
        _ = try setToken(s, .dark_swarm, .gestate_dark_swarm, 0, swarmed.defiler, at(1150, 1100));
        try beginBileTurn(s, .assault, 1);
        const shot = try s.command(1, .{ .ranged_attack = .{
            .unit = swarmed.attacker,
            .target = swarmed.target,
            .weapon = 0,
        } });
        try expect(shot == .accepted);
    }
};

/// Consume is another file's: a stand-in beside the real Dark Swarm.
fn consuming(id: data.AbilityId) engine.abilities.Ability {
    return switch (id) {
        .consume => .{ .kind = .passive },
        else => engine.abilities.ability(id),
    };
}

test "Gestate Dark Swarm: sets a Dark Swarm token, and is offered" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const defiler = try s.put(0, .defiler, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try beginBileTurn(&s, .movement, 0);
    const listed = try engine.query.usableAbilities(s.arena.allocator(), s.view(), defiler);
    var offered = false;
    for (listed) |option| offered = offered or option.ability == .gestate_dark_swarm;
    try expect(offered);
    const set: engine.Command.UseAbility = .{
        .unit = defiler,
        .owner = .{ .unit = defiler },
        .ability = .gestate_dark_swarm,
        .targets = &.{.{ .point = at(1200, 1000) }},
        .payment = &.{},
    };
    try expect((try s.command(0, .{ .use_ability = set })) == .accepted);
    try expectEqual(.dark_swarm, s.view().tokens[0].kind);
}

test "Dark Swarm: the targeted Size 1 Unit rolls Evade with +1" {
    var swarmed: Swarmed = undefined;
    try swarmed.init();
    const s = &swarmed.s;
    defer s.deinit();
    try s.forceDice(&.{ 6, 6 });
    const result = try s.command(0, .{ .react = .{
        .unit = swarmed.defiler,
        .ability = .dark_swarm,
        .payment = &.{swarm},
    } });
    const evade = s.reader().profile(swarmed.target).evade;
    const rolled = rolls(result.accepted, .evade);
    try expect(rolled.dice > 0);
    // A Zergling's printed Evade, or 6+ with none, less the +1.
    try expectEqual((evade orelse 6) - 1, rolled.target_number.?);
}

test "R-105 Consume may remove the attacked Unit, and the attack ends with no target" {
    var swarmed: Swarmed = undefined;
    try swarmed.init();
    const s = &swarmed.s;
    defer s.deinit();
    var react: engine.Command.React = .{ .unit = swarmed.defiler, .ability = .dark_swarm };
    react.discounts = &.{.{ .consume = .{ .unit = swarmed.target, .model = 0 } }};
    s.useAbilities(&consuming);
    try expectEqual(null, try s.react(0, react));
    try expect(s.unitOf(swarmed.target).destroyed);
    // Whatever the removal asks is declined, and the attack runs out.
    for (0..4) |_| {
        const top = s.view().decisionTop().?;
        if (top != .reaction_window) break;
        try expect((try s.command(top.player(), .decline_reaction)) == .accepted);
    }
    const left = s.view().decisionTop().?;
    try expect(left == .unit_turn or left == .activation);
}

/// A Defiler uses Plague at `point`, paying `bm` cards; a hidden Goliath stands at (1500, 1000).
fn plagued(point: engine.geometry.Point, bm: usize, faces: []const engine.Event.DieFace) !struct {
    result: engine.StepResult,
    damage: u16,
    hidden: bool,
} {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const defiler = try s.put(0, .defiler, .{ .at = &.{at(1000, 1000)}, .upgrades = &.{.plague} });
    const goliath = try s.put(1, .goliath, .{ .at = &.{at(1500, 1000)} });
    try s.apply(.{ .status_changed = .{ .unit = goliath, .status = .hidden, .on = true } });
    try beginBileTurn(&s, .assault, 0);
    try s.forceDice(faces);
    const paying: []const u16 = &.{ 0, 1, 3 };
    const use: engine.Command.UseAbility = .{
        .unit = defiler,
        .owner = .{ .unit = defiler },
        .ability = .plague,
        .targets = &.{.{ .point = point }},
        .payment = paying[0..bm],
    };
    const result = try s.command(0, .{ .use_ability = use });
    return .{
        .result = result,
        .damage = s.unitOf(goliath).damage,
        .hidden = s.unitOf(goliath).statuses.hidden,
    };
}

test "Plague: 2 dice and one for each Model, the Unit loses HIDDEN; 1 BM passes on 5+" {
    const one = try plagued(at(1500, 1000), 1, &.{ 5, 4, 3 });
    try expect(one.result == .accepted);
    try expect(!one.hidden);
    try expectEqual(1, one.damage);
}

test "Plague: 2 BM passes on 4+, 3 BM on 3+" {
    const two = try plagued(at(1500, 1000), 2, &.{ 5, 4, 3 });
    try expectEqual(2, two.damage);
    const three = try plagued(at(1500, 1000), 3, &.{ 5, 4, 3 });
    try expectEqual(3, three.damage);
}

test "Plague: the template must lie wholly within 10 inches, and 1 to 3 BM pay it" {
    const far = try plagued(at(2000, 1000), 1, &.{ 6, 6, 6 });
    try expect(far.result == .rejected);
    try expectEqual(0, far.damage);
    const unpaid = try plagued(at(1500, 1000), 0, &.{ 6, 6, 6 });
    try expect(unpaid.result == .rejected);
}
