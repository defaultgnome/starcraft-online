//! Game tests: auras, detection and the Supply a Unit counts. The abilities here are test-only
//! code on printed ids.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const Question = engine.characteristics.Question;
const abilities = engine.abilities;
const Holder = abilities.Holder;
const Reader = engine.Reader;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

fn allow(_: *const Reader, _: abilities.Use) ?engine.Rejection {
    return null;
}

fn nothing(_: *engine.Ctx, _: abilities.Use) engine.Exec.Error!void {}

fn ctxOf(s: *GameScenario, exec: *engine.Exec, ability: data.AbilityId) engine.Ctx {
    return .{
        .exec = exec,
        .reader = .{ .view = &s.state.public, .arena = s.arena.allocator() },
        .player = 0,
        .ability = ability,
        .resolving_floor = 0,
    };
}

fn scanning(reader: *const Reader, holder: Holder, question: *Question) void {
    if (holder != .token or question.* != .detection) return;
    const token = holder.token;
    const unit = question.detection.unit;
    if (reader.unit(unit).owner == token.owner) return;
    if (reader.tokenWithin(unit, token.id, 600)) question.detection.detected = true;
}

fn rallying(reader: *const Reader, holder: Holder, question: *Question) void {
    if (question.* != .objective_supply or holder != .effect) return;
    const asked = &question.objective_supply;
    if (reader.isEnemy(holder.effect.unit, asked.unit)) return;
    asked.addOnce(.void_prison, 1);
}

/// The Unit whose passive or Effect is asked.
fn holderUnit(holder: Holder) ?engine.UnitId {
    return switch (holder) {
        .token => null,
        .effect => |held| held.unit,
        .owner => |held| switch (held.owner) {
            .unit => |unit| unit,
            .card => null,
        },
    };
}

fn detecting(reader: *const Reader, holder: Holder, question: *Question) void {
    if (question.* != .detection) return;
    const source = holderUnit(holder) orelse return;
    const unit = question.detection.unit;
    if (!reader.isEnemy(source, unit) or !reader.unitWithin(source, unit, 600)) return;
    question.detection.detected = true;
}

fn shielding(reader: *const Reader, holder: Holder, question: *Question) void {
    if (holder != .effect or question.* != .target_keywords) return;
    const source = holder.effect.unit;
    const defender = question.target_keywords.defender;
    if (reader.isEnemy(source, defender) or !reader.unitWithin(source, defender, 400)) return;
    question.target_keywords.addAttackDiceOnce(.guardian_shield, -1);
}

fn commanding(_: *const Reader, holder: Holder, question: *Question) void {
    const source = holderUnit(holder) orelse return;
    const asked = switch (question.*) {
        .objective_supply => |*asked| asked,
        .disengage_supply => |*asked| asked,
        else => return,
    };
    if (asked.unit == source) asked.bonus += 1;
}

fn fighting(reader: *const Reader, holder: Holder, question: *Question) void {
    if (question.* != .objective_supply) return;
    const source = holderUnit(holder) orelse return;
    const unit = question.objective_supply.unit;
    if (reader.isEnemy(source, unit) or !reader.unitWithin(source, unit, 800)) return;
    question.objective_supply.floor = @max(question.objective_supply.floor, 1);
}

fn retreating(_: *const Reader, holder: Holder, question: *Question) void {
    if (holder != .effect or question.* != .disengage_penalty) return;
    if (question.disengage_penalty.unit == holder.effect.unit) {
        question.disengage_penalty.ignored = true;
    }
}

fn auraAbilities(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .detection => .{ .kind = .passive, .aura = true, .answer = detecting },
        .guardian_shield => .{
            .kind = .active,
            .check = allow,
            .resolve = nothing,
            .aura = true,
            .answer = shielding,
        },
        .commander => .{ .kind = .passive, .answer = commanding },
        .scanner_sweep => .{ .kind = .passive, .aura = true, .answer = scanning },
        .void_prison => .{ .kind = .passive, .aura = true, .answer = rallying },
        .freedom_fighters => .{ .kind = .passive, .aura = true, .answer = fighting },
        .tactical_retreat => .{
            .kind = .active,
            .check = allow,
            .resolve = nothing,
            .answer = retreating,
        },
        .stimpack => .{ .kind = .active, .check = allow, .resolve = nothing },
        else => .{ .kind = .passive },
    };
}

fn at(x: i32, y: i32) Point {
    return .{ .x = x, .y = y };
}

fn put(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    position: Point,
) !engine.UnitId {
    const id = try s.unit(owner, profile, 1, &.{});
    try s.place(id, &.{position});
    return id;
}

fn unitOf(s: *GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.state.public.findUnit(id).?;
}

fn setStatus(s: *GameScenario, unit: engine.UnitId, status: engine.StatusKind) !void {
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = status, .on = true } });
}

fn give(s: *GameScenario, unit: engine.UnitId, source: data.AbilityId) !void {
    try s.apply(.{ .effect_added = .{ .unit = unit, .effect = .{
        .source = source,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
}

/// `profile` placed so that the gap to `from`'s Model, which lies to its left, is `gap`.
fn beside(
    s: *GameScenario,
    owner: engine.PlayerId,
    profile: data.UnitProfileId,
    from: engine.UnitId,
    gap: i32,
) !engine.UnitId {
    const id = try s.unit(owner, profile, 1, &.{});
    const other = unitOf(s, from).models[0];
    const radii = other.base.circle.radius + unitOf(s, id).models[0].base.circle.radius;
    try s.place(id, &.{at(other.position.x + radii + gap, other.position.y)});
    return id;
}

fn diceLost(s: *GameScenario, defender: engine.UnitId) i8 {
    var question: Question = .{ .target_keywords = .{ .defender = defender, .attacker = null } };
    engine.characteristics.askWith(auraAbilities, &s.reader(), defender, &question);
    return question.target_keywords.attack_dice;
}

test "an aura Effect reaches a friend 4 inches away, not 4.01, and one name counts once" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const sentry = try put(&s, 0, .sentry, at(1000, 1000));
    try give(&s, sentry, .guardian_shield);
    const near = try beside(&s, 0, .zealot, sentry, 400);
    try expectEqual(-1, diceLost(&s, near));
    try expectEqual(-1, diceLost(&s, sentry));
    const far = try beside(&s, 0, .zealot, sentry, 401);
    try expectEqual(0, diceLost(&s, far));
    const second = try put(&s, 0, .sentry, at(1000, 1200));
    try give(&s, second, .guardian_shield);
    try expectEqual(-1, diceLost(&s, near));
}

/// A HIDDEN enemy Stalker `gap` from a Raven whose player is to activate.
fn watched(s: *GameScenario, gap: i32) !struct { raven: engine.UnitId, stalker: engine.UnitId } {
    const raven = try put(s, 0, .raven, at(1000, 1000));
    const stalker = try beside(s, 1, .stalker, raven, gap);
    try setStatus(s, stalker, .hidden);
    s.state.public.players[1].cards = &.{.{ .card = .{ .faction = .nerazim } }};
    try s.decide(.{ .activation = .{ .player = 0 } });
    return .{ .raven = raven, .stalker = stalker };
}

test "R-109 detection takes HIDDEN at 6 inches as an Action starts, and a Reaction hears it" {
    engine.notify.test_lookup = &auraAbilities;
    defer engine.notify.test_lookup = null;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const found = try watched(&s, 600);
    const held = try s.command(0, .{ .hold = .{ .unit = found.raven } });
    try expect(held == .accepted);
    try expect(!unitOf(&s, found.stalker).statuses.hidden);
    const window = s.state.public.decisionTop().?.reaction_window;
    try expectEqual(1, window.player);
    try expectEqual(.hidden_lost, @as(engine.TriggerKind, window.trigger));
}

test "R-109 detection does not reach 6.01 inches" {
    engine.notify.test_lookup = &auraAbilities;
    defer engine.notify.test_lookup = null;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const found = try watched(&s, 601);
    try expect((try s.command(0, .{ .hold = .{ .unit = found.raven } })) == .accepted);
    try expect(unitOf(&s, found.stalker).statuses.hidden);
}

test "R-109 detection checks as an ability ends, and BURROWED stays" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, at(1000, 1000));
    const marine = try put(&s, 0, .marine, at(1000, 2000));
    const roach = try beside(&s, 1, .roach, raven, 300);
    try setStatus(&s, roach, .burrowed);
    try setStatus(&s, roach, .hidden);
    s.state.public.players[0].cards = &.{.{ .card = .{ .faction = .terran_armed_forces } }};
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = marine, .stage = .before_action } });
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try expectEqual(null, try engine.use.useWith(auraAbilities, &exec, .{
        .unit = marine,
        .owner = .{ .unit = marine },
        .ability = .stimpack,
        .targets = &.{},
        .payment = &.{0},
    }));
    try expect(!unitOf(&s, roach).statuses.hidden);
    try expect(unitOf(&s, roach).statuses.burrowed);
}

test "R-109 a BURROWED Unit given HIDDEN at Round start loses it again within 6 inches" {
    engine.notify.test_lookup = &auraAbilities;
    defer engine.notify.test_lookup = null;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, at(1000, 1000));
    const near = try beside(&s, 1, .roach, raven, 300);
    const far = try put(&s, 1, .roach, at(3000, 2500));
    try setStatus(&s, near, .burrowed);
    try setStatus(&s, far, .burrowed);
    try s.phase(1, .combat);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect((try s.command(0, .pass)) == .accepted);
    try expectEqual(2, s.state.public.round);
    try expect(!unitOf(&s, near).statuses.hidden);
    try expect(unitOf(&s, far).statuses.hidden);
}

test "R-109 HIDDEN gained again after detection is held besides an older grant" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalker = try put(&s, 0, .stalker, at(1000, 1000));
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    var ctx = ctxOf(&s, &exec, .path_of_shadows);
    try ctx.addEffect(stalker, .{
        .source = .path_of_shadows,
        .kind = .{ .status_grant = .hidden },
    });
    try s.apply(.{ .status_changed = .{ .unit = stalker, .status = .hidden, .on = false } });
    try ctx.addStatus(stalker, .hidden);
    try ctx.removeEffect(stalker, .path_of_shadows);
    try expect(unitOf(&s, stalker).statuses.hidden);
}

/// A Marker at `at`, contested by whoever stands by it.
fn markerAt(s: *GameScenario, position: Point) !void {
    try s.apply(.{ .marker_changed = .{
        .marker = 0,
        .value = .{ .on_battlefield = true, .position = position },
    } });
}

fn contested(s: *GameScenario) ![2]u16 {
    return engine.scoring.markerControl(&s.reader(), 0).supply;
}

test "R-112 the floor of 1 comes after every +1, and reaches 8 inches" {
    engine.notify.test_lookup = &auraAbilities;
    defer engine.notify.test_lookup = null;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, at(2000, 1500));
    try markerAt(&s, at(2150, 1500));
    // One Marine has Supply 0.
    try expectEqual(0, (try contested(&s))[0]);
    const raynor = try beside(&s, 0, .jim_raynor, marine, 801);
    try expectEqual(0, (try contested(&s))[0]);
    var near = unitOf(&s, raynor).*;
    const models = try s.arena.allocator().dupe(engine.Model, near.models);
    models[0].position.x -= 1;
    near.models = models;
    try s.apply(.{ .unit_deployed = near });
    try expectEqual(1, (try contested(&s))[0]);
}

test "Commander adds 1 for Markers and for the Disengage check" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raynor = try put(&s, 0, .jim_raynor, at(2000, 1500));
    try markerAt(&s, at(2150, 1500));
    const printed = engine.supply.currentSupply(&s.reader(), raynor);
    try expectEqual(printed, (try contested(&s))[0]);
    // An enemy of the same Supply in Engagement Range.
    _ = try beside(&s, 1, .jim_raynor, raynor, 50);
    engine.notify.test_lookup = &auraAbilities;
    defer engine.notify.test_lookup = null;
    try expectEqual(printed + 1, (try contested(&s))[0]);
    // Both have Commander.
    try expect(!engine.supply.tacticalMass(&s.reader(), raynor));
}

test "an Effect that ignores the Disengage penalty lets a disengaged Unit charge" {
    engine.notify.test_lookup = &auraAbilities;
    defer engine.notify.test_lookup = null;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, at(1000, 1000));
    try s.apply(.{ .disengaged = .{ .unit = marine, .penalty = true } });
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    const penalised = engine.legalActions(&s.state.public, marine);
    try expect(std.mem.findScalar(engine.ActionKind, penalised, .charge) == null);
    try give(&s, marine, .tactical_retreat);
    const freed = engine.legalActions(&s.state.public, marine);
    try expect(std.mem.findScalar(engine.ActionKind, freed, .charge) != null);
}

/// The final Round's Scoring Phase, reached by a Pass in its Combat Phase.
fn finalScore(s: *GameScenario) !void {
    try s.apply(.{ .mission_set = .frontlines });
    // No Marker, so only Supply and the wipeout score.
    for (0..s.state.public.markers.len) |index| {
        try s.apply(.{ .marker_changed = .{
            .marker = @intCast(index),
            .value = .{ .on_battlefield = false },
        } });
    }
    try s.phase(5, .combat);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect((try s.command(0, .pass)) == .accepted);
}

test "Summoned Units in Reserves give no Victory Points at the Final Score" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try put(&s, 0, .marine, at(200, 200));
    _ = try put(&s, 1, .marine, at(4200, 200));
    const reserve = try s.unit(1, .roach, 3, &.{});
    const units = try s.arena.allocator().dupe(engine.Unit, s.state.public.units);
    units[reserve - 1].model_count_starting = 3;
    units[reserve - 1].summoned_by = 2;
    s.state.public.units = units;
    try finalScore(&s);
    try expectEqual(0, s.state.public.players[0].victory_points);
}

test "R-137 Summoned Units still save their side from a wipeout in the final Round" {
    for ([_]bool{ true, false }) |on_battlefield| {
        var s = GameScenario.init(open_ground);
        defer s.deinit();
        _ = try put(&s, 0, .marine, at(200, 200));
        const summoned = if (on_battlefield)
            try put(&s, 1, .roach, at(4200, 200))
        else
            try s.unit(1, .roach, 1, &.{});
        const units = try s.arena.allocator().dupe(engine.Unit, s.state.public.units);
        units[summoned - 1].summoned_by = 1;
        s.state.public.units = units;
        try finalScore(&s);
        try expect(s.state.public.players[0].victory_points < 10);
    }
}

test "Artefact Hunt's outmassed check counts Current Supply Value, not objective Supply" {
    engine.notify.test_lookup = &auraAbilities;
    defer engine.notify.test_lookup = null;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.apply(.{ .mission_set = .artefact_hunt });
    const carrier = try s.unit(0, .marine, 1, &.{});
    try s.place(carrier, &.{at(2000, 1500)});
    const enemy = try beside(&s, 1, .marine, carrier, 50);
    try give(&s, enemy, .commander);
    try s.apply(.{ .marker_changed = .{ .marker = 0, .value = .{ .on_battlefield = false } } });
    try s.apply(.{ .marker_carried = .{ .unit = carrier, .marker = 0 } });
    try s.phase(2, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try expect((try s.command(0, .pass)) == .accepted);
    try expectEqual(0, unitOf(&s, carrier).carrying_marker.?);
}

test "two aura sources of one name add to a Unit's Supply once" {
    engine.notify.test_lookup = &auraAbilities;
    defer engine.notify.test_lookup = null;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marine = try put(&s, 0, .marine, at(2000, 1500));
    try markerAt(&s, at(2150, 1500));
    for ([_]i32{ 1000, 2000 }) |y| {
        const source = try put(&s, 0, .sentry, at(500, y));
        try give(&s, source, .void_prison);
    }
    // The Marine's Supply is 0, and the Sentries are away from the Marker.
    try expectEqual(1, (try contested(&s))[0]);
    try expectEqual(1, engine.supply.objectiveSupply(&s.reader(), marine, 0));
}

/// A token of player 0 at `position`, as an ability of theirs would place it.
fn placeToken(s: *GameScenario, ability: data.AbilityId, position: Point) !void {
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    var ctx = ctxOf(s, &exec, ability);
    try ctx.addToken(.{
        .id = 1,
        .kind = .faction_indicator,
        .owner = 0,
        .from_unit = null,
        .circle = .{ .centre = position, .radius = 50 },
    });
}

test "a token answers its ability's aura for as long as it lies there" {
    engine.notify.test_lookup = &auraAbilities;
    defer engine.notify.test_lookup = null;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const near = try put(&s, 1, .stalker, at(1500, 1000));
    const far = try put(&s, 1, .stalker, at(3500, 1000));
    try placeToken(&s, .scanner_sweep, at(1000, 1000));
    try expectEqual(.scanner_sweep, s.state.public.tokens[0].ability.?);
    try expect(detected(&s, near));
    try expect(!detected(&s, far));
    try s.apply(.{ .token_removed = .{ .id = 1 } });
    try expect(!detected(&s, near));
}

fn detected(s: *GameScenario, unit: engine.UnitId) bool {
    var question: Question = .{ .detection = .{ .unit = unit } };
    engine.characteristics.askWith(auraAbilities, &s.reader(), unit, &question);
    return question.detection.detected;
}

var hidden_as_resolving: ?bool = null;
var watched_unit: engine.UnitId = 0;

fn looking(ctx: *engine.Ctx, _: abilities.Use) engine.Exec.Error!void {
    hidden_as_resolving = ctx.reader.hasStatus(watched_unit, .hidden);
}

fn lookingAbilities(id: data.AbilityId) abilities.Ability {
    if (id != .stimpack) return auraAbilities(id);
    return .{ .kind = .active, .check = allow, .resolve = looking };
}

test "R-109 detection checks as an ability starts, before it resolves" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const raven = try put(&s, 0, .raven, at(1000, 1000));
    const marine = try put(&s, 0, .marine, at(1000, 2000));
    watched_unit = try beside(&s, 1, .roach, raven, 300);
    try setStatus(&s, watched_unit, .hidden);
    s.state.public.players[0].cards = &.{.{ .card = .{ .faction = .terran_armed_forces } }};
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = marine, .stage = .before_action } });
    var exec: engine.Exec = .{ .arena = s.arena.allocator(), .state = &s.state };
    try expectEqual(null, try engine.use.useWith(lookingAbilities, &exec, .{
        .unit = marine,
        .owner = .{ .unit = marine },
        .ability = .stimpack,
        .targets = &.{},
        .payment = &.{0},
    }));
    try expectEqual(false, hidden_as_resolving.?);
}
