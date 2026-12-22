//! Game tests: the abilities of `abilities/terran/tactical_cards.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const terran_support = @import("terran_support.zig");
const accept = terran_support.accept;
const accepted = terran_support.accepted;
const attackWith = terran_support.attackWith;
const begin = terran_support.begin;
const beginBoostTurn = terran_support.beginBoostTurn;
const beginHeroTurn = terran_support.beginHeroTurn;
const critical = terran_support.critical;
const damageOf = terran_support.damageOf;
const damaged = terran_support.damaged;
const exhausted = terran_support.exhausted;
const fromLeft = terran_support.fromLeft;
const keyword = terran_support.keyword;
const movementTurn = terran_support.movementTurn;
const ones = terran_support.ones;
const open_ground = terran_support.open_ground;
const precision = terran_support.precision;
const radius = terran_support.radius;
const refusal = terran_support.refusal;
const rolled = terran_support.rolled;
const seat = terran_support.seat;
const sixes = terran_support.sixes;
const stats = terran_support.stats;
const table = terran_support.table;
const windowOpen = terran_support.windowOpen;

const academy: engine.CardState = .{ .card = .{ .tactical = .academy } };
const orbital: engine.CardState = .{ .card = .{ .tactical = .orbital_command } };
const depot: engine.CardState = .{ .card = .{ .tactical = .supply_depot } };
const token_radius = 50;
const proxy: engine.CardState = .{ .card = .{ .tactical = .barracks_proxy } };
const dropship: engine.CardState = .{ .card = .{ .tactical = .dropship } };

/// The Damage Pool after the Armour Roll.
fn failedSaves(events: []const engine.Event) ?u8 {
    for (events) |event| {
        if (event == .attack_pools and event.attack_pools.stage == .armour) {
            return event.attack_pools.damage;
        }
    }
    return null;
}

/// Four Marines fire on `profile`, whose owner holds `card` and has Marines out of the way.
const Volley = struct {
    s: GameScenario,
    marines: engine.UnitId,
    target: engine.UnitId,
    bystanders: engine.UnitId,

    fn init(profile: data.UnitProfileId, card: data.TacticalCardId) !Volley {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        const marines = try s.put(0, .marine, .{ .at = &.{
            at(1000, 1000), at(1000, 1150), at(1000, 1300), at(1000, 1450),
        } });
        const target = try s.put(1, profile, .{ .at = &.{at(1800, 1200)} });
        const bystanders = try s.put(1, .marine, .{ .at = &.{at(3000, 2500)} });
        // The scenario outlives this frame, and `card` is not comptime-known.
        const held: engine.CardState = .{ .card = .{ .tactical = card } };
        try s.deal(1, &.{held});
        try s.activation(.assault, 0);
        return .{ .s = s, .marines = marines, .target = target, .bystanders = bystanders };
    }

    /// Every die hits.
    fn fire(v: *Volley) !void {
        try v.s.forceDice(&sixes);
        _ = try accepted(&v.s, 0, .{ .ranged_attack = .{
            .unit = v.marines,
            .weapon = 0,
            .target = v.target,
        } });
    }

    /// Answers the `armour_roll` window; every save fails.
    fn answer(v: *Volley, sent: engine.Command) ![]const engine.Event {
        try v.s.forceDice(&ones);
        return accepted(&v.s, 1, sent);
    }

    fn react(v: *const Volley, ability: data.AbilityId) engine.Command {
        return .{ .react = .{ .unit = v.target, .ability = ability } };
    }
};

fn savedByTough(profile: data.UnitProfileId, card: data.TacticalCardId, id: data.AbilityId) !u8 {
    var plain = try Volley.init(profile, card);
    defer plain.s.deinit();
    try plain.fire();
    const without = failedSaves(try plain.answer(.decline_reaction)).?;
    var used = try Volley.init(profile, card);
    defer used.s.deinit();
    try used.fire();
    try expect(windowOpen(&used.s));
    const with = failedSaves(try used.answer(used.react(id))).?;
    return without - with;
}

fn listed(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !bool {
    return try optionOf(s, unit, ability) != null;
}

fn optionOf(
    s: *GameScenario,
    unit: engine.UnitId,
    ability: data.AbilityId,
) !?engine.query.AbilityOption {
    const usable = try engine.query.usableAbilities(s.arena.allocator(), s.view(), unit);
    for (usable) |option| {
        if (option.ability == ability) return option;
    }
    return null;
}

fn comsat(unit: engine.UnitId, edge: *const [1]engine.Target) GameScenario.Use {
    return .{ .unit = unit, .ability = .comsat_station, .owner = .{ .card = 0 }, .targets = edge };
}

fn dustOff(unit: engine.UnitId, point: *const [1]engine.Target) GameScenario.Use {
    return .{
        .unit = unit,
        .ability = .ready_for_dust_off,
        .owner = .{ .card = 0 },
        .targets = point,
    };
}

/// Both players Pass out of the Phases until the End of the Round asks for input.
fn passToRoundEnd(s: *GameScenario) !void {
    for (0..16) |_| {
        const top = s.view().decisionTop().?;
        if (top == .ability_input) return;
        const command: engine.Command = switch (top) {
            .activation => .pass,
            .unit_turn => .end_activation,
            else => .timeout,
        };
        try expect((try s.command(top.player(), command)) == .accepted);
    }
    return error.TestUnexpectedResult;
}

/// Player 0 sets the Dropship's indicator at (1500, 1500) and passes to the End of the Round.
fn awaitDustOff(s: *GameScenario) !void {
    try setIndicator(s);
    try passToRoundEnd(s);
}

/// Player 0 sets the Dropship's indicator at (1500, 1500) and ends its Activation.
fn setIndicator(s: *GameScenario) !void {
    try begin(s, 0);
    try s.deal(0, &.{dropship});
    const holder = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2500)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = holder, .stage = .before_action } });
    const point: [1]engine.Target = .{.{ .point = at(1500, 1500) }};
    try expect(try s.use(dustOff(holder, &point)) == .accepted);
    try expect(try s.command(0, .{ .hold = .{ .unit = holder } }) == .accepted);
}

fn moveAbility(
    unit: engine.UnitId,
    card: engine.CardIndex,
    to: ?Point,
) engine.Command {
    return .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = card },
        .ability = .go_go_go,
        .targets = &.{},
        .payment = &.{},
        .path = if (to) |end| .{ .to = end } else null,
    } };
}

fn listsGoGoGo(s: *GameScenario, unit: engine.UnitId) !bool {
    const view = s.view();
    for (try engine.query.usableAbilities(s.arena.allocator(), view, unit)) |option| {
        if (option.ability == .go_go_go) return true;
    }
    return false;
}

test "Infantry Weapons: the first Ranged Weapon used gains CRITICAL HIT (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    try beginBoostTurn(&s, marine, .assault, .engineering_bay);
    try expect(try s.use(.{
        .unit = marine,
        .ability = .infantry_weapons,
        .owner = .{ .card = 1 },
    }) == .accepted);
    try expect(critical(try stats(&s, marine, .c_14_rifle, enemy)));
    try expect(!critical(try stats(&s, marine, .strike, enemy)));
    try attackWith(&s, marine, .c_14_rifle, enemy);
    try expect(!critical(try stats(&s, marine, .c_14_rifle, enemy)));
}

test "Infantry Weapons needs a Biological Unit, Vehicle Weapons a Mechanical one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 1000)} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1600)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    try beginBoostTurn(&s, goliath, .assault, .engineering_bay);
    try expectEqual(.target_illegal, (try s.use(.{
        .unit = goliath,
        .ability = .infantry_weapons,
        .owner = .{ .card = 1 },
    })).rejected);
    try beginBoostTurn(&s, marine, .assault, .armory);
    try expectEqual(.target_illegal, (try s.use(.{
        .unit = marine,
        .ability = .vehicle_weapons,
        .owner = .{ .card = 1 },
    })).rejected);
    try beginBoostTurn(&s, goliath, .assault, .armory);
    try expect(try s.use(.{
        .unit = goliath,
        .ability = .vehicle_weapons,
        .owner = .{ .card = 1 },
    }) == .accepted);
    try expect(critical(try stats(&s, goliath, .autocannon, enemy)));
}

test "Let's Have a Blast: the first Ranged Weapon used gains ANTI-EVADE (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1700, 1000)} });
    try beginBoostTurn(&s, marine, .assault, .barracks_tech_lab);
    try expect(try s.use(.{
        .unit = marine,
        .ability = .lets_have_a_blast,
        .owner = .{ .card = 1 },
    }) == .accepted);
    const rifle = try stats(&s, marine, .c_14_rifle, enemy);
    try expectEqual(1, keyword(rifle, .anti_evade).?.anti_evade);
    try expectEqual(null, keyword(try stats(&s, marine, .strike, enemy), .anti_evade));
}

test "Pound 'Em Flat: PRECISION (2) only for a Stationary Mechanical Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1700, 1000)} });
    try beginBoostTurn(&s, goliath, .assault, .factory_tech_lab);
    try expectEqual(.not_eligible_now, (try s.use(.{
        .unit = goliath,
        .ability = .pound_em_flat,
        .owner = .{ .card = 1 },
    })).rejected);
    try s.apply(.{ .status_changed = .{ .unit = goliath, .status = .stationary, .on = true } });
    try expect(try s.use(.{
        .unit = goliath,
        .ability = .pound_em_flat,
        .owner = .{ .card = 1 },
    }) == .accepted);
    try expectEqual(2, precision(try stats(&s, goliath, .autocannon, enemy)));
}

test "Additional Supply Depots: +1 Supply for Mission Markers and objectives" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    try s.deal(0, &.{depot});
    try beginHeroTurn(&s, marine, .movement);
    const before = engine.rules.supply.objectiveSupply(&s.reader(), marine, 0);
    try accept(&s, .{ .unit = marine, .ability = .additional_supply_depots, .owner = .{
        .card = 0,
    } });
    try expectEqual(before + 1, engine.rules.supply.objectiveSupply(&s.reader(), marine, 0));
}

test "Scanner Sweep: enemies Within 6\" of the Faction Indicator lose HIDDEN" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.writtenAbilities();
    const marine = try s.put(0, .marine, .{ .at = &.{at(500, 500)} });
    const near = try s.put(1, .zergling, .{ .at = &.{at(2600, 1000)} });
    const far = try s.put(1, .zergling, .{ .at = &.{at(3400, 1000)} });
    for ([_]engine.UnitId{ near, far }) |id| {
        try s.apply(.{ .status_changed = .{ .unit = id, .status = .hidden, .on = true } });
    }
    try s.apply(.{ .token_added = .{
        .id = 0,
        .kind = .faction_indicator,
        .owner = 0,
        .from_unit = marine,
        .circle = .{ .centre = at(2000, 1000), .radius = 50 },
        .ability = .scanner_sweep,
    } });
    try beginHeroTurn(&s, marine, .movement);
    try expect(try s.command(0, .{ .hold = .{ .unit = marine } }) == .accepted);
    try expect(!s.unitOf(near).statuses.hidden);
    try expect(s.unitOf(far).statuses.hidden);
}

test "Advanced Training: a Support Unit's CP ability costs 1 less, the card stays Ready" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .zergling, .{ .at = &.{at(1800, 1000)} });
    try s.deal(0, &.{academy});
    try beginHeroTurn(&s, raven, .movement);
    var used = GameScenario.Use{ .unit = raven, .ability = .anti_armour_missile };
    used.targets = &.{.{ .unit = enemy }};
    used.discounts = &.{.{ .card = 0 }};
    try accept(&s, used);
    try expect(!exhausted(&s, 0));
}

test "Strap In!: an Unengaged Ground Unit returns to Reserves instead of an action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const raven = try s.put(0, .raven, .{ .at = &.{at(2000, 2000)} });
    try s.deal(0, &.{dropship});
    try beginHeroTurn(&s, raven, .movement);
    try expectEqual(
        engine.Rejection.target_illegal,
        try refusal(&s, .{ .unit = raven, .ability = .strap_in, .owner = .{
            .card = 0,
        } }),
    );
    s.clearPending();
    try beginHeroTurn(&s, marine, .movement);
    try accept(&s, .{ .unit = marine, .ability = .strap_in, .owner = .{
        .card = 0,
    } });
    try expect(!s.unitOf(marine).deployed);
    try expectEqual(.movement, s.unitOf(marine).activated_in.?);
    try expectEqual(.activation, std.meta.activeTag(s.view().decisionTop().?));
}

test "Infantry Armor: a Biological Unit gains TOUGH (1) for this roll" {
    try expectEqual(1, try savedByTough(.marauder, .engineering_bay, .infantry_armor));
}

test "Vehicle Plating: a Mechanical Unit gains TOUGH (1) for this roll" {
    try expectEqual(1, try savedByTough(.goliath, .armory, .vehicle_plating));
}

test "the plating cards are for their own Combat Tag" {
    var bio = try Volley.init(.marauder, .armory);
    defer bio.s.deinit();
    try bio.fire();
    try expect(!windowOpen(&bio.s));
    var tank = try Volley.init(.goliath, .engineering_bay);
    defer tank.s.deinit();
    try tank.fire();
    try expect(!windowOpen(&tank.s));
}

test "R-131 an armour card is used for the Unit making the roll, and no other" {
    var v = try Volley.init(.marauder, .engineering_bay);
    defer v.s.deinit();
    try v.fire();
    const other: engine.Command = .{ .react = .{
        .unit = v.bystanders,
        .ability = .infantry_armor,
    } };
    try expectEqual(.not_eligible_now, (try v.s.command(1, other)).rejected);
    _ = try v.answer(v.react(.infantry_armor));
    const target = v.s.unitOf(v.target);
    try expectEqual(data.AbilityId.infantry_armor, target.used_round[0]);
}

test "Crystalline Alloy: DODGE (2) takes two CRITICAL HIT dice back for this roll" {
    var v = try Volley.init(.goliath, .vanadium_plating);
    defer v.s.deinit();
    try v.s.apply(.{ .effect_added = .{ .unit = v.marines, .effect = .{
        .source = .infantry_weapons,
        .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .{ .critical_hit = 2 } } },
    } } });
    try v.fire();
    const events = try v.answer(v.react(.crystalline_alloy));
    // All 8 hits are saved against: none stayed past the Armour Pool.
    try expectEqual(8, rolled(events, .armour));
}

test "Armed and Ready: a Biological Unit from a side edge, no Model Within 10\" of an enemy" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    try s.deal(0, &.{proxy});
    // 10 inches from the Base's edge at (300, 1500).
    _ = try s.put(1, .marine, .{ .at = &.{at(300 + 1000 + 2 * radius, 1500)} });
    const goliath = try s.unit(0, .goliath, 1, &.{});
    const marine = try s.unit(0, .marine, 1, &.{});
    const card: engine.AbilityOwner = .{ .card = 0 };
    const mechanical = try s.command(0, fromLeft(goliath, at(200, 1500), card));
    try expectEqual(.target_illegal, mechanical.rejected);
    const near = try s.command(0, fromLeft(marine, at(300, 1500), card));
    try expectEqual(.deploy_refused, near.rejected);
    try expect(try s.command(0, fromLeft(marine, at(299, 1500), card)) == .accepted);
    try expect(s.unitOf(marine).onBattlefield());
    try expect(s.view().players[0].cards[0].exhausted);
}

test "Armed and Ready: not after another Friendly Biological Unit has Deployed this Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    try s.deal(0, &.{proxy});
    _ = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    const marine = try s.unit(0, .marine, 1, &.{});
    const result = try s.command(0, fromLeft(marine, at(300, 1500), .{ .card = 0 }));
    try expectEqual(.ability_used_up, result.rejected);
}

test "Armed and Ready is no ability to use on the battlefield" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 0);
    try s.deal(0, &.{proxy});
    const marine = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    try expect(!try listed(&s, marine, .armed_and_ready));
}

test "ComSat Station: the Enemy cannot Deploy from the selected edge" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 1);
    try s.deal(1, &.{orbital});
    try s.deal(0, &.{proxy});
    const watcher = try s.put(1, .marine, .{ .at = &.{at(3000, 2000)} });
    const marine = try s.unit(0, .marine, 1, &.{});
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = watcher, .stage = .before_action } });
    const offered = (try optionOf(&s, watcher, .comsat_station)).?;
    try expectEqual(.edge, offered.target_kind.?);
    try expect(!offered.takes_path);
    const entry: [1]engine.Target = .{.{ .edge = .{ .side = .top, .from = 0, .to = 900 } }};
    try expectEqual(.target_illegal, (try s.use(comsat(watcher, &entry))).rejected);
    const outside: [1]engine.Target = .{.{ .edge = .{ .side = .left, .from = 0, .to = 3700 } }};
    try expectEqual(.target_illegal, (try s.use(comsat(watcher, &outside))).rejected);
    const left: [1]engine.Target = .{.{ .edge = .{ .side = .left, .from = 0, .to = 3600 } }};
    try expect(try s.use(comsat(watcher, &left)) == .accepted);
    try s.decide(.{ .activation = .{ .player = 0 } });
    const denied = try s.command(0, fromLeft(marine, at(299, 1500), .{ .card = 0 }));
    try expectEqual(.deploy_refused, denied.rejected);
}

test "FAQ Ready for Dust-Off: the opponent moves onto it; it stays to the End of the Round" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const marine = try s.unit(0, .marine, 1, &.{});
    try setIndicator(&s);
    const blocker = try s.put(1, .marine, .{ .at = &.{at(1900, 1500)} });
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = blocker, .stage = .before_action } });
    const onto: engine.Command = .{ .move = .{ .unit = blocker, .to = at(1500, 1500) } };
    try expect(try s.command(1, onto) == .accepted);
    try passToRoundEnd(&s);
    try expectEqual(1, s.view().tokens.len);
    const wasted: engine.Command = .{ .ability_input = .{
        .targets = &.{.{ .unit = marine }},
        .path = .{ .to = at(1500 + token_radius + radius, 1500) },
    } };
    try expect(try s.command(0, wasted) == .rejected);
    const declined: engine.Command = .{ .ability_input = .{ .decline = true } };
    try expect(try s.command(0, declined) == .accepted);
    try expectEqual(2, s.view().round);
    try expectEqual(0, s.view().tokens.len);
    try expect(!s.unitOf(marine).onBattlefield());
}

test "Ready for Dust-Off: the indicator is set more than 10\" from every Enemy Model" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.sizeTokens(token_radius);
    try begin(&s, 0);
    try s.deal(0, &.{dropship});
    const holder = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1500)} });
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = holder, .stage = .before_action } });
    const edge = 3000 - radius - 1000 - token_radius;
    const near: [1]engine.Target = .{.{ .point = at(edge, 1500) }};
    try expectEqual(.end_illegal, (try s.use(dustOff(holder, &near))).rejected);
    const clear: [1]engine.Target = .{.{ .point = at(edge - 1, 1500) }};
    try expect(try s.use(dustOff(holder, &clear)) == .accepted);
    try expectEqual(.faction_indicator, s.view().tokens[0].kind);
}

test "Ready for Dust-Off: at the End of the Round a Ground Unit Deploys at the indicator" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const marine = try s.unit(0, .marine, 1, &.{});
    const raven = try s.unit(0, .raven, 1, &.{});
    try awaitDustOff(&s);
    const indicator = s.view().tokens[0].id;
    try expectEqual(indicator, s.view().decisionTop().?.ability_input.indicator.?);
    // A spot away from the indicator is drawn up to its Base.
    const arena = s.arena.allocator();
    const drawn = try engine.query.checkDeploy(arena, s.view(), marine, at(1900, 1500), .{
        .faction_indicator = .{ .token = indicator },
    }, null);
    try expect(drawn.placed and drawn.within);
    const contact_at = 1500 + token_radius + radius;
    try expect(drawn.to.x >= contact_at and drawn.to.x <= contact_at + 2 and drawn.to.y == 1500);
    // The Raven flies, but it is the ability's to refuse: the check only sets the Base down.
    const path: engine.LeaderPath = .{ .to = drawn.to };
    const flying: engine.Command = .{ .ability_input = .{
        .targets = &.{.{ .unit = raven }},
        .path = path,
    } };
    try expectEqual(.target_illegal, (try s.command(0, flying)).rejected);
    const aimless: engine.Command = .{ .ability_input = .{ .path = path } };
    try expectEqual(.target_illegal, (try s.command(0, aimless)).rejected);
    const nowhere: engine.Command = .{ .ability_input = .{ .targets = &.{.{ .unit = marine }} } };
    try expectEqual(.end_illegal, (try s.command(0, nowhere)).rejected);
    const answer: engine.Command = .{ .ability_input = .{
        .targets = &.{.{ .unit = marine }},
        .path = path,
    } };
    try expect(try s.command(0, answer) == .accepted);
    try expect(s.unitOf(marine).onBattlefield());
}

test "Ready for Dust-Off: the player may decline" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const marine = try s.unit(0, .marine, 1, &.{});
    try awaitDustOff(&s);
    const declined: engine.Command = .{ .ability_input = .{ .decline = true } };
    try expect(try s.command(0, declined) == .accepted);
    try expect(!s.unitOf(marine).onBattlefield());
}

test "Field Repair: the active Mechanical Unit resolves HEAL (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tank = try s.put(0, .siege_tank, .{ .at = &.{at(1000, 1000)} });
    const marauder = try s.put(0, .marauder, .{ .at = &.{at(1000, 2000)} });
    try damaged(&s, tank, 3);
    try damaged(&s, marauder, 3);
    try seat(&s, 0, .factory);
    try movementTurn(&s, 0);

    const biological = try s.use(.{
        .unit = marauder,
        .ability = .field_repair,
        .owner = .{ .card = 1 },
    });
    try expectEqual(.target_illegal, biological.rejected);
    try expect((try s.use(.{
        .unit = tank,
        .ability = .field_repair,
        .owner = .{ .card = 1 },
    })) == .accepted);
    try expectEqual(1, damageOf(&s, tank));
}

test "Go! Go! Go!: listed for a Biological Unit only" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 2000)} });
    try seat(&s, 0, .barracks);
    try movementTurn(&s, 0);
    try expect(try listsGoGoGo(&s, marines));
    try expect(!try listsGoGoGo(&s, raven));
}

test "Go! Go! Go!: the active Biological Unit performs a 2 inch Move action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 2000)} });
    _ = try s.put(1, .marauder, .{ .at = &.{at(3000, 1000)} });
    try seat(&s, 0, .barracks);
    try movementTurn(&s, 0);

    const machine = try s.command(0, moveAbility(raven, 1, at(1100, 2000)));
    try expectEqual(.target_illegal, machine.rejected);
    const nowhere = try s.command(0, moveAbility(marines, 1, null));
    try expectEqual(.end_illegal, nowhere.rejected);
    const far = try s.command(0, moveAbility(marines, 1, at(1201, 1000)));
    try expectEqual(.path_too_long, far.rejected);
    try expect(!s.view().players[0].cards[1].exhausted);

    const moved = try s.command(0, moveAbility(marines, 1, at(1200, 1000)));
    try expect(moved == .accepted);
    try expectEqual(at(1200, 1000), s.unitOf(marines).models[0].position);
    try expectEqual(null, s.unitOf(marines).activated_in);
}

fn cellAt(shading: engine.query.Shading, x: i32, y: i32) u8 {
    const step: i32 = @intCast(shading.step);
    const column: usize = @intCast(@divExact(x - shading.first.x, step));
    const row: usize = @intCast(@divExact(y - shading.first.y, step));
    return shading.cells[row * shading.columns + column];
}

test "Ready for Dust-Off: the points it may be aimed at are shaded" {
    var s = GameScenario.init(table);
    defer s.deinit();
    s.sizeTokens(token_radius);
    try begin(&s, 0);
    try s.deal(0, &.{dropship});
    const holder = try s.put(0, .marine, .{ .at = &.{at(900, 300)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2500)} });
    const shading = try engine.query.pointTargets(s.arena.allocator(), s.view(), .{
        .unit = holder,
        .owner = .{ .card = 0 },
        .ability = .ready_for_dust_off,
    });
    try expectEqual('#', cellAt(shading, 1500, 1500));
    // Within 10" of the enemy, and where the token would hang over the table's edge.
    try expectEqual('.', cellAt(shading, 3500, 2500));
    try expectEqual('.', cellAt(shading, shading.first.x, 1500));
}

test "freeEdges: no Entry Edge stretch, and none denied to the player" {
    var s = GameScenario.init(table);
    defer s.deinit();
    try begin(&s, 1);
    const arena = s.arena.allocator();
    const all = try engine.query.freeEdges(arena, s.view(), 0);
    try expect(hasEdge(all, .left, 0, 3600));
    try expect(!hasEdge(all, .top, 0, 5400));
    try expect(hasEdge(all, .top, 1800, 3600));
    try s.apply(.{ .edge_denied = .{ .player = 0, .side = .left, .from = 0, .to = 3600 } });
    const left = try engine.query.freeEdges(arena, s.view(), 0);
    try expect(!hasEdge(left, .left, 0, 3600));
    try std.testing.expectError(
        error.PlayerOutOfRange,
        engine.query.freeEdges(arena, s.view(), 2),
    );
}

fn hasEdge(
    edges: []const engine.query.FreeEdge,
    side: data.DeploymentCard.Side,
    from: i32,
    to: i32,
) bool {
    const wanted: engine.EdgeRef = .{ .side = side, .from = from, .to = to };
    for (edges) |free| {
        if (std.meta.eql(free.edge, wanted)) return true;
    }
    return false;
}

const reactor: engine.CardState = .{ .card = .{ .tactical = .barracks_reactor } };

/// `unit` of player 0 charges `target`, 4 inches away, and arrives; the Marines print no IMPACT.
fn chargeAndArrive(
    s: *GameScenario,
    unit: engine.UnitId,
    target: engine.UnitId,
) ![]const engine.Event {
    try s.forceDice(&.{6});
    const targets = try s.arena.allocator().dupe(engine.UnitId, &.{target});
    _ = try accepted(s, 0, .{ .declare_charge = .{ .unit = unit, .targets = targets } });
    try s.forceDice(&ones);
    const touching = s.unitOf(unit).models[0].base.circle.radius + radius;
    return accepted(s, 0, .{ .charge_move = .{ .to = at(1500 - touching, 1000) } });
}

test "Terran Charge: a Biological Unit's successful Charge rolls IMPACT (1) 4+" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try s.put(0, .marine, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1500, 1000)} });
    try s.deal(0, &.{reactor});
    try s.activation(.assault, 0);
    _ = try chargeAndArrive(&s, marine, enemy);
    try expect(windowOpen(&s));
    try s.forceDice(&sixes);
    const react: engine.Command = .{ .react = .{ .unit = marine, .ability = .terran_charge } };
    const events = try accepted(&s, 0, react);
    try expectEqual(1, rolled(events, .impact));
}

test "Terran Charge: not for a Mechanical Unit" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const goliath = try s.put(0, .goliath, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1500, 1000)} });
    try s.deal(0, &.{reactor});
    try s.activation(.assault, 0);
    _ = try chargeAndArrive(&s, goliath, enemy);
    try expect(!windowOpen(&s));
}

test "Terran Charge: not for an Enemy's Charge" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1000, 1000)} });
    const marine = try s.put(0, .marine, .{ .at = &.{at(1500, 1000)} });
    try s.deal(0, &.{reactor});
    try s.activation(.assault, 1);
    try s.forceDice(&.{6});
    const targets = try s.arena.allocator().dupe(engine.UnitId, &.{marine});
    _ = try accepted(&s, 1, .{ .declare_charge = .{ .unit = enemy, .targets = targets } });
    try s.forceDice(&ones);
    const touching = s.unitOf(enemy).models[0].base.circle.radius + radius;
    _ = try accepted(&s, 1, .{ .charge_move = .{ .to = at(1500 - touching, 1000) } });
    try expect(!windowOpen(&s));
}
