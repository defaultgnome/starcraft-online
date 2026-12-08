//! Setups more than one Terran ability test file uses.

const std = @import("std");
const data = @import("data");
const engine = @import("engine");
const asking = engine.rules.ask;
const at = GameScenario.at;
const characteristics = engine.rules.characteristics;
const expect = std.testing.expect;
const questions = engine.rules.question;
const GameScenario = engine.GameScenario;
const Point = engine.geometry.Point;

pub const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };
pub const armed_forces: engine.CardState = .{ .card = .{ .faction = .terran_armed_forces } };
pub const dropship: engine.CardState = .{ .card = .{ .tactical = .dropship } };

/// Resource 2, not Unique.
pub const proxy: engine.CardState = .{ .card = .{ .tactical = .barracks_proxy } };

pub const sixes: [24]engine.Event.DieFace = @splat(6);
pub const ones: [24]engine.Event.DieFace = @splat(1);

/// Resource 1.
pub const command_post: engine.CardState = .{ .card = .{ .faction = .terran_armed_forces } };

/// Acropolis: Red enters at the top from 0 to 18 inches and at the bottom from 36 to 54; Blue
/// the other way round. The left and right edges are no one's Entry Edge.
pub const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

/// A 32 mm Base.
pub const radius = 63;

pub const left_edge: engine.EdgeRef = .{ .side = .left, .from = 1000, .to = 2000 };

/// The Unit's Turn, before its action, with `card` and a 2-resource card to pay with.
pub fn beginBoostTurn(
    s: *GameScenario,
    unit: engine.UnitId,
    phase: engine.Phase,
    card: ?data.TacticalCardId,
) !void {
    const player = s.reader().owner(unit);
    const cards = try s.arena.allocator().dupe(engine.CardState, &.{
        .{ .card = .{ .tactical = .barracks_proxy } },
        .{ .card = .{ .tactical = card orelse .barracks_proxy } },
    });
    try s.deal(player, cards);
    try s.phase(1, phase);
    try openTurn(s, unit);
}

pub fn openTurn(s: *GameScenario, unit: engine.UnitId) !void {
    const player = s.reader().owner(unit);
    try s.decide(.{ .activation = .{ .player = player } });
    try s.decide(.{ .unit_turn = .{ .player = player, .unit = unit, .stage = .before_action } });
}

pub fn stats(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: data.WeaponId,
    target: engine.UnitId,
) !characteristics.WeaponStats {
    const reader = s.reader();
    const carried = reader.loadout(attacker);
    const slot = &carried.weapons[carried.slotOf(name).?];
    return characteristics.weapon(&reader, attacker, slot, target);
}

pub fn keyword(
    found: characteristics.WeaponStats,
    kind: std.meta.Tag(@FieldType(engine.Effect.KeywordGrant, "keyword")),
) ?@FieldType(engine.Effect.KeywordGrant, "keyword") {
    for (found.keywords) |held| {
        if (held == kind) return held;
    }
    return null;
}

pub fn precision(found: characteristics.WeaponStats) u8 {
    const held = keyword(found, .precision) orelse return 0;
    return held.precision;
}

pub fn attackWith(
    s: *GameScenario,
    attacker: engine.UnitId,
    name: data.WeaponId,
    target: engine.UnitId,
) !void {
    const reader = s.reader();
    const carried = reader.loadout(attacker);
    // Every die misses.
    try s.forceDice(&@as([16]engine.Event.DieFace, @splat(1)));
    const result = try s.command(reader.owner(attacker), .{ .ranged_attack = .{
        .unit = attacker,
        .weapon = carried.slotOf(name).?,
        .target = target,
    } });
    try expect(result == .accepted);
}

pub fn critical(found: characteristics.WeaponStats) bool {
    return keyword(found, .critical_hit) != null;
}

pub fn beginHeroTurn(s: *GameScenario, unit: engine.UnitId, phase: engine.Phase) !void {
    const player = s.reader().owner(unit);
    try s.activation(phase, player);
    try s.decide(.{ .unit_turn = .{ .player = player, .unit = unit, .stage = .before_action } });
}

pub fn accept(s: *GameScenario, used: GameScenario.Use) !void {
    try expect(try s.use(used) == .accepted);
}

pub fn refusal(s: *GameScenario, used: GameScenario.Use) !engine.Rejection {
    return (try s.use(used)).rejected;
}

pub fn listed(s: *GameScenario, unit: engine.UnitId, ability: data.AbilityId) !bool {
    const usable = try engine.query.usableAbilities(s.arena.allocator(), s.view(), unit);
    for (usable) |option| {
        if (option.ability == ability) return true;
    }
    return false;
}

/// Whether nothing the Unit holds ignores its Disengage penalty.
pub fn penalised(s: *GameScenario, unit: engine.UnitId) bool {
    const reader = s.reader();
    var question: questions.Question = .{ .disengage_penalty = .{ .unit = unit } };
    asking.ask(&reader, unit, &question);
    return !question.disengage_penalty.ignored;
}

pub fn exhausted(s: *const GameScenario, card: usize) bool {
    return s.view().players[0].cards[card].exhausted;
}

pub fn accepted(
    s: *GameScenario,
    player: engine.PlayerId,
    sent: engine.Command,
) ![]const engine.Event {
    const result = try s.command(player, sent);
    if (result == .rejected) return error.CommandRejected;
    return result.accepted;
}

pub fn rolled(events: []const engine.Event, purpose: engine.DicePurpose) usize {
    var count: usize = 0;
    for (events) |event| {
        if (event == .dice_rolled and event.dice_rolled.purpose == purpose) {
            count += event.dice_rolled.results.len;
        }
    }
    return count;
}

pub fn windowOpen(s: *const GameScenario) bool {
    const top = s.view().decisionTop() orelse return false;
    return top == .reaction_window;
}

/// Player 0 on Red, player 1 on Blue, and `player`'s turn to Activate in the Movement Phase.
pub fn begin(s: *GameScenario, player: engine.PlayerId) !void {
    try s.apply(.{ .deployment_set = .acropolis });
    try s.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try s.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    try s.activation(.movement, player);
}

pub fn fromLeft(unit: engine.UnitId, to: Point, enabler: engine.AbilityOwner) engine.Command {
    return .{ .deploy = .{
        .unit = unit,
        .from = at(-radius, 1500),
        .to = to,
        .via = .{ .table_edge = .{ .edge = left_edge, .enabler = enabler } },
    } };
}

/// Terran Armed Forces (1 CP) at index 0, then `tactical`.
pub fn seat(s: *GameScenario, player: engine.PlayerId, tactical: data.TacticalCardId) !void {
    try s.deal(player, &.{
        .{ .card = .{ .faction = .terran_armed_forces } },
        .{ .card = .{ .tactical = tactical } },
    });
}

pub fn movementTurn(s: *GameScenario, player: engine.PlayerId) !void {
    try s.activation(.movement, player);
}

pub fn damaged(s: *GameScenario, unit: engine.UnitId, amount: u16) !void {
    try s.apply(.{ .damage_added = .{ .unit = unit, .amount = amount, .non_lethal = true } });
}

pub fn damageOf(s: *GameScenario, unit: engine.UnitId) u16 {
    return s.unitOf(unit).damage;
}
