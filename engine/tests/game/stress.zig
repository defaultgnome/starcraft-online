//! Game tests: the stress cards, end to end.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
/// Both 8" of Admiral of the Infested, in 1/100 inch.
const admiral_distance_hundredths = 800;
/// The Siege Tank's weapon slot.
const shock_cannon = 1;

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

fn admiralCheck(reader: *const engine.Reader, use: engine.abilities.Use) ?engine.Rejection {
    const stukov = use.acting_unit.?;
    if (use.targets.len == 0 or use.targets.len > 2) return .target_illegal;
    for (use.targets) |target| {
        if (target != .unit) return .target_illegal;
    }
    const enemy = use.targets[0].unit;
    if (!reader.isEnemy(stukov, enemy)) return .target_illegal;
    if (!reader.hasStatus(enemy, .infestation)) return .target_illegal;
    if (!reader.unitWithin(stukov, enemy, admiral_distance_hundredths)) return .target_out_of_range;
    if (!reader.unitVisible(stukov, enemy)) return .target_not_visible;
    if (use.targets.len == 1) return null;
    const friend = use.targets[1].unit;
    if (reader.isEnemy(stukov, friend) or reader.isUnique(friend)) return .target_illegal;
    if (!reader.unitWithin(enemy, friend, admiral_distance_hundredths)) return .target_out_of_range;
    if (!reader.unitVisible(stukov, friend)) return .target_not_visible;
    return null;
}

fn admiralResolve(ctx: *engine.Ctx, use: engine.abilities.Use) engine.Ctx.Error!void {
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
    fn init(map: engine.Battlefield) !Admiral {
        var s = GameScenario.init(map);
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
        try s.decide(.{ .activation = .{ .player = 0 } });
        try accept(&s, 0, .{ .hold = .{ .unit = friend } });
        try accept(&s, 1, .{ .hold = .{ .unit = bystander } });
        try s.apply(.{ .unit_activated = .{ .unit = stukov } });
        try s.decide(.{ .unit_turn = .{ .player = 0, .unit = stukov, .stage = .before_action } });
        var admiral: Admiral = .{
            .s = s,
            .stukov = stukov,
            .friend = friend,
            .unique = unique,
            .far = far,
            .infested = infested,
            .bystander = bystander,
        };
        try admiral.infest(infested);
        return admiral;
    }

    fn infest(admiral: *Admiral, unit: engine.UnitId) !void {
        try admiral.s.apply(.{ .status_changed = .{
            .unit = unit,
            .status = .infestation,
            .on = true,
        } });
    }

    fn use(admiral: *Admiral, targets: []const engine.Target) !?engine.Rejection {
        const arena = admiral.s.arena.allocator();
        var exec = engine.Exec.init(arena, &admiral.s.state);
        exec.state.lookup = &withAdmiral;
        return engine.use.handleUse(&exec, .{
            .unit = admiral.stukov,
            .owner = .{ .unit = admiral.stukov },
            .ability = .coordinated_strike,
            .targets = targets,
            .payment = &.{},
        });
    }
};

test "R-054 Admiral of the Infested checks every pick before anything changes" {
    var admiral = try Admiral.init(open_ground);
    defer admiral.s.deinit();
    const infested: engine.Target = .{ .unit = admiral.infested };
    const cases = [_]struct { targets: []const engine.Target, why: engine.Rejection }{
        .{ .targets = &.{.{ .unit = admiral.bystander }}, .why = .target_illegal },
        .{ .targets = &.{ infested, .{ .unit = admiral.unique } }, .why = .target_illegal },
        .{ .targets = &.{ infested, .{ .unit = admiral.far } }, .why = .target_out_of_range },
        // An enemy as the second pick.
        .{ .targets = &.{ infested, infested }, .why = .target_illegal },
        // An infested enemy more than 8" from Stukov.
        .{ .targets = &.{.{ .unit = admiral.bystander }}, .why = .target_out_of_range },
    };
    for (cases, 0..) |case, index| {
        if (index == cases.len - 1) try admiral.infest(admiral.bystander);
        try expectEqual(case.why, try admiral.use(case.targets));
    }
    const enemy = admiral.s.state.public.findUnit(admiral.infested).?;
    try expect(enemy.statuses.infestation);
    try expectEqual(null, enemy.activated_in);
}

test "R-056 Admiral of the Infested needs Stukov, not the enemy, to see the friend" {
    // Between Stukov and the friend; the enemy sees the friend past its end.
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = &.{
        at(700, 1140), at(1150, 1140), at(1150, 1180), at(700, 1180),
    } }};
    var admiral = try Admiral.init(map);
    defer admiral.s.deinit();
    const reader = admiral.s.reader();
    try expect(reader.unitVisible(admiral.infested, admiral.friend));
    const targets = [_]engine.Target{ .{ .unit = admiral.infested }, .{ .unit = admiral.friend } };
    try expectEqual(.target_not_visible, try admiral.use(&targets));
}

test "Admiral of the Infested needs Stukov to see the enemy" {
    var map = open_ground;
    map.terrain = &.{.{ .kind = .wall, .size = 3, .footprint = &.{
        at(1280, 600), at(1320, 600), at(1320, 1400), at(1280, 1400),
    } }};
    var admiral = try Admiral.init(map);
    defer admiral.s.deinit();
    const targets = [_]engine.Target{.{ .unit = admiral.infested }};
    try expectEqual(.target_not_visible, try admiral.use(&targets));
}

test "R-055 Admiral of the Infested spends an enemy's Activation and gives a friend another" {
    var admiral = try Admiral.init(open_ground);
    defer admiral.s.deinit();
    const targets = [_]engine.Target{ .{ .unit = admiral.infested }, .{ .unit = admiral.friend } };
    try expectEqual(null, try admiral.use(&targets));
    try expect(!admiral.s.state.public.findUnit(admiral.infested).?.statuses.infestation);
    try accept(&admiral.s, 0, .{ .hold = .{ .unit = admiral.stukov } });

    const spent = try admiral.s.command(1, .{ .hold = .{ .unit = admiral.infested } });
    try expectEqual(.already_activated, spent.rejected);
    try accept(&admiral.s, 1, .pass);
    try accept(&admiral.s, 0, .{ .hold = .{ .unit = admiral.friend } });
    try expectEqual(.movement, admiral.s.state.public.findUnit(admiral.friend).?.activated_in.?);
}

// Coordinated Strike.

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

    fn mark(strike: *Strike, tank: engine.UnitId) !void {
        try accept(&strike.s, 0, .{ .use_ability = .{
            .unit = tank,
            .owner = .{ .unit = tank },
            .ability = .coordinated_strike,
            .targets = &.{.{ .unit = strike.spotters }},
            .payment = &.{},
        } });
    }

    /// Everyone left passes the Movement Phase; stops at player 0's turn of the Assault Phase.
    fn toAssault(strike: *Strike) !void {
        try accept(&strike.s, 0, .pass);
        for (0..4) |_| {
            const top = strike.s.state.public.decisionTop().?;
            if (top == .activation and top.activation.player == 0) break;
            if (top == .activation) {
                try accept(&strike.s, 1, .pass);
            } else try accept(&strike.s, top.player(), .timeout);
        }
        try expectEqual(.assault, strike.s.state.public.phase);
    }

    fn fire(strike: *Strike, tank: engine.UnitId) !engine.StepResult {
        return strike.s.command(0, .{ .ranged_attack = .{
            .unit = tank,
            .weapon = shock_cannon,
            .target = strike.target,
            .spotter = .{ .unit = strike.spotters, .model = 0 },
        } });
    }
};

test "Coordinated Strike: the mark lasts into the Assault Phase and aims the Shock Cannon" {
    var strike = try Strike.init();
    defer strike.s.deinit();
    try strike.mark(strike.tank);
    try accept(&strike.s, 0, .{ .hold = .{ .unit = strike.tank } });
    try accept(&strike.s, 1, .pass);
    try strike.toAssault();

    const reader = strike.s.reader();
    const spotter: engine.Event.ModelRef = .{ .unit = strike.spotters, .model = 0 };
    const aimed = try engine.targeting.checkTarget(
        &reader,
        strike.tank,
        shock_cannon,
        strike.target,
        spotter,
    );
    try expectEqual(null, aimed);
    // The Shock Cannon is a template weapon, which M2 does not resolve.
    try expectEqual(.template_not_supported, (try strike.fire(strike.tank)).rejected);
    // The other tank made no mark.
    try expectEqual(.target_illegal, (try strike.fire(strike.second)).rejected);
}

test "Coordinated Strike: a second tank's mark on the same Unit replaces the first (FAQ)" {
    var strike = try Strike.init();
    defer strike.s.deinit();
    try strike.mark(strike.tank);
    try accept(&strike.s, 0, .{ .hold = .{ .unit = strike.tank } });
    try accept(&strike.s, 1, .pass);
    try strike.mark(strike.second);
    try accept(&strike.s, 0, .{ .hold = .{ .unit = strike.second } });
    try strike.toAssault();

    try expectEqual(.target_illegal, (try strike.fire(strike.tank)).rejected);
    try expectEqual(.template_not_supported, (try strike.fire(strike.second)).rejected);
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
    fn chargeIntoShells(worked: *Worked, face: engine.Event.DieFace) !void {
        try worked.s.forceDice(&.{face});
        try accept(&worked.s, 0, .{ .declare_charge = .{
            .unit = worked.roaches,
            .targets = &.{worked.marauders},
        } });
        try accept(&worked.s, 1, .{ .react = .{
            .unit = worked.marauders,
            .ability = .concussive_shells,
            .payment = &.{0},
        } });
    }

    fn leader(worked: *const Worked) Point {
        return worked.s.state.public.findUnit(worked.roaches).?.models[0].position;
    }
};

test "R-049 W1 slowed by Concussive Shells, a 6 makes the 7 inch Charge and a fight follows" {
    var worked = try Worked.init();
    defer worked.s.deinit();
    try worked.chargeIntoShells(6);
    // Speed 4, less 2, and the 6.
    try expectEqual(800, worked.s.state.public.decisionTop().?.charge_move.distance);
    const to = at(Worked.start.x + 700, Worked.start.y);
    try accept(&worked.s, 0, .{ .charge_move = .{ .to = to } });
    try expect(worked.s.reader().engaged(worked.roaches));
    try expectEqual(0, worked.s.state.resolving.len);

    // Timeouts and Passes carry the game through the Combat Phase into the next Round.
    var fought = false;
    var slowed_in_combat = false;
    for (0..64) |_| {
        if (worked.s.state.public.round == 2 or worked.s.state.public.stage == .ended) break;
        if (worked.s.state.public.phase == .combat and !slowed_in_combat) {
            const reader = worked.s.reader();
            try expect(reader.findEffect(worked.roaches, .concussive_shells) != null);
            slowed_in_combat = true;
        }
        const top = worked.s.state.public.decisionTop().?;
        const idle = top == .activation and worked.s.state.public.phase != .combat;
        const result = try worked.s.command(top.player(), if (idle) .pass else .timeout);
        for (result.accepted) |event| {
            if (event == .attack_declared) fought = true;
        }
    }
    try expect(slowed_in_combat);
    try expect(fought);
    try expectEqual(2, worked.s.state.public.round);
    // The debuff ended with the Round.
    try expectEqual(0, worked.s.state.public.findUnit(worked.roaches).?.effects.len);
}

test "W1 slowed by Concussive Shells, a 4 fails the Charge and the Roaches stay" {
    var worked = try Worked.init();
    defer worked.s.deinit();
    try worked.chargeIntoShells(4);
    try expectEqual(Worked.start, worked.leader());
    try expectEqual(.assault, worked.s.state.public.findUnit(worked.roaches).?.activated_in.?);
    try expectEqual(1, worked.s.state.public.decisionTop().?.activation.player);
    try expectEqual(0, worked.s.state.resolving.len);
}
