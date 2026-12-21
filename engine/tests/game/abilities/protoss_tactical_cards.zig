//! Game tests: the abilities of `abilities/protoss/tactical_cards.zig`.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const abilities = engine.abilities;
const at = GameScenario.at;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Event = engine.Event;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const protoss_support = @import("protoss_support.zig");
const Shot = protoss_support.Shot;
const acropolis = protoss_support.acropolis;
const aimed = protoss_support.aimed;
const beginBoostTurn = protoss_support.beginBoostTurn;
const council = protoss_support.council;
const exhausted = protoss_support.exhausted;
const hidden = protoss_support.hidden;
const hide = protoss_support.hide;
const keyword = protoss_support.keyword;
const kit_cards = protoss_support.kit_cards;
const nerazim = protoss_support.nerazim;
const open_ground = protoss_support.open_ground;
const placedFrom = protoss_support.placedFrom;
const positionOf = protoss_support.positionOf;
const radius = protoss_support.radius;
const shield = protoss_support.shield;
const shoot = protoss_support.shoot;
const statsOf = protoss_support.statsOf;
const templar_caste = protoss_support.templar_caste;
const wide_ground = protoss_support.wide_ground;
const window = protoss_support.window;

const gateway = 1;
const boost_forge = 2;
const nexus = 3;
const boost_council = 4;
const void_seeker: engine.CardState = .{ .card = .{ .tactical = .void_seeker } };
const warp_prism: engine.CardState = .{ .card = .{ .tactical = .warp_prism } };

/// Stands in for the token sizes the data does not give (#22, D13).
const token_radius = 50;

const reaction_forge = 1;
const archives: engine.CardState = .{ .card = .{ .tactical = .templar_archives } };

/// The Armour Rolls among `events`.
fn armourDice(events: []const Event) usize {
    var count: usize = 0;
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .armour) {
            count += event.dice_rolled.results.len;
        }
    }
    return count;
}

fn transported(unit: engine.UnitId) GameScenario.Use {
    var used = GameScenario.Use{ .unit = unit, .ability = .personal_transport, .payment = &.{0} };
    used.owner = .{ .card = 0 };
    used.payment = &.{};
    return used;
}

fn fromEntryEdge(unit: engine.UnitId) engine.Command {
    return .{ .deploy = .{ .unit = unit, .from = at(900, -radius), .to = at(900, 300) } };
}

/// Warp Conduit used by the Stalker, at `point`.
fn conduitAt(s: *GameScenario, stalker: engine.UnitId, point: Point) !engine.StepResult {
    var used = GameScenario.Use{ .unit = stalker, .ability = .warp_conduit, .payment = &.{0} };
    used.owner = .{ .card = 0 };
    used.payment = &.{};
    used.targets = try s.arena.allocator().dupe(engine.Target, &.{.{ .point = point }});
    return s.use(used);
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

/// The Stalker sets the Warp Conduit indicator at (2000, 1500) and Holds; Zealots wait in
/// Reserves; the End of the Round asks.
fn conduitAtRoundEnd(s: *GameScenario) !engine.UnitId {
    _ = try acropolis(s);
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    const zealots = try s.unit(0, .zealot, 2, &.{});
    try s.deal(0, &.{warp_prism});
    try s.activation(.movement, 0);
    try expect((try conduitAt(s, stalker, at(2000, 1500))) == .accepted);
    try expect((try s.command(0, .{ .hold = .{ .unit = stalker } })) == .accepted);
    try passToRoundEnd(s);
    return zealots;
}

fn conduitAnswer(s: *GameScenario, unit: engine.UnitId, to: Point) !engine.Command {
    const targets = try s.arena.allocator().dupe(engine.Target, &.{.{ .unit = unit }});
    return .{ .ability_input = .{ .targets = targets, .path = .{ .to = to } } };
}

/// What `profile` takes from `attacker` when every window is declined.
fn plainShot(profile: data.UnitProfileId, attacker: data.UnitProfileId) !Shot {
    var shot = try Shot.init(profile, &.{}, attacker);
    errdefer shot.deinit();
    try shield(&shot.s, Shot.target);
    try shot.fire(0);
    try shot.declineAll();
    return shot;
}

fn cardShot(
    profile: data.UnitProfileId,
    attacker: data.UnitProfileId,
    ability: data.AbilityId,
) !Shot {
    var shot = try Shot.init(profile, &.{}, attacker);
    errdefer shot.deinit();
    try shield(&shot.s, Shot.target);
    try shot.fire(0);
    try shot.declineUntil(ability);
    try expect((try shot.react(Shot.target, ability)) == .accepted);
    try shot.declineAll();
    return shot;
}

fn allow(_: *const engine.rules.Reader, _: abilities.Use) ?engine.Rejection {
    return null;
}

fn blink(ctx: *engine.Ctx, used: abilities.Use) engine.Ctx.Error!void {
    try ctx.place(used.acting_unit.?, used.path.?, 600, .{});
}

/// Test-only code behind a printed id.
fn blinking(id: data.AbilityId) abilities.Ability {
    if (id != .khassar_de_templari) return abilities.ability(id);
    return .{
        .kind = .active,
        .open_aim = true,
        .takes_path = true,
        .check = allow,
        .resolve = blink,
    };
}

test "Quick Strikes: the first Close Combat Weapon used gains PRECISION (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1150, 1000)} });
    try beginBoostTurn(&s, .combat, 0);

    try expect((try s.use(.{
        .unit = stalker,
        .owner = .{ .card = gateway },
        .ability = .quick_strikes,
    })) == .accepted);
    const stomp = try statsOf(&s, stalker, .stomp, enemy);
    try expectEqual(2, keyword(stomp, .precision));
    try expectEqual(1, stomp.spends.len);
    const gun = try statsOf(&s, stalker, .particle_disruptors, enemy);
    try expectEqual(null, keyword(gun, .precision));
}

test "Ground Weapons: a Ground Unit's first Ranged Weapon gains CRITICAL HIT (1)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    const flyer = try s.put(0, .raven, .{ .at = &.{at(1000, 2000)} });
    const enemy = try s.put(1, .marine, .{ .at = &.{at(1800, 1000)} });
    try beginBoostTurn(&s, .assault, 0);

    const refused = try s.use(.{
        .unit = flyer,
        .owner = .{ .card = boost_forge },
        .ability = .ground_weapons,
    });
    try expectEqual(.target_illegal, refused.rejected);
    try expect((try s.use(.{
        .unit = stalker,
        .owner = .{ .card = boost_forge },
        .ability = .ground_weapons,
    })) == .accepted);
    const gun = try statsOf(&s, stalker, .particle_disruptors, enemy);
    try expectEqual(1, keyword(gun, .critical_hit));
    try expectEqual(1, gun.spends.len);
    try expectEqual(null, keyword(try statsOf(&s, stalker, .stomp, enemy), .critical_hit));
}

test "Ancient Pride: the first Weapon used gains INSTANT, and only that one" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    try beginBoostTurn(&s, .assault, 0);

    try expect((try s.use(.{
        .unit = stalker,
        .owner = .{ .card = nexus },
        .ability = .ancient_pride,
    })) == .accepted);
    try expectEqual(0, keyword(try statsOf(&s, stalker, .stomp, enemy), .instant));
    try expect((try shoot(&s, stalker, enemy)) == .accepted);
    try expectEqual(0, s.unitOf(stalker).effects.len);
    try expectEqual(null, keyword(try statsOf(&s, stalker, .stomp, enemy), .instant));
}

test "Weapons of the Firstborn: the first Ranged Weapon reaches 4 inches farther" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(500, 1000)} });
    const flyer = try s.put(0, .raven, .{ .at = &.{at(500, 2500)} });
    // Past the printed 12 inches, within 16.
    const enemy = try s.put(1, .marauder, .{ .at = &.{at(2000, 1000)} });
    try beginBoostTurn(&s, .assault, 0);

    try expectEqual(.target_out_of_range, (try shoot(&s, stalker, enemy)).rejected);
    const refused = try s.use(.{
        .unit = flyer,
        .owner = .{ .card = boost_council },
        .ability = .weapons_of_the_firstborn,
    });
    try expectEqual(.target_illegal, refused.rejected);
    try expect((try s.use(.{
        .unit = stalker,
        .owner = .{ .card = boost_council },
        .ability = .weapons_of_the_firstborn,
    })) == .accepted);
    try expect((try shoot(&s, stalker, enemy)) == .accepted);
    try expectEqual(0, s.unitOf(stalker).effects.len);
}

test "a Ranged Weapon grant is refused for a Unit with no Ranged Weapon" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marauder, .{ .at = &.{at(1800, 1000)} });
    try beginBoostTurn(&s, .assault, 0);

    const crit = try s.use(.{
        .unit = zealot,
        .owner = .{ .card = boost_forge },
        .ability = .ground_weapons,
    });
    try expectEqual(.target_illegal, crit.rejected);
    const range = try s.use(.{
        .unit = zealot,
        .owner = .{ .card = boost_council },
        .ability = .weapons_of_the_firstborn,
    });
    try expectEqual(.target_illegal, range.rejected);
    try expect((try s.use(.{
        .unit = zealot,
        .owner = .{ .card = nexus },
        .ability = .ancient_pride,
    })) == .accepted);
}

test "Photon Overcharge: an enemy arriving other than from its Entry Edge suffers HITS 3 (1)" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const nexus_user = try acropolis(&s);
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(2000, 1200), at(2000, 1400) } });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    _ = (try s.command(0, placedFrom(artanis, zealots, at(2000 - 2 * radius, 1200)))).accepted;
    try s.forceDice(&.{ 1, 1, 1 });
    const used = try s.command(1, .{ .react = .{
        .unit = nexus_user,
        .ability = .photon_overcharge,
    } });
    try expectEqual(3, armourDice(used.accepted));
    try expect(s.view().players[1].cards[0].exhausted);
}

test "Growing Infestation: a card Reaction is refused when its Unit is infested" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    const nexus_user = try acropolis(&s);
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(2000, 1200), at(2000, 1400) } });
    const artanis = try s.unit(0, .artanis, 1, &.{});
    try s.deal(0, &.{.{ .card = .{ .virus = .hungering_infestation } }});
    try s.apply(.{ .status_changed = .{ .unit = nexus_user, .status = .infestation, .on = true } });
    try s.decide(.{ .activation = .{ .player = 0 } });
    _ = (try s.command(0, placedFrom(artanis, zealots, at(2000 - 2 * radius, 1200)))).accepted;
    const used = try s.command(1, .{ .react = .{
        .unit = nexus_user,
        .ability = .photon_overcharge,
    } });
    try expectEqual(.not_eligible_now, used.rejected);
}

test "Photon Overcharge is not offered for a Deploy from the Unit's own Entry Edge" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    const marines = try s.unit(0, .marine, 1, &.{});
    try s.decide(.{ .activation = .{ .player = 0 } });
    _ = (try s.command(0, .{ .deploy = .{
        .unit = marines,
        .from = at(900, -radius),
        .to = at(900, 300),
    } })).accepted;
    try expectEqual(1, s.view().decisionTop().?.activation.player);
}

test "R-156 Personal Transport: back to Reserves, then the Deploy is the Unit's Action" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try s.deal(0, &.{void_seeker});
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(2000, 1500), at(2000, 1650) } });
    try s.decide(.{ .activation = .{ .player = 0 } });
    var targeted = transported(zealots);
    targeted.targets = &.{.{ .unit = zealots }};
    try expectEqual(.target_illegal, (try s.use(targeted)).rejected);
    try expect((try s.use(transported(zealots))) == .accepted);
    try expect(!s.unitOf(zealots).onBattlefield());
    try expect(s.view().players[0].cards[0].exhausted);
    // It must Deploy: no Activation ends with the Unit taken off the battlefield.
    try expectEqual(.not_eligible_now, (try s.command(0, .end_activation)).rejected);
    _ = (try s.command(0, fromEntryEdge(zealots))).accepted;
    try expectEqual(at(900, 300), s.unitOf(zealots).models[0].position);
    try expectEqual(1, s.view().decisionTop().?.activation.player);
}

test "Personal Transport: only for an Unengaged Ground Unit" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    _ = try acropolis(&s);
    try s.deal(0, &.{void_seeker});
    const zealots = try s.put(0, .zealot, .{ .at = &.{at(2000, 1500)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2130, 1500)} });
    const raven = try s.put(0, .raven, .{ .at = &.{at(1000, 1500)} });
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expectEqual(.unit_engaged, (try s.use(transported(zealots))).rejected);
    try expectEqual(.target_illegal, (try s.use(transported(raven))).rejected);
}

test "Warp Conduit: the indicator more than 10 inches from every Enemy Model" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1500)} });
    try s.deal(0, &.{warp_prism});
    try s.activation(.movement, 0);
    const near = 3000 - 1000 - token_radius - radius;
    try expectEqual(.end_illegal, (try conduitAt(&s, stalker, at(near, 1500))).rejected);
    try expect((try conduitAt(&s, stalker, at(near - 1, 1500))) == .accepted);
    const indicator = s.view().tokens[0];
    try expectEqual(.faction_indicator, indicator.kind);
    try expectEqual(null, indicator.from_unit);
}

test "FAQ Warp Conduit: at the End of the Round a Ground Unit Deploys touching the indicator" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const zealots = try conduitAtRoundEnd(&s);
    const asked = s.view().decisionTop().?.ability_input;
    try expectEqual(s.view().tokens[0].id, asked.indicator.?);
    const touching = at(2000 + token_radius + radius, 1500);
    const apart = try conduitAnswer(&s, zealots, at(2000 + token_radius + radius + 3, 1500));
    try expectEqual(.end_illegal, (try s.command(0, apart)).rejected);
    _ = (try s.command(0, try conduitAnswer(&s, zealots, touching))).accepted;
    const deployed = s.unitOf(zealots);
    try expect(deployed.onBattlefield());
    try expectEqual(touching, deployed.models[0].position);
    // Not its own Entry Edge: Photon Overcharge is offered.
    const offered = s.view().decisionTop().?.reaction_window;
    try expectEqual(zealots, offered.trigger.entered_battlefield.unit);
}

test "Warp Conduit: only a Ground Unit of the player's own in Reserves, and it may be declined" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const zealots = try conduitAtRoundEnd(&s);
    const touching = at(2000 + token_radius + radius, 1500);
    // The Stalker (id 2) is on the battlefield; the enemy Marine (id 1) is not the player's.
    for ([_]engine.UnitId{ 1, 2 }) |unit| {
        const answer = try conduitAnswer(&s, unit, touching);
        try expectEqual(.target_illegal, (try s.command(0, answer)).rejected);
    }
    _ = (try s.command(0, .{ .ability_input = .{ .decline = true } })).accepted;
    try expect(!s.unitOf(zealots).onBattlefield());
}

test "Warp Conduit: a Leading Model off the battlefield is refused, and may be answered again" {
    var s = GameScenario.init(wide_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const zealots = try conduitAtRoundEnd(&s);
    const off_board = try conduitAnswer(&s, zealots, at(-500, 1500));
    try expect((try s.command(0, off_board)) == .rejected);
    try expect(s.view().decisionTop().? == .ability_input);
    const touching = at(2000 + token_radius + radius, 1500);
    _ = (try s.command(0, try conduitAnswer(&s, zealots, touching))).accepted;
}

test "Phase: the active Unit resolves PLACE (3)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{warp_prism});
    try s.activation(.movement, 0);
    var used = GameScenario.Use{ .unit = zealot, .ability = .phase, .owner = .{ .card = 0 } };
    used.path = .{ .to = at(1500, 1000) };
    try expectEqual(.target_out_of_range, (try s.use(used)).rejected);
    used.path = .{ .to = at(1300, 1000) };
    try expect((try s.use(used)) == .accepted);
    try expectEqual(at(1300, 1000), positionOf(&s, zealot));
}

test "Surveillance: Enemy Units Within 6\" of the indicator lose HIDDEN" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    s.sizeTokens(token_radius);
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(500, 500)} });
    const near = try s.put(1, .marine, .{ .at = &.{at(2000, 1500)} });
    const far = try s.put(1, .marine, .{ .at = &.{at(3500, 1500)} });
    try hide(&s, near);
    try hide(&s, far);
    try s.deal(0, &.{.{ .card = .{ .tactical = .observer } }});
    try s.activation(.movement, 0);
    const used = try aimed(&s, .{ .unit = zealot, .ability = .surveillance, .owner = .{
        .card = 0,
    } }, &.{at(2500, 1500)});
    try expect((try s.use(used)) == .accepted);
    try expect(!hidden(&s, near));
    try expect(hidden(&s, far));
}

test "Strategic Recall: the active Unengaged Ground Unit returns instead of an action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    const other = try s.put(0, .zealot, .{ .at = &.{at(2000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(2150, 1000)} });
    try s.deal(0, &.{.{ .card = .{ .tactical = .nexus } }});
    try s.activation(.movement, 0);
    const engaged = GameScenario.Use{ .unit = other, .ability = .strategic_recall, .owner = .{
        .card = 0,
    } };
    try expectEqual(.unit_engaged, (try s.use(engaged)).rejected);
    try expect((try s.use(.{
        .unit = zealot,
        .ability = .strategic_recall,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expect(!s.unitOf(zealot).onBattlefield());
    // The Activation is over.
    try expectEqual(.movement, s.unitOf(zealot).activated_in.?);
}

test "Ground Armor: a Ground Unit gains TOUGH (1) for this roll" {
    var plain = try plainShot(.zealot, .marine);
    defer plain.deinit();
    var shot = try cardShot(.zealot, .marine, .ground_armor);
    defer shot.deinit();
    try expectEqual(plain.damageOf(Shot.target) - 1, shot.damageOf(Shot.target));
    try expect(shot.s.view().players[0].cards[reaction_forge].exhausted);
}

test "Ground Armor is for the Unit making the roll, and no other (R-131)" {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    defer shot.deinit();
    try shot.fire(0);
    try shot.declineUntil(.ground_armor);
    const refused = try shot.react(3, .ground_armor);
    try expectEqual(.not_eligible_now, refused.rejected);
}

test "Guardian Shell: DODGE (2) sends surged dice back to the Armour Roll" {
    var plain = try plainShot(.immortal, .marauder);
    defer plain.deinit();
    var shot = try cardShot(.immortal, .marauder, .guardian_shell);
    defer shot.deinit();
    try expectEqual(plain.rolled(.armour) + 2, shot.rolled(.armour));
}

test "Plasma Shields: TOUGH (1) and DODGE (1) on a SHIELDED Mechanical Ground Unit" {
    var plain = try plainShot(.immortal, .marauder);
    defer plain.deinit();
    var shot = try cardShot(.immortal, .marauder, .plasma_shields);
    defer shot.deinit();
    try expectEqual(plain.rolled(.armour) + 1, shot.rolled(.armour));
    // One die fewer in the Damage Pool, of 2 Damage.
    try expectEqual(plain.damageOf(Shot.target) - 2, shot.damageOf(Shot.target));
}

test "Plasma Shields needs the Shielded Status and a Mechanical Unit" {
    var unshielded = try Shot.init(.immortal, &.{}, .marauder);
    defer unshielded.deinit();
    try unshielded.fire(0);
    try unshielded.declineUntil(.ground_armor);
    try expect(!try unshielded.offered(.plasma_shields));

    var biological = try Shot.init(.zealot, &.{}, .marine);
    defer biological.deinit();
    try shield(&biological.s, Shot.target);
    try biological.fire(0);
    try biological.declineUntil(.ground_armor);
    try expect(!try biological.offered(.plasma_shields));
}

test "R-104 Ancestral Wisdom: a Support Unit's PE cost 1 less, the card stays Ready" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try s.put(0, .high_templar, .{ .at = &.{at(1000, 1000)} });
    const stalker = try s.put(0, .stalker, .{
        .at = &.{at(1000, 1600)},
        .upgrades = &.{.path_of_shadows},
    });
    const enemy = try s.put(1, .goliath, .{ .at = &.{at(1600, 1000)} });
    try s.deal(0, &.{archives});
    try s.activation(.movement, 0);

    var shadows = GameScenario.Use{ .unit = stalker, .ability = .path_of_shadows };
    shadows.discounts = &.{.{ .card = 0 }};
    try expectEqual(.payment_illegal, (try s.use(shadows)).rejected);
    var feedback = GameScenario.Use{ .unit = templar, .ability = .feedback };
    feedback.targets = &.{.{ .unit = enemy }};
    feedback.discounts = &.{.{ .card = 0 }};
    try expect((try s.use(feedback)) == .accepted);
    try expect(!exhausted(&s, 0, 0));
    try expect(s.view().players[0].reaction_used);
}

test "Anakh Su'n: HIDDEN until the Unit performs another action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{
        .at = &.{at(1000, 1000)},
        .upgrades = &.{.leg_enhancements},
    });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{ void_seeker, nerazim, templar_caste });
    try s.activation(.movement, 0);

    try expect((try s.use(.{
        .unit = zealot,
        .ability = .anakh_sun,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expect(s.unitOf(zealot).statuses.hidden);
    // An extra Move is another action: HIDDEN is lost, and Might of the Nerazim hears of it.
    var legs = GameScenario.Use{ .unit = zealot, .ability = .leg_enhancements };
    legs.payment = &.{2};
    legs.path = .{ .to = at(1200, 1000) };
    try expect((try s.use(legs)) == .accepted);
    try expect(!s.unitOf(zealot).statuses.hidden);
    try expectEqual(at(1200, 1000), s.unitOf(zealot).models[0].position);
    try expectEqual(.hidden_lost, @as(engine.TriggerKind, window(&s).?.trigger));
    try expect((try s.command(0, .decline_reaction)) == .accepted);
    try expectEqual(.unit_turn, std.meta.activeTag(s.view().decisionTop().?));
}

test "Veil of Shadows: the Unit that resolved a PLACE heals 2" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try s.put(0, .stalker, .{ .at = &.{at(1000, 1000)} });
    const other = try s.put(0, .zealot, .{ .at = &.{at(1000, 2000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3500, 1000)} });
    try s.deal(0, &.{ council, templar_caste });
    try s.apply(.{ .damage_added = .{ .unit = stalker, .amount = 3, .non_lethal = true } });
    try s.activation(.movement, 0);

    s.useAbilities(&blinking);
    try expectEqual(null, try s.useNow(.{
        .unit = stalker,
        .owner = .{ .card = 1 },
        .ability = .khassar_de_templari,
        .targets = &.{},
        .payment = &.{},
        .path = .{ .to = at(1400, 1000) },
    }));
    try expectEqual(.place_resolved, @as(engine.TriggerKind, window(&s).?.trigger));
    const wrong: engine.Command = .{ .react = .{ .unit = other, .ability = .veil_of_shadows } };
    try expectEqual(.not_eligible_now, (try s.command(0, wrong)).rejected);
    const heal: engine.Command = .{ .react = .{ .unit = stalker, .ability = .veil_of_shadows } };
    try expect((try s.command(0, heal)) == .accepted);
    try expectEqual(1, s.unitOf(stalker).damage);
}

test "R-100 Anakh Su'n leaves HIDDEN the Unit already held" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealot = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)} });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, &.{void_seeker});
    try s.apply(.{ .status_changed = .{ .unit = zealot, .status = .hidden, .on = true } });
    try s.activation(.movement, 0);

    try expect((try s.use(.{
        .unit = zealot,
        .ability = .anakh_sun,
        .owner = .{ .card = 0 },
    })) == .accepted);
    try expect((try s.command(0, .{ .hold = .{ .unit = zealot } })) == .accepted);
    try expect(s.unitOf(zealot).statuses.hidden);
    // Once taken away, nothing of it is left to hold on to.
    try s.apply(.{ .status_changed = .{ .unit = zealot, .status = .hidden, .on = false } });
    try expect(!s.unitOf(zealot).statuses_own.hidden);
}

test "Zealous Charge: the active Unit gains BUFF Speed (2)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const zealots = try s.put(0, .zealot, .{ .at = &.{ at(1000, 1000), at(1000, 1200) } });
    _ = try s.put(1, .marine, .{ .at = &.{at(3000, 1000)} });
    try s.deal(0, kit_cards);
    try s.activation(.movement, 0);

    const before = engine.rules.characteristics.speed(&s.reader(), zealots).?;
    const result = try s.command(0, .{ .use_ability = .{
        .unit = zealots,
        .owner = .{ .card = 1 },
        .ability = .zealous_charge,
        .targets = &.{},
        .payment = &.{},
    } });
    try expect(result == .accepted);
    try expectEqual(before + 2, engine.rules.characteristics.speed(&s.reader(), zealots).?);
}
