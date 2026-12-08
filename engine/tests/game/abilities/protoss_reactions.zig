//! Game tests: the abilities of `abilities/protoss/reactions.zig`.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const DicePurpose = @FieldType(@FieldType(engine.Event, "dice_rolled"), "purpose");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Card 0 pays; the others own the Reactions under test.
const protoss_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .daelaam } },
    .{ .card = .{ .tactical = .forge } },
    .{ .card = .{ .tactical = .power_field } },
    .{ .card = .{ .tactical = .robotics_facility } },
};
const forge = 1;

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

fn shield(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = .shielded, .on = true } });
}

/// Player 1 is to shoot player 0's `target`, whose Unit id is 1.
const Shot = struct {
    s: GameScenario,
    attacker: engine.UnitId,
    events: std.ArrayList(engine.Event) = .empty,

    const target = 1;

    fn init(
        profile: data.UnitProfileId,
        upgrades: []const data.UpgradeId,
        attacker: data.UnitProfileId,
    ) !Shot {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        _ = try put(&s, 0, profile, upgrades, &.{at(1000, 1000)});
        // Three Marines, so that dice are left for the Armour Roll.
        const squad: []const Point = &.{ at(1800, 1000), at(1900, 1000), at(1850, 1100) };
        const models: usize = if (attacker == .marine) squad.len else 1;
        const shooter = try put(&s, 1, attacker, &.{}, squad[0..models]);
        // Keeps the Phase from ending with the attack.
        _ = try put(&s, 0, .zealot, &.{}, &.{at(500, 2800)});
        s.state.public.players[0].cards = protoss_cards;
        try s.phase(1, .assault);
        try s.decide(.{ .activation = .{ .player = 1 } });
        return .{ .s = s, .attacker = shooter };
    }

    fn deinit(shot: *Shot) void {
        shot.s.deinit();
    }

    fn send(shot: *Shot, player: engine.PlayerId, sent: engine.Command) !engine.StepResult {
        const result = try shot.s.command(player, sent);
        if (result == .accepted) {
            try shot.events.appendSlice(shot.s.arena.allocator(), result.accepted);
        }
        return result;
    }

    /// Every roll to hit comes up 6, then every save fails. A Marauder's Surge Die comes up 6,
    /// so that dice go past the armour for DODGE to bring back; any other comes up 1.
    fn fire(shot: *Shot, weapon: u8) !void {
        var faces: [32]engine.Event.DieFace = @splat(1);
        const unit = shot.s.state.public.findUnit(shot.attacker).?;
        const reader = shot.s.reader();
        const carried = reader.loadout(shot.attacker);
        const rate = carried.weapons[weapon].weapon.rate_of_attack.dice;
        const hits = rate * unit.models.len;
        @memset(faces[0..hits], 6);
        if (unit.profile == .marauder) faces[hits] = 6;
        try shot.s.forceDice(try shot.s.arena.allocator().dupe(engine.Event.DieFace, &faces));
        const result = try shot.send(1, .{ .ranged_attack = .{
            .unit = shot.attacker,
            .weapon = weapon,
            .target = target,
        } });
        try expect(result == .accepted);
    }

    fn window(shot: *const Shot) ?engine.Decision.ReactionWindow {
        const top = shot.s.state.public.decisionTop() orelse return null;
        return if (top == .reaction_window) top.reaction_window else null;
    }

    fn react(shot: *Shot, unit: engine.UnitId, ability: data.AbilityId) !engine.StepResult {
        const paid: []const u16 = switch (ability) {
            .hierarchs_stand, .prophetic_vision, .shield_overcharge_reaction => &.{0},
            else => &.{},
        };
        return shot.send(0, .{ .react = .{ .unit = unit, .ability = ability, .payment = paid } });
    }

    fn offered(shot: *Shot, ability: data.AbilityId) !bool {
        const open = shot.window() orelse return false;
        const options = try engine.query.eligibleReactions(
            shot.s.arena.allocator(),
            &shot.s.state.public,
            open.player,
            open.trigger,
        );
        for (options) |option| {
            if (option.ability == ability) return true;
        }
        return false;
    }

    fn declineAll(shot: *Shot) !void {
        for (0..8) |_| {
            const open = shot.window() orelse return;
            _ = try shot.send(open.player, .decline_reaction);
        }
        return error.WindowsNeverClose;
    }

    /// Declines every window but the one offering `ability`.
    fn declineUntil(shot: *Shot, ability: data.AbilityId) !void {
        for (0..8) |_| {
            if (try shot.offered(ability)) return;
            const open = shot.window() orelse return error.NeverOffered;
            _ = try shot.send(open.player, .decline_reaction);
        }
        return error.NeverOffered;
    }

    fn damageOf(shot: *const Shot, unit: engine.UnitId) u16 {
        return shot.s.state.public.findUnit(unit).?.damage;
    }

    fn rolled(shot: *const Shot, purpose: DicePurpose) usize {
        var count: usize = 0;
        for (shot.events.items) |event| {
            if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
            count += event.dice_rolled.results.len;
        }
        return count;
    }

    fn targetNumberOf(shot: *const Shot, purpose: DicePurpose) ?u4 {
        for (shot.events.items) |event| {
            if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
            return event.dice_rolled.target_number;
        }
        return null;
    }
};

test "Improved Barrier: a SHIELDED Immortal takes at most 1 Damage per die" {
    var plain = try Shot.init(.immortal, &.{}, .marauder);
    defer plain.deinit();
    try shield(&plain.s, Shot.target);
    try plain.fire(0);
    try plain.declineAll();

    var shot = try Shot.init(.immortal, &.{}, .marauder);
    defer shot.deinit();
    try shield(&shot.s, Shot.target);
    try shot.fire(0);
    try expect((try shot.react(Shot.target, .improved_barrier)) == .accepted);
    try shot.declineAll();
    try expect(shot.damageOf(Shot.target) > 0);
    try expectEqual(plain.damageOf(Shot.target), 2 * shot.damageOf(Shot.target));
}

test "Improved Barrier is not offered without SHIELDED" {
    var shot = try Shot.init(.immortal, &.{}, .marauder);
    defer shot.deinit();
    try shot.fire(0);
    try expect(!try shot.offered(.improved_barrier));
}

test "Shield Overcharge: TOUGH (2) for one Armour Roll of a SHIELDED Immortal" {
    var plain = try Shot.init(.immortal, &.{.shield_overcharge}, .marine);
    defer plain.deinit();
    try shield(&plain.s, Shot.target);
    try plain.fire(0);
    try plain.declineAll();

    var shot = try Shot.init(.immortal, &.{.shield_overcharge}, .marine);
    defer shot.deinit();
    try shield(&shot.s, Shot.target);
    try shot.fire(0);
    try shot.declineUntil(.shield_overcharge_reaction);
    try expect((try shot.react(Shot.target, .shield_overcharge_reaction)) == .accepted);
    try shot.declineAll();
    try expectEqual(plain.damageOf(Shot.target) - 2, shot.damageOf(Shot.target));
}

/// What a Praetor Guard takes from a Marine, with its first Armour Roll of the Round `spent`.
fn praetorDamage(spent: bool, instant: bool) !u16 {
    var shot = try Shot.init(.praetor_guard, &.{}, .marine);
    defer shot.deinit();
    shot.s.state.public.players[0].cards = &.{};
    if (spent) try shot.s.apply(.{ .effect_added = .{ .unit = Shot.target, .effect = .{
        .source = .shield_overcharge,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    if (instant) try shot.s.apply(.{ .effect_added = .{ .unit = shot.attacker, .effect = .{
        .source = .ancient_pride,
        .kind = .{ .weapon_keyword = .{ .weapon = null, .keyword = .instant } },
    } } });
    try shot.fire(0);
    try shot.declineAll();
    return shot.damageOf(Shot.target);
}

test "Shield Overcharge: the Praetor Guard has TOUGH (2) on its first Armour Roll each Round" {
    const without = try praetorDamage(true, false);
    try expectEqual(without - 2, try praetorDamage(false, false));
}

test "Shield Overcharge is no Reaction: it works against an INSTANT weapon" {
    const without = try praetorDamage(true, true);
    try expectEqual(without - 2, try praetorDamage(false, true));
}

test "Shield Overcharge is spent by the first Armour Roll" {
    var shot = try Shot.init(.praetor_guard, &.{}, .marine);
    defer shot.deinit();
    try shot.fire(0);
    try shot.declineAll();
    var spent = false;
    for (shot.s.state.public.findUnit(Shot.target).?.effects) |held| {
        if (held.source == .shield_overcharge) spent = true;
    }
    try expect(spent);
}

test "Shield Overcharge counts a roll whose dice DODGE brought back" {
    var shot = try Shot.init(.praetor_guard, &.{}, .marine);
    defer shot.deinit();
    // Two of six hit, and a Surge of 3 sends both past the Armour Roll.
    try shot.s.forceDice(&.{ 6, 6, 1, 1, 1, 1, 6, 1, 1 });
    try expect((try shot.send(1, .{ .ranged_attack = .{
        .unit = shot.attacker,
        .weapon = 0,
        .target = Shot.target,
    } })) == .accepted);
    try shot.declineUntil(.guardian_shell);
    try expect((try shot.react(Shot.target, .guardian_shell)) == .accepted);
    try shot.declineAll();
    try expectEqual(2, shot.rolled(.armour));
    try expectEqual(0, shot.damageOf(Shot.target));
}

test "Prophetic Vision: Evade is 4+ against this attack" {
    var shot = try Shot.init(.zeratul, &.{}, .marine);
    defer shot.deinit();
    try shot.s.apply(.{ .status_changed = .{
        .unit = Shot.target,
        .status = .hidden,
        .on = true,
    } });
    // Within the 4 inches a HIDDEN Unit can be targeted from.
    try shot.s.place(shot.attacker, &.{ at(1300, 1000), at(1300, 1100), at(1300, 900) });
    try shot.fire(0);
    try expect((try shot.react(Shot.target, .prophetic_vision)) == .accepted);
    try shot.declineAll();
    try expectEqual(4, shot.targetNumberOf(.evade).?);
}

test "Hallucination: a friend Within 4 inches of the Sentry may Evade" {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    defer shot.deinit();
    const sentry = try put(&shot.s, 0, .sentry, &.{.hallucination}, &.{at(1000, 1300)});
    try shot.fire(0);
    try expect((try shot.react(sentry, .hallucination)) == .accepted);
    try shot.declineAll();
    try expect(shot.rolled(.evade) > 0);
}

test "Hallucination is not offered for a friend farther than 4 inches" {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    defer shot.deinit();
    _ = try put(&shot.s, 0, .sentry, &.{.hallucination}, &.{at(1000, 1600)});
    try shot.fire(0);
    try expect(!try shot.offered(.hallucination));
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

test "Ground Armor: a Ground Unit gains TOUGH (1) for this roll" {
    var plain = try plainShot(.zealot, .marine);
    defer plain.deinit();
    var shot = try cardShot(.zealot, .marine, .ground_armor);
    defer shot.deinit();
    try expectEqual(plain.damageOf(Shot.target) - 1, shot.damageOf(Shot.target));
    try expect(shot.s.state.public.players[0].cards[forge].exhausted);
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

test "Hierarch's Stand: Artanis takes the attack and may Evade it" {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    defer shot.deinit();
    const artanis = try put(&shot.s, 0, .artanis, &.{}, &.{at(1000, 1400)});
    try shot.fire(0);
    try shot.declineUntil(.hierarchs_stand);
    try expect((try shot.send(0, .{ .react = .{
        .unit = artanis,
        .ability = .hierarchs_stand,
        .payment = &.{0},
    } })) == .accepted);
    try shot.declineAll();
    try expectEqual(0, shot.damageOf(Shot.target));
    try expect(shot.rolled(.evade) > 0);
}

test "Hierarch's Stand is not offered when Artanis is not a valid target" {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    defer shot.deinit();
    // Within 8 inches of the Zealot, beyond the C-14 Rifle's reach.
    const artanis = try put(&shot.s, 0, .artanis, &.{}, &.{at(300, 1000)});
    try shot.s.place(shot.attacker, &.{ at(2100, 1000), at(2200, 1000), at(2150, 1100) });
    try shot.fire(0);
    try expect(!try shot.offered(.hierarchs_stand));
    try shot.declineUntil(.ground_armor);
    const refused = try shot.react(artanis, .hierarchs_stand);
    try expectEqual(.not_eligible_now, refused.rejected);
}

/// A Stalker is to shoot a Zealot beside Artanis, who has activated: its Particle Disruptors
/// are INSTANT against him and not against the Zealot. `standing` has the Stand already used.
fn instantAgainstArtanis(standing: bool) !Shot {
    var shot = try Shot.init(.zealot, &.{}, .marine);
    errdefer shot.deinit();
    const stalker = try put(&shot.s, 1, .stalker, &.{.fury_of_the_nerazim}, &.{at(1800, 800)});
    const artanis = try put(&shot.s, 0, .artanis, &.{}, &.{at(1000, 1400)});
    if (standing) try shot.s.apply(.{ .effect_added = .{ .unit = artanis, .effect = .{
        .source = .hierarchs_stand,
        .from_unit = artanis,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .end_of_activation,
    } } });
    for (@constCast(shot.s.state.public.units)) |*unit| {
        if (unit.id == artanis) unit.activated_in = .assault;
    }
    shot.attacker = stalker;
    return shot;
}

test "Hierarch's Stand is not offered against an attack INSTANT against Artanis (R-117)" {
    var shot = try instantAgainstArtanis(false);
    defer shot.deinit();
    try shot.fire(0);
    // The window itself opens: the Zealot's own cards may still answer.
    try expect(shot.window() != null);
    try expect(!try shot.offered(.hierarchs_stand));
}

test "a standing Stand leaves an attack INSTANT against Artanis where it was (R-117)" {
    var shot = try instantAgainstArtanis(true);
    defer shot.deinit();
    try shot.fire(0);
    try shot.declineAll();
    const zealot = shot.s.state.public.findUnit(Shot.target).?;
    try expect(zealot.destroyed or zealot.damage > 0);
}

test "Hierarch's Stand redirects later attacks of the Activation without a Reaction (R-117)" {
    var shot = try Shot.init(.zealot, &.{}, .immortal);
    defer shot.deinit();
    const artanis = try put(&shot.s, 0, .artanis, &.{}, &.{at(1000, 1400)});
    try shot.fire(0);
    try shot.declineUntil(.hierarchs_stand);
    try expect((try shot.send(0, .{ .react = .{
        .unit = artanis,
        .ability = .hierarchs_stand,
        .payment = &.{0},
    } })) == .accepted);
    try shot.declineAll();
    const after_first = shot.damageOf(artanis);

    try shot.fire(1);
    try shot.declineAll();
    try expectEqual(0, shot.damageOf(Shot.target));
    // The second Disruptor's 8 Damage finishes what the first began.
    try expectEqual(8, after_first);
    try expect(shot.s.state.public.findUnit(artanis).?.destroyed);
}

fn wall(s: *GameScenario, id: u16, owner: engine.PlayerId, centre: Point) !void {
    try s.apply(.{ .token_added = .{
        .id = id,
        .kind = .force_wall,
        .owner = owner,
        .from_unit = null,
        .circle = .{ .centre = centre, .radius = 50 },
    } });
}

fn psiLightning(s: *GameScenario, tassadar: engine.UnitId) !engine.StepResult {
    return s.command(0, .{ .use_ability = .{
        .unit = tassadar,
        .owner = .{ .unit = tassadar },
        .ability = .psi_lightning,
        .targets = &.{},
        .payment = &.{},
    } });
}

test "Psi Lightning: each Unit Within 2 inches of a friendly Force Wall suffers 1 Damage" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const tassadar = try put(&s, 0, .tassadar, &.{}, &.{at(500, 500)});
    const friend = try put(&s, 0, .zealot, &.{}, &.{at(2000, 1150)});
    const enemy = try put(&s, 1, .marauder, &.{}, &.{at(2000, 850)});
    const far = try put(&s, 1, .marauder, &.{}, &.{at(3500, 1000)});
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });

    // An enemy's Force Wall is not a friendly one.
    try wall(&s, 1, 1, at(3500, 1100));
    try expectEqual(.target_illegal, (try psiLightning(&s, tassadar)).rejected);
    // Two walls near the same Units hurt them once.
    try wall(&s, 2, 0, at(2000, 1000));
    try wall(&s, 3, 0, at(2100, 1000));
    try expect((try psiLightning(&s, tassadar)) == .accepted);
    try expectEqual(1, s.state.public.findUnit(friend).?.damage);
    try expectEqual(1, s.state.public.findUnit(enemy).?.damage);
    try expectEqual(0, s.state.public.findUnit(far).?.damage);
    try expectEqual(0, s.state.public.findUnit(tassadar).?.damage);
}
