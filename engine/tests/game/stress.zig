//! Game tests: the stress cards, end to end.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    upgrades: []const data.UpgradeId,
    position: Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, 1, upgrades);
    try s.place(id, &.{position});
    return id;
}

fn accept(s: *GameScenario, player: engine.PlayerId, sent: engine.Command) !void {
    const result = try s.command(player, sent);
    if (result == .rejected) {
        std.debug.print("{t} refused: {t}\n", .{ sent, result.rejected });
        return error.CommandRefused;
    }
}

// Admiral of the Infested. Stukov has no data (D1), so its code is a test's own, standing in
// for the id of a Siege Tank upgrade. The `infested` Combat Tag does not exist either: the
// friendly pick is only required not to be Unique.

const admiral_distance = 800;

fn admiralCheck(reader: *const engine.Reader, use: engine.abilities.Use) ?engine.Rejection {
    const stukov = use.acting_unit.?;
    if (use.targets.len == 0 or use.targets.len > 2) return .target_illegal;
    for (use.targets) |target| {
        if (target != .unit) return .target_illegal;
    }
    const enemy = use.targets[0].unit;
    if (!reader.isEnemy(stukov, enemy)) return .target_illegal;
    if (!reader.hasStatus(enemy, .infestation)) return .target_illegal;
    if (!reader.unitWithin(stukov, enemy, admiral_distance)) return .target_out_of_range;
    if (!reader.unitVisible(stukov, enemy)) return .target_not_visible;
    if (use.targets.len == 1) return null;
    const friend = use.targets[1].unit;
    if (reader.isEnemy(stukov, friend) or reader.isUnique(friend)) return .target_illegal;
    if (!reader.unitWithin(enemy, friend, admiral_distance)) return .target_out_of_range;
    if (!reader.unitVisible(stukov, friend)) return .target_not_visible;
    return null;
}

fn admiralResolve(ctx: *engine.Ctx, use: engine.abilities.Use) engine.Exec.Error!void {
    try ctx.markActivated(use.targets[0].unit);
    try ctx.removeStatus(use.targets[0].unit, .infestation);
    if (use.targets.len == 2) try ctx.clearActivation(use.targets[1].unit);
}

fn withAdmiral(id: data.AbilityId) engine.abilities.Ability {
    if (id != .coordinated_strike) return engine.abilities.ability(id);
    return .{ .kind = .active, .check = admiralCheck, .resolve = admiralResolve };
}

const Admiral = struct {
    s: GameScenario,
    stukov: engine.UnitId,
    friend: engine.UnitId,
    unique: engine.UnitId,
    far: engine.UnitId,
    infested: engine.UnitId,
    bystander: engine.UnitId,

    /// The friend has had its Activation and so has one enemy; Stukov's player is up.
    fn init() !Admiral {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const stukov = try put(&s, 0, .siege_tank, &.{.coordinated_strike}, at(1000, 1000));
        const friend = try put(&s, 0, .marine, &.{}, at(1000, 1300));
        const unique = try put(&s, 0, .jim_raynor, &.{}, at(1300, 1300));
        // 7" from Stukov's side, more than 8" from the enemy.
        const far = try put(&s, 0, .marine, &.{}, at(300, 1000));
        const infested = try put(&s, 1, .marauder, &.{}, at(1600, 1000));
        const bystander = try put(&s, 1, .marauder, &.{}, at(3500, 2500));
        // Not yet Activated, so that its player still has a turn after the ability.
        _ = try put(&s, 1, .marauder, &.{}, at(3500, 500));
        try s.apply(.{ .status_changed = .{
            .unit = infested,
            .status = .infestation,
            .on = true,
        } });
        try s.decide(.{ .activation = .{ .player = 0 } });
        try accept(&s, 0, .{ .hold = .{ .unit = friend } });
        try accept(&s, 1, .{ .hold = .{ .unit = bystander } });
        try s.apply(.{ .unit_activated = .{ .unit = stukov } });
        try s.decide(.{ .unit_turn = .{ .player = 0, .unit = stukov, .stage = .before_action } });
        return .{
            .s = s,
            .stukov = stukov,
            .friend = friend,
            .unique = unique,
            .far = far,
            .infested = infested,
            .bystander = bystander,
        };
    }

    fn use(a: *Admiral, targets: []const engine.Target) !?engine.Rejection {
        var exec: engine.Exec = .{ .arena = a.s.arena.allocator(), .state = &a.s.state };
        return engine.use.useWith(withAdmiral, &exec, .{
            .unit = a.stukov,
            .owner = .{ .unit = a.stukov },
            .ability = .coordinated_strike,
            .targets = targets,
            .payment = &.{},
        });
    }
};

test "R-054 Admiral of the Infested checks every pick before anything changes" {
    var a = try Admiral.init();
    defer a.s.deinit();
    const infested: engine.Target = .{ .unit = a.infested };
    const cases = [_]struct { targets: []const engine.Target, why: engine.Rejection }{
        .{ .targets = &.{.{ .unit = a.bystander }}, .why = .target_illegal },
        .{ .targets = &.{ infested, .{ .unit = a.unique } }, .why = .target_illegal },
        .{ .targets = &.{ infested, .{ .unit = a.far } }, .why = .target_out_of_range },
    };
    for (cases) |case| {
        try expectEqual(case.why, try a.use(case.targets));
    }
    const enemy = a.s.state.public.findUnit(a.infested).?;
    try expect(enemy.statuses.infestation);
    try expectEqual(null, enemy.activated_in);
}

test "R-055 Admiral of the Infested spends an enemy's Activation and gives a friend another" {
    var a = try Admiral.init();
    defer a.s.deinit();
    const targets = [_]engine.Target{ .{ .unit = a.infested }, .{ .unit = a.friend } };
    try expectEqual(null, try a.use(&targets));
    try expect(!a.s.state.public.findUnit(a.infested).?.statuses.infestation);
    try accept(&a.s, 0, .{ .hold = .{ .unit = a.stukov } });

    const spent = try a.s.command(1, .{ .hold = .{ .unit = a.infested } });
    try expectEqual(.already_activated, spent.rejected);
    try accept(&a.s, 1, .pass);
    try accept(&a.s, 0, .{ .hold = .{ .unit = a.friend } });
    try expectEqual(.movement, a.s.state.public.findUnit(a.friend).?.activated_in.?);
}

// Coordinated Strike.

const shock_cannon = 1;

const Strike = struct {
    s: GameScenario,
    tank: engine.UnitId,
    second: engine.UnitId,
    spotters: engine.UnitId,
    target: engine.UnitId,

    /// Two Siege Tanks in SIEGE MODE far from a target that Marines stand 7" from.
    fn init() !Strike {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const upgrades: []const data.UpgradeId = &.{.coordinated_strike};
        const tank = try put(&s, 0, .siege_tank, upgrades, at(300, 1000));
        const second = try put(&s, 0, .siege_tank, upgrades, at(300, 2000));
        const spotters = try put(&s, 0, .marine, &.{}, at(2600, 1000));
        const target = try put(&s, 1, .marauder, &.{}, at(3300, 1000));
        for ([_]engine.UnitId{ tank, second }) |unit| {
            const sieged: engine.Event = .{
                .status_changed = .{ .unit = unit, .status = .siege_mode, .on = true },
            };
            try s.apply(sieged);
        }
        try s.decide(.{ .activation = .{ .player = 0 } });
        return .{ .s = s, .tank = tank, .second = second, .spotters = spotters, .target = target };
    }

    fn mark(k: *Strike, tank: engine.UnitId) !void {
        try accept(&k.s, 0, .{ .use_ability = .{
            .unit = tank,
            .owner = .{ .unit = tank },
            .ability = .coordinated_strike,
            .targets = &.{.{ .unit = k.spotters }},
            .payment = &.{},
        } });
    }

    /// Everyone left passes the Movement Phase; stops at player 0's turn of the Assault Phase.
    fn toAssault(k: *Strike) !void {
        try accept(&k.s, 0, .pass);
        for (0..4) |_| {
            const top = k.s.state.public.decisionTop().?;
            if (top == .activation and top.activation.player == 0) break;
            if (top == .activation) {
                try accept(&k.s, 1, .pass);
            } else try accept(&k.s, top.player(), .timeout);
        }
        try expectEqual(.assault, k.s.state.public.phase);
    }

    fn fire(k: *Strike, tank: engine.UnitId) !engine.StepResult {
        return k.s.command(0, .{ .ranged_attack = .{
            .unit = tank,
            .weapon = shock_cannon,
            .target = k.target,
            .spotter = .{ .unit = k.spotters, .model = 0 },
        } });
    }
};

test "Coordinated Strike: the mark lasts into the Assault Phase and aims the Shock Cannon" {
    var k = try Strike.init();
    defer k.s.deinit();
    try k.mark(k.tank);
    try accept(&k.s, 0, .{ .hold = .{ .unit = k.tank } });
    try accept(&k.s, 1, .pass);
    try k.toAssault();

    const reader = k.s.reader();
    const spotter: engine.Event.ModelRef = .{ .unit = k.spotters, .model = 0 };
    const aimed = try engine.targeting.checkTarget(
        &reader,
        k.tank,
        shock_cannon,
        k.target,
        spotter,
    );
    try expectEqual(null, aimed);
    // The Shock Cannon is a template weapon, which M2 does not resolve.
    try expectEqual(.template_not_supported, (try k.fire(k.tank)).rejected);
    // The other tank made no mark.
    try expectEqual(.target_illegal, (try k.fire(k.second)).rejected);
}

test "Coordinated Strike: a second tank's mark on the same Unit replaces the first (FAQ)" {
    var k = try Strike.init();
    defer k.s.deinit();
    try k.mark(k.tank);
    try accept(&k.s, 0, .{ .hold = .{ .unit = k.tank } });
    try accept(&k.s, 1, .pass);
    try k.mark(k.second);
    try accept(&k.s, 0, .{ .hold = .{ .unit = k.second } });
    try k.toAssault();

    try expectEqual(.target_illegal, (try k.fire(k.tank)).rejected);
    try expectEqual(.template_not_supported, (try k.fire(k.second)).rejected);
}

// W1: the worked example of rules p11, a Charge into Concussive Shells.

const Worked = struct {
    s: GameScenario,
    roaches: engine.UnitId,
    marauders: engine.UnitId,

    /// Roaches (Speed 4) need 7" of travel to Engage the Marauders.
    const start: Point = .{ .x = 1000, .y = 1000 };

    fn init() !Worked {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        try s.phase(1, .assault);
        const roaches = try s.unit(0, .roach, 2, &.{});
        const marauders = try s.unit(1, .marauder, 1, &.{});
        try s.place(roaches, &.{ start, at(start.x - 140, start.y) });
        // Both Base radii and 8" between the Bases, of which 1" is Engagement Range.
        const radius = s.state.public.findUnit(roaches).?.models[0].base.circle.radius +
            s.state.public.findUnit(marauders).?.models[0].base.circle.radius;
        try s.place(marauders, &.{at(start.x + radius + 800, start.y)});
        s.state.public.players[1].cards = &.{.{ .card = .{ .faction = .terran_armed_forces } }};
        try s.decide(.{ .activation = .{ .player = 0 } });
        return .{ .s = s, .roaches = roaches, .marauders = marauders };
    }

    /// Both players' commands: the declared Charge, then the Reaction.
    fn chargeIntoShells(w: *Worked, face: engine.Event.DieFace) !void {
        try w.s.forceDice(&.{face});
        try accept(&w.s, 0, .{ .declare_charge = .{
            .unit = w.roaches,
            .targets = &.{w.marauders},
        } });
        try accept(&w.s, 1, .{ .react = .{
            .unit = w.marauders,
            .ability = .concussive_shells,
            .payment = &.{0},
        } });
    }

    fn leader(w: *const Worked) Point {
        return w.s.state.public.findUnit(w.roaches).?.models[0].position;
    }
};

test "W1 slowed by Concussive Shells, a 6 still makes the 7 inch Charge and the fight follows" {
    var w = try Worked.init();
    defer w.s.deinit();
    try w.chargeIntoShells(6);
    // Speed 4, less 2, and the 6.
    try expectEqual(800, w.s.state.public.decisionTop().?.charge_move.distance);
    try accept(&w.s, 0, .{ .charge_move = .{ .to = at(Worked.start.x + 700, Worked.start.y) } });
    try expect(w.s.reader().engaged(w.roaches));
    try expectEqual(0, w.s.state.resolving.len);

    // Timeouts and Passes carry the game through the Combat Phase into the next Round.
    var fought = false;
    for (0..64) |_| {
        if (w.s.state.public.round == 2 or w.s.state.public.stage == .ended) break;
        const top = w.s.state.public.decisionTop().?;
        const idle = top == .activation and w.s.state.public.phase != .combat;
        const result = try w.s.command(top.player(), if (idle) .pass else .timeout);
        for (result.accepted) |event| {
            if (event == .attack_declared) fought = true;
        }
    }
    try expect(fought);
    try expectEqual(2, w.s.state.public.round);
    // The debuff ended with the Round.
    try expectEqual(0, w.s.state.public.findUnit(w.roaches).?.effects.len);
}

test "W1 slowed by Concussive Shells, a 4 fails the Charge and the Roaches stay" {
    var w = try Worked.init();
    defer w.s.deinit();
    try w.chargeIntoShells(4);
    try expectEqual(Worked.start, w.leader());
    try expectEqual(.assault, w.s.state.public.findUnit(w.roaches).?.activated_in.?);
    try expectEqual(1, w.s.state.public.decisionTop().?.activation.player);
    try expectEqual(0, w.s.state.resolving.len);
}
