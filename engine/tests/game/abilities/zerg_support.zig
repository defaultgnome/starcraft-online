//! Setups more than one Zerg ability test file uses.
//!
//! No token has a size in the data yet (#22, D13), so tests of what a token does set it with an
//! event.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const at = GameScenario.at;
const expect = std.testing.expect;
const ravager_radius = engine.geometry.baseRadiusFromMillimetres(50);
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;
const Question = engine.rules.question.Question;
const WeaponStats = engine.rules.characteristics.WeaponStats;

pub const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Card 0 pays; the others own the abilities under test.
pub const claws_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .zerg_swarm } },
    .{ .card = .{ .tactical = .lair } },
    .{ .card = .{ .tactical = .spawning_pool } },
    .{ .card = .{ .tactical = .hydralisk_den } },
    .{ .card = .{ .faction = .zagaras_swarm } },
    .{ .card = .{ .tactical = .evolution_chamber } },
};

pub const swarm = 0;

/// A Roach's 32 mm Base and the Ravager's 50 mm Base.
pub const roach_radius = 63;

pub const morph_cocoon = 0;

/// In Base contact with a Roach at (2000, 1500), on its left.
pub const beside = at(2000 - roach_radius - ravager_radius, 1500);

/// Card 0 pays; the others own the abilities under test.
pub const speed_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .zerg_swarm } },
    .{ .card = .{ .tactical = .evolution_chamber } },
    .{ .card = .{ .tactical = .overseer } },
    .{ .card = .{ .creep = .malignant_creep } },
};

pub const speed_chamber = 1;
pub const token_radius = 50;

/// Card 0 pays; the others own the abilities under test.
pub const bile_cards: []const engine.CardState = &.{
    .{ .card = .{ .faction = .zerg_swarm } },
    .{ .card = .{ .tactical = .defiler_mound } },
    .{ .card = .{ .tactical = .cocoon } },
    .{ .card = .{ .tactical = .overseer } },
    // Its Living Glob of Tissue gives Creep Tumors STAY IN PLAY and DISPLACEMENT (R-148).
    .{ .card = .{ .creep = .accelerating_creep } },
};

pub fn beginClawsTurn(s: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    try s.deal(0, claws_cards);
    try s.activation(phase, player);
}

/// The stats of the Unit's first weapon of `phase` against `target`.
pub fn statsOf(
    s: *GameScenario,
    attacker: engine.UnitId,
    phase: engine.Phase,
    target: engine.UnitId,
) !WeaponStats {
    const reader = s.reader();
    const loadout = reader.loadout(attacker);
    for (loadout.slots()) |*slot| {
        if (!std.mem.eql(u8, @tagName(slot.weapon.phase), @tagName(phase))) continue;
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

/// Player 1 attacks player 0's Unit 1. Roaches stand by as Unit 3, so that the Phase does not
/// end with the attack.
pub const Attacked = struct {
    s: GameScenario,

    pub const victim = 1;
    pub const attacker = 2;

    pub fn init(
        phase: engine.Phase,
        profile: data.UnitProfileId,
        upgrades: []const data.UpgradeId,
        enemy: data.UnitProfileId,
    ) !Attacked {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        _ = try s.put(0, profile, .{ .at = &.{at(1000, 1000)}, .upgrades = upgrades });
        const x: i32 = if (phase == .combat) 1150 else 1700;
        _ = try s.put(1, enemy, .{ .at = &.{at(x, 1000)} });
        _ = try s.put(0, .roach, .{ .at = &.{at(1000, 2500)} });
        try beginClawsTurn(&s, phase, 1);
        return .{ .s = s };
    }

    /// Leaves player 0 only this card, so that no other card's Reaction opens a window. The
    /// Faction Card of `zerg_cards` also pays.
    pub fn hold(a: *Attacked, card: u8) !void {
        try a.s.deal(0, claws_cards[card..][0..1]);
    }

    /// Every die to hit succeeds and every later one fails.
    pub fn forceHits(a: *Attacked, hit_count: usize) !void {
        const faces = try a.s.arena.allocator().alloc(engine.Event.DieFace, 40);
        @memset(faces[0..hit_count], 6);
        @memset(faces[hit_count..], 1);
        try a.s.forceDice(faces);
    }

    pub fn attack(a: *Attacked, weapon: u8) !engine.StepResult {
        const sent: engine.Command = if (a.s.view().phase == .combat)
            .{ .close_combat_attack = .{ .unit = attacker, .target = victim, .weapon = weapon } }
        else
            .{ .ranged_attack = .{ .unit = attacker, .target = victim, .weapon = weapon } };
        const result = try a.s.command(1, sent);
        try expect(result == .accepted);
        return result;
    }

    pub fn window(a: *const Attacked) ?engine.Decision.ReactionWindow {
        const top = a.s.view().decisionTop() orelse return null;
        return if (top == .reaction_window) top.reaction_window else null;
    }

    pub fn react(
        a: *Attacked,
        unit: engine.UnitId,
        ability: data.AbilityId,
        payment: []const engine.CardIndex,
    ) !engine.StepResult {
        return a.s.command(0, .{ .react = .{
            .unit = unit,
            .ability = ability,
            .payment = payment,
        } });
    }

    pub fn decline(a: *Attacked) !engine.StepResult {
        return a.s.command(0, .decline_reaction);
    }

    pub fn damage(a: *const Attacked) u16 {
        return a.s.unitOf(victim).damage;
    }
};

/// Player 0 holds the Cocoon card and has the Movement turn; an enemy Marine stands far off.
pub fn beginCocoonTurn(s: *GameScenario) !void {
    _ = try s.put(1, .marine, .{ .at = &.{at(4000, 2800)} });
    try s.deal(0, &.{.{ .card = .{ .tactical = .cocoon } }});
    try s.activation(.movement, 0);
}

pub fn morph(
    s: *GameScenario,
    unit: engine.UnitId,
    model: engine.ModelIndex,
    to: Point,
) !engine.StepResult {
    return s.command(0, .{ .use_ability = .{
        .unit = unit,
        .owner = .{ .card = morph_cocoon },
        .ability = .ravager_morph,
        .targets = &.{.{ .model = .{ .unit = unit, .model = model } }},
        .path = .{ .to = to },
        .payment = &.{},
    } });
}

pub fn expectAccepted(result: engine.StepResult) !void {
    switch (result) {
        .accepted => {},
        .rejected => |why| {
            std.debug.print("refused: {t}\n", .{why});
            return error.TestUnexpectedResult;
        },
    }
}

pub fn listed(s: *GameScenario, unit: engine.UnitId) !bool {
    const view = s.view();
    for (try engine.query.usableAbilities(s.arena.allocator(), view, unit)) |option| {
        if (option.ability == .ravager_morph) return true;
    }
    return false;
}

pub fn beginSpeedTurn(s: *GameScenario, phase: engine.Phase) !void {
    try s.deal(0, speed_cards);
    try s.activation(phase, 0);
}

pub fn useOwn(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !void {
    try expect((try s.use(.{
        .unit = unit,
        .ability = ability,
        .payment = &.{swarm},
    })) == .accepted);
}

pub const Charge = struct { charger: engine.UnitId, target: engine.UnitId };

/// A two-Model charger and a Marauder 5 inches ahead, in the Assault Phase.
pub fn charging(s: *GameScenario, profile: data.UnitProfileId) !Charge {
    const charger = try s.put(0, profile, .{ .at = &.{ at(1000, 1000), at(860, 1000) } });
    const target = try s.put(1, .marauder, .{ .at = &.{at(1500, 1000)} });
    try beginSpeedTurn(s, .assault);
    return .{ .charger = charger, .target = target };
}

pub fn declare(s: *GameScenario, charge: Charge, dice: []const engine.Event.DieFace) !void {
    try s.forceDice(dice);
    const declared = try s.command(0, .{ .declare_charge = .{
        .unit = charge.charger,
        .targets = &.{charge.target},
    } });
    try expect(declared == .accepted);
}

/// The Charge Roll Distance the charger is asked to move.
pub fn distance(s: *GameScenario) u32 {
    return s.view().decisionTop().?.charge_move.distance;
}

pub fn impactModifier(s: *GameScenario, charge: Charge) i16 {
    const reader = s.reader();
    var question: Question = .{ .impact = .{
        .attacker = charge.charger,
        .target = charge.target,
    } };
    engine.rules.ask.ask(&reader, charge.charger, &question);
    return question.impact.hit.modifier;
}

pub fn moveRules(s: *GameScenario, unit: engine.UnitId) engine.rules.question.MovementRules {
    const reader = s.reader();
    var question: Question = .{ .movement_rules = .{ .unit = unit } };
    engine.rules.ask.ask(&reader, unit, &question);
    return question.movement_rules;
}

pub fn forceField(s: *GameScenario, centre: Point) !void {
    try s.apply(.{ .token_added = .{
        .id = 1,
        .kind = .force_field,
        .owner = 1,
        .from_unit = null,
        .circle = .{ .centre = centre, .radius = 100 },
    } });
}

pub fn move(s: *GameScenario, unit: engine.UnitId, to: Point) !engine.StepResult {
    return s.command(0, .{ .move = .{ .unit = unit, .to = to } });
}

pub fn beginBileTurn(s: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    try s.deal(0, bile_cards);
    try s.activation(phase, player);
}

pub fn setToken(
    s: *GameScenario,
    kind: engine.Token.Kind,
    ability: data.AbilityId,
    owner: engine.PlayerId,
    from: ?engine.UnitId,
    centre: Point,
) !u16 {
    const id = s.view().token_id_next;
    try s.apply(.{ .token_added = .{
        .id = id,
        .kind = kind,
        .owner = owner,
        .from_unit = from,
        .circle = .{ .centre = centre, .radius = token_radius },
        .ability = ability,
        .survives_destruction = kind == .corrosive_bile,
    } });
    return id;
}

pub fn rolls(events: []const engine.Event, purpose: engine.DicePurpose) struct {
    dice: usize,
    target_number: ?u4,
} {
    var dice: usize = 0;
    var target_number: ?u4 = null;
    for (events) |event| {
        if (event != .dice_rolled or event.dice_rolled.purpose != purpose) continue;
        dice += event.dice_rolled.results.len;
        target_number = event.dice_rolled.target_number;
    }
    return .{ .dice = dice, .target_number = target_number };
}

/// A Unit that started with `starting` Models and has the ones at `positions` left.
pub fn thinned(
    s: *GameScenario,
    profile: data.UnitProfileId,
    starting: u8,
    positions: []const Point,
) !engine.UnitId {
    const id = try s.put(0, profile, .{ .at = positions });
    var changed = s.unitOf(id).*;
    changed.model_count_starting = starting;
    try s.replaceUnit(changed);
    return id;
}

/// A Base radius, in 1/100 inch.
pub fn radius(profile: data.UnitProfileId) i32 {
    const card = &data.units[@backingInt(profile)];
    return engine.base_size.baseOf(card).reach();
}

/// Player 0's turn to activate, holding the Zerg Swarm (index 0) and two Tactical Cards.
pub fn beginKitTurn(s: *GameScenario, phase: engine.Phase, second: data.TacticalCardId) !void {
    try s.deal(0, &.{
        .{ .card = .{ .faction = .zerg_swarm } },
        .{ .card = .{ .tactical = second } },
        .{ .card = .{ .tactical = .hatchery } },
    });
    try s.activation(phase, 0);
}

pub fn statuses(s: *GameScenario, unit: engine.UnitId) engine.Statuses {
    return s.unitOf(unit).statuses;
}

/// The Rejection of a use of an ability, or null when it was accepted.
pub fn refusedBy(s: *GameScenario, used: GameScenario.Use) !?engine.Rejection {
    return switch (try s.use(used)) {
        .accepted => null,
        .rejected => |why| why,
    };
}

pub fn burrowed(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = .burrowed, .on = true } });
}

/// The weapon of this name as the Unit carries it with `upgrade`.
pub fn carried(
    profile: data.UnitProfileId,
    upgrade: data.UpgradeId,
    name: data.WeaponId,
) engine.rules.loadout.WeaponSlot {
    const card = &data.units[@backingInt(profile)];
    const held = engine.rules.loadout.loadout(card, &.{upgrade}, 1);
    return held.slots()[held.slotOf(name).?];
}

pub fn added(slot: engine.rules.loadout.WeaponSlot) []const @TypeOf(slot.keywords_added[0]) {
    return slot.keywords_added[0..slot.keywords_added_count];
}
