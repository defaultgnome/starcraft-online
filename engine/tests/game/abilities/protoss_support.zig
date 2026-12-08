//! Setups more than one Protoss ability test file uses.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const DicePurpose = @FieldType(@FieldType(engine.Event, "dice_rolled"), "purpose");
const Event = engine.Event;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const WeaponKeyword = std.meta.Child(@FieldType(WeaponStats, "keywords"));
const WeaponStats = engine.rules.characteristics.WeaponStats;

pub const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Card 0 pays; the others own the abilities under test.
pub const boost_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .nerazim } },
    .{ .card = .{ .tactical = .gateway } },
    .{ .card = .{ .tactical = .forge } },
    .{ .card = .{ .tactical = .nexus } },
    .{ .card = .{ .tactical = .twilight_council } },
};

pub const wide_ground: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };
pub const templar_caste: engine.CardState = .{ .card = .{ .faction = .templar_caste } };

/// A 32 mm Base.
pub const radius = 63;

pub const overcharged_nexus: engine.CardState = .{ .card = .{ .tactical = .overcharged_nexus } };
pub const warp_prism: engine.CardState = .{ .card = .{ .tactical = .warp_prism } };

/// Stands in for the token sizes the data does not give (#22, D13).
pub const token_radius = 50;

/// Card 0 pays; the others own the Reactions under test.
pub const reaction_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .daelaam } },
    .{ .card = .{ .tactical = .forge } },
    .{ .card = .{ .tactical = .power_field } },
    .{ .card = .{ .tactical = .robotics_facility } },
};

pub const nerazim: engine.CardState = .{ .card = .{ .faction = .nerazim } };
pub const gate: engine.CardState = .{ .card = .{ .tactical = .gate_chronoboosted } };
pub const council: engine.CardState = .{ .card = .{ .tactical = .twilight_council } };
pub const void_seeker: engine.CardState = .{ .card = .{ .tactical = .void_seeker } };

/// Both Protoss resource 1.
pub const kit_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .daelaam } },
    .{ .card = .{ .tactical = .gate_chronoboosted } },
};

pub fn beginBoostTurn(s: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    try s.deal(0, boost_cards);
    try s.activation(phase, player);
}

pub fn statsOf(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: data.WeaponId,
    target: engine.UnitId,
) !WeaponStats {
    const reader = s.reader();
    const carried = reader.loadout(attacker);
    for (carried.slots()) |*slot| {
        if (slot.weapon.id != name) continue;
        return engine.rules.characteristics.weapon(&reader, attacker, slot, target);
    }
    return error.NoSuchWeapon;
}

pub fn keyword(
    stats: WeaponStats,
    tag: std.meta.Tag(std.meta.Child(@FieldType(WeaponStats, "keywords"))),
) ?u8 {
    for (stats.keywords) |held| {
        if (held != tag) continue;
        return switch (held) {
            .precision, .critical_hit => |value| value,
            else => 0,
        };
    }
    return null;
}

pub fn shoot(s: *GameScenario, unit: engine.UnitId, target: engine.UnitId) !engine.StepResult {
    return s.command(0, .{ .ranged_attack = .{ .unit = unit, .weapon = 0, .target = target } });
}

/// The command's slices live in the scenario's arena.
pub fn chargeAt(s: *GameScenario, unit: engine.UnitId, target: engine.UnitId) !engine.Command {
    const targets = try s.arena.allocator().dupe(engine.UnitId, &.{target});
    return .{ .declare_charge = .{ .unit = unit, .targets = targets } };
}

/// The dice of the first IMPACT Hit Roll among `events`.
pub fn impactDice(events: []const Event) usize {
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == .impact) {
            return event.dice_rolled.results.len;
        }
    }
    return 0;
}

/// Acropolis: Red (player 0) enters at the top from 0 to 18 inches and at the bottom from 36 to
/// 54; the left and right edges are no one's Entry Edge. Player 1 holds Overcharged Nexus and
/// has a Marine far away to use it with.
pub fn acropolis(s: *GameScenario) !engine.UnitId {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    try s.deal(1, &.{overcharged_nexus});
    return s.put(1, .marine, .{ .at = &.{at(4000, 3000)} });
}

pub fn placedFrom(unit: engine.UnitId, from: engine.UnitId, to: Point) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .to = to,
        .via = .{ .place_from = .{ .unit = from, .enabler = .{ .unit = unit } } },
    } };
}

pub fn usedAbility(events: []const Event) ?data.AbilityId {
    for (events) |event| {
        if (event == .ability_used) return event.ability_used.ability;
    }
    return null;
}

pub fn positionOf(s: *const GameScenario, id: engine.UnitId) Point {
    return s.unitOf(id).models[0].position;
}

pub fn aimed(
    s: *GameScenario,
    used: GameScenario.Use,
    points: []const Point,
) !GameScenario.Use {
    const targets = try s.arena.allocator().alloc(engine.Target, points.len);
    for (targets, points) |*target, point| target.* = .{ .point = point };
    var named = used;
    named.targets = targets;
    return named;
}

pub fn tokensOf(s: *const GameScenario) []const engine.Token {
    return s.view().tokens;
}

pub fn hide(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = .hidden, .on = true } });
}

pub fn hidden(s: *const GameScenario, unit: engine.UnitId) bool {
    return s.unitOf(unit).statuses.hidden;
}

pub fn shield(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = .shielded, .on = true } });
}

/// Player 1 is to shoot player 0's `target`, whose Unit id is 1.
pub const Shot = struct {
    s: GameScenario,
    attacker: engine.UnitId,
    events: std.ArrayList(engine.Event) = .empty,

    pub const target = 1;

    pub fn init(
        profile: data.UnitProfileId,
        upgrades: []const data.UpgradeId,
        attacker: data.UnitProfileId,
    ) !Shot {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        _ = try s.put(0, profile, .{ .at = &.{at(1000, 1000)}, .upgrades = upgrades });
        // Three Marines, so that dice are left for the Armour Roll.
        const squad: []const Point = &.{ at(1800, 1000), at(1900, 1000), at(1850, 1100) };
        const models: usize = if (attacker == .marine) squad.len else 1;
        const shooter = try s.put(1, attacker, .{ .at = squad[0..models] });
        // Keeps the Phase from ending with the attack.
        _ = try s.put(0, .zealot, .{ .at = &.{at(500, 2800)} });
        try s.deal(0, reaction_cards);
        try s.activation(.assault, 1);
        return .{ .s = s, .attacker = shooter };
    }

    pub fn deinit(shot: *Shot) void {
        shot.s.deinit();
    }

    pub fn send(shot: *Shot, player: engine.PlayerId, sent: engine.Command) !engine.StepResult {
        const result = try shot.s.command(player, sent);
        if (result == .accepted) {
            try shot.events.appendSlice(shot.s.arena.allocator(), result.accepted);
        }
        return result;
    }

    /// Every roll to hit comes up 6, then every save fails. A Marauder's Surge Die comes up 6,
    /// so that dice go past the armour for DODGE to bring back; any other comes up 1.
    pub fn fire(shot: *Shot, weapon: u8) !void {
        var faces: [32]engine.Event.DieFace = @splat(1);
        const unit = shot.s.unitOf(shot.attacker);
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

    pub fn window(shot: *const Shot) ?engine.Decision.ReactionWindow {
        const top = shot.s.view().decisionTop() orelse return null;
        return if (top == .reaction_window) top.reaction_window else null;
    }

    pub fn react(shot: *Shot, unit: engine.UnitId, ability: data.AbilityId) !engine.StepResult {
        const paid: []const u16 = switch (ability) {
            .hierarchs_stand, .prophetic_vision, .shield_overcharge_reaction => &.{0},
            else => &.{},
        };
        return shot.send(0, .{ .react = .{ .unit = unit, .ability = ability, .payment = paid } });
    }

    pub fn offered(shot: *Shot, ability: data.AbilityId) !bool {
        const open = shot.window() orelse return false;
        const options = try engine.query.eligibleReactions(
            shot.s.arena.allocator(),
            shot.s.view(),
            open.player,
            open.trigger,
        );
        for (options) |option| {
            if (option.ability == ability) return true;
        }
        return false;
    }

    pub fn declineAll(shot: *Shot) !void {
        for (0..8) |_| {
            const open = shot.window() orelse return;
            _ = try shot.send(open.player, .decline_reaction);
        }
        return error.WindowsNeverClose;
    }

    /// Declines every window but the one offering `ability`.
    pub fn declineUntil(shot: *Shot, ability: data.AbilityId) !void {
        for (0..8) |_| {
            if (try shot.offered(ability)) return;
            const open = shot.window() orelse return error.NeverOffered;
            _ = try shot.send(open.player, .decline_reaction);
        }
        return error.NeverOffered;
    }

    pub fn damageOf(shot: *const Shot, unit: engine.UnitId) u16 {
        return shot.s.unitOf(unit).damage;
    }

    pub fn rolled(shot: *const Shot, purpose: DicePurpose) usize {
        var count: usize = 0;
        for (shot.events.items) |event| {
            if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
            count += event.dice_rolled.results.len;
        }
        return count;
    }

    pub fn targetNumberOf(shot: *const Shot, purpose: DicePurpose) ?u4 {
        for (shot.events.items) |event| {
            if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
            return event.dice_rolled.target_number;
        }
        return null;
    }
};

pub fn exhausted(s: *const GameScenario, player: engine.PlayerId, card: usize) bool {
    return s.view().players[player].cards[card].exhausted;
}

pub fn window(s: *const GameScenario) ?engine.Decision.ReactionWindow {
    const top = s.view().decisionTop() orelse return null;
    return if (top == .reaction_window) top.reaction_window else null;
}

/// The keywords the named weapon attacks `target` with now.
pub fn keywordsOf(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: data.WeaponId,
    target: engine.UnitId,
) ![]const WeaponKeyword {
    const reader = s.reader();
    const unit = reader.unit(attacker);
    const carried = engine.rules.loadout.loadout(
        reader.profile(attacker),
        unit.upgrades,
        @intCast(unit.models.len),
    );
    for (carried.slots()) |*slot| {
        if (slot.weapon.id != name) continue;
        const stats = try engine.rules.characteristics.weapon(&reader, attacker, slot, target);
        return stats.keywords;
    }
    return error.NoSuchWeapon;
}

pub fn valueOf(keywords: []const WeaponKeyword, tag: std.meta.Tag(WeaponKeyword)) ?u8 {
    for (keywords) |held| {
        switch (held) {
            .precision => |value| if (tag == .precision) return value,
            .critical_hit => |value| if (tag == .critical_hit) return value,
            .instant => if (tag == .instant) return 0,
            else => {},
        }
    }
    return null;
}

pub fn evadeGranted(s: *GameScenario, defender: engine.UnitId, attacker: engine.UnitId) bool {
    const reader = s.reader();
    var question: engine.rules.question.Question = .{ .evade_granted = .{
        .defender = defender,
        .attacker = attacker,
    } };
    engine.rules.ask.ask(&reader, defender, &question);
    return question.evade_granted.granted;
}

/// Player 1 shoots player 0's Zealot; every die hits and none is saved. A second Zealot keeps
/// the Phase from ending with the attack.
pub const KitShot = struct {
    s: GameScenario,

    pub const zealot = 1;
    pub const marauder = 2;

    pub fn init(attacker: data.UnitProfileId) !KitShot {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        _ = try s.put(0, .zealot, .{ .at = &.{at(1000, 1000)}, .upgrades = &.{.zealous_round} });
        const second: []const Point = &.{ at(1800, 1000), at(1800, 1200) };
        _ = try s.put(1, attacker, .{ .at = second[0..if (attacker == .marauder) 2 else 1] });
        _ = try s.put(0, .zealot, .{ .at = &.{at(1000, 2500)} });
        try s.deal(0, kit_cards);
        try s.activation(.assault, 1);
        return .{ .s = s };
    }

    pub fn fire(shot: *KitShot) !void {
        const hits: []const engine.Event.DieFace = &.{ 6, 6, 6, 6 };
        const count: usize = if (shot.s.unitOf(marauder).models.len == 2) 4 else 2;
        const misses: []const engine.Event.DieFace = &@as([8]engine.Event.DieFace, @splat(1));
        const faces = try std.mem.concat(
            shot.s.arena.allocator(),
            engine.Event.DieFace,
            &.{ hits[0..count], misses },
        );
        try shot.s.forceDice(faces);
        const result = try shot.s.command(1, .{ .ranged_attack = .{
            .unit = marauder,
            .weapon = 0,
            .target = zealot,
        } });
        try expect(result == .accepted);
    }

    pub fn window(shot: *const KitShot) ?engine.Decision.ReactionWindow {
        const top = shot.s.view().decisionTop() orelse return null;
        return if (top == .reaction_window) top.reaction_window else null;
    }

    pub fn damage(shot: *const KitShot) u16 {
        return shot.s.unitOf(zealot).damage;
    }
};

/// What the Zealot takes when the window is declined.
pub fn unreducedDamage(attacker: data.UnitProfileId) !u16 {
    var shot = try KitShot.init(attacker);
    defer shot.s.deinit();
    try shot.fire();
    try expect(shot.window() != null);
    _ = try shot.s.command(0, .decline_reaction);
    return shot.damage();
}
