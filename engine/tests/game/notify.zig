//! Game tests: the abilities a Trigger runs, with test-only code on printed abilities.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const Point = engine.geometry.Point;
const abilities = engine.abilities;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// Engineering Bay prints Infantry Armor.
const engineering_bay: engine.CardState = .{ .card = .{ .tactical = .engineering_bay } };

/// Who ran an `on`, in order. Bounded: no test hears more.
const Heard = struct {
    ability: data.AbilityId,
    owner: engine.AbilityOwner,
    carrier: ?engine.UnitId,
};
var heard_buffer: [16]Heard = undefined;
var heard_count: usize = 0;

fn heard() []const Heard {
    return heard_buffer[0..heard_count];
}

fn record(_: *engine.Ctx, occasion: abilities.Occasion) engine.Ctx.Error!void {
    heard_buffer[heard_count] = .{
        .ability = occasion.ability,
        .owner = occasion.owner,
        .carrier = occasion.carrier,
    };
    heard_count += 1;
}

/// Regeneration (Roach), Infantry Armor (Engineering Bay) and Feedback, as an Effect's source,
/// listen for the Triggers of these tests.
fn listening(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .regeneration, .infantry_armor, .feedback => .{
            .kind = .passive,
            .triggers = &.{ .activation_started, .charge_succeeded, .phase_ending },
            .on = record,
        },
        else => abilities.ability(id),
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

fn execOf(s: *GameScenario) engine.Exec {
    return engine.Exec.init(s.arena.allocator(), &s.state);
}

fn expectHeard(expected: []const Heard) !void {
    try expectEqual(expected.len, heard().len);
    for (expected, heard()) |want, got| {
        try expectEqual(want.ability, got.ability);
        try expect(std.meta.eql(want.owner, got.owner));
        try expectEqual(want.carrier, got.carrier);
    }
}

test "R-098 passives hear a Trigger: the Active Player's first, cards, Units by id, Effects" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const theirs = try put(&s, 1, .roach, at(3000, 1000));
    const mine = try put(&s, 0, .roach, at(1000, 1000));
    // In Reserves, so its Regeneration is not in effect.
    _ = try s.unit(0, .roach, 1, &.{});
    s.state.public.players[0].cards = &.{engineering_bay};
    s.state.public.players[1].cards = &.{engineering_bay};
    // Player 0's High Templar is gone; the Feedback it left on player 1's Roach is player 0's.
    try s.apply(.{ .effect_added = .{ .unit = theirs, .effect = .{
        .source = .feedback,
        .from_unit = mine,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    s.state.public.active_player = 0;
    heard_count = 0;
    var exec = execOf(&s);
    const started: engine.Trigger = .{ .activation_started = .{ .unit = mine } };
    exec.state.lookup = &listening;
    try engine.notify.notify(&exec, started);
    try expectHeard(&.{
        .{ .ability = .infantry_armor, .owner = .{ .card = 0 }, .carrier = null },
        .{ .ability = .regeneration, .owner = .{ .unit = mine }, .carrier = null },
        .{ .ability = .feedback, .owner = .{ .unit = mine }, .carrier = theirs },
        .{ .ability = .infantry_armor, .owner = .{ .card = 0 }, .carrier = null },
        .{ .ability = .regeneration, .owner = .{ .unit = theirs }, .carrier = null },
    });

    // Outside an Activation, the First Player Marker's holder goes first (8.9.4 for a Phase).
    s.state.public.active_player = null;
    s.state.public.first_player = 1;
    heard_count = 0;
    const ending: engine.Trigger = .{ .phase_ending = .{ .round = 1, .phase = .movement } };
    exec.state.lookup = &listening;
    try engine.notify.notify(&exec, ending);
    try expectEqual(5, heard().len);
    try expectEqual(theirs, heard()[1].owner.unit);
    try expectEqual(mine, heard()[3].owner.unit);
}

test "a card passive hears a successful Charge" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try put(&s, 0, .marine, at(1000, 1000));
    const target = try put(&s, 1, .marine, at(1300, 1000));
    s.state.public.players[0].cards = &.{engineering_bay};
    heard_count = 0;
    var exec = execOf(&s);
    const charged: engine.Trigger = .{ .charge_succeeded = .{
        .unit = roaches,
        .targets = &.{target},
    } };
    exec.state.lookup = &listening;
    try engine.notify.notify(&exec, charged);
    try expectHeard(&.{.{ .ability = .infantry_armor, .owner = .{ .card = 0 }, .carrier = null }});
}

// Regeneration: "When this Unit becomes Activated, if it has the Burrowed Status, resolve the
// HEAL (2) effect."

fn regenerate(ctx: *engine.Ctx, occasion: abilities.Occasion) engine.Ctx.Error!void {
    const unit = occasion.owner.unit;
    if (occasion.trigger.activation_started.unit != unit) return;
    if (!ctx.reader.hasStatus(unit, .burrowed)) return;
    try ctx.heal(unit, 2);
}

fn regenerating(id: data.AbilityId) abilities.Ability {
    if (id != .regeneration) return abilities.ability(id);
    return .{ .kind = .passive, .triggers = &.{.activation_started}, .on = regenerate };
}

test "a Regeneration-style passive heals its Unit as it is Activated" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const activated = try put(&s, 0, .roach, at(1000, 1000));
    const waiting = try put(&s, 0, .roach, at(2000, 1000));
    for ([_]engine.UnitId{ activated, waiting }) |unit| {
        try s.apply(.{ .damage_added = .{ .unit = unit, .amount = 3, .non_lethal = false } });
        try s.apply(.{ .status_changed = .{ .unit = unit, .status = .burrowed, .on = true } });
    }
    var exec = execOf(&s);
    const started: engine.Trigger = .{ .activation_started = .{ .unit = activated } };
    exec.state.lookup = &regenerating;
    try engine.notify.notify(&exec, started);
    try expectEqual(1, s.state.public.findUnit(activated).?.damage);
    try expectEqual(3, s.state.public.findUnit(waiting).?.damage);
}

// Feedback-style: an Effect a High Templar leaves on an enemy deals NON-LETHAL DAMAGE (1)
// whenever the carrier resolves an ability, except one a card grants (R-119).

fn feedBack(ctx: *engine.Ctx, occasion: abilities.Occasion) engine.Ctx.Error!void {
    const resolved = occasion.trigger.ability_resolved;
    if (resolved.from_card or resolved.unit != occasion.carrier) return;
    try ctx.nonLethalDamage(occasion.carrier.?, 1);
}

fn allow(_: *const engine.Reader, _: abilities.Use) ?engine.Rejection {
    return null;
}

fn nothing(_: *engine.Ctx, _: abilities.Use) engine.Ctx.Error!void {}

fn feedingBack(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .feedback => .{ .kind = .passive, .triggers = &.{.ability_resolved}, .on = feedBack },
        .stimpack, .infantry_armor => .{ .kind = .active, .check = allow, .resolve = nothing },
        else => abilities.ability(id),
    };
}

test "an Effect's source hears its carrier resolve an ability, not a card's" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try put(&s, 0, .high_templar, at(1000, 1000));
    const marines = try put(&s, 1, .marine, at(2000, 1000));
    s.state.public.players[1].cards = &.{engineering_bay};
    try s.apply(.{ .effect_added = .{ .unit = marines, .effect = .{
        .source = .feedback,
        .from_unit = templar,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    var exec = execOf(&s);
    var use: abilities.Use = .{
        .player = 1,
        .owner = .{ .unit = marines },
        .ability = .stimpack,
        .acting_unit = marines,
        .targets = &.{},
    };
    exec.state.lookup = &feedingBack;
    try expectEqual(null, try engine.use.payAndResolve(
        &exec,
        use,
        marines,
        &.{},
        &.{},
    ));
    try expectEqual(1, s.state.public.findUnit(marines).?.damage);
    use.owner = .{ .card = 0 };
    use.ability = .infantry_armor;
    exec.state.lookup = &feedingBack;
    try expectEqual(null, try engine.use.payAndResolve(
        &exec,
        use,
        marines,
        &.{},
        &.{},
    ));
    try expectEqual(1, s.state.public.findUnit(marines).?.damage);
}

// An `on` that asks: Regeneration heals by the option picked.

fn askHowMuch(ctx: *engine.Ctx, occasion: abilities.Occasion) engine.Ctx.Error!void {
    try ctx.choose(.{ .player = occasion.player, .option_count = 3, .default = 0 }, healPicked);
}

/// Heals only if the Trigger came back with the answer.
fn healPicked(ctx: *engine.Ctx, waiting: engine.Ctx.Waiting, option: u8) engine.Ctx.Error!void {
    if (waiting.trigger.? != .activation_started) return;
    try ctx.heal(waiting.owner.unit, option);
}

fn asking(id: data.AbilityId) abilities.Ability {
    if (id != .regeneration) return abilities.ability(id);
    return .{
        .kind = .passive,
        .triggers = &.{.activation_started},
        .on = askHowMuch,
    };
}

test "a Choice asked from an `on` resumes the ability with the answer" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try put(&s, 0, .roach, at(1000, 1000));
    try s.apply(.{ .damage_added = .{ .unit = roaches, .amount = 3, .non_lethal = false } });
    var exec = execOf(&s);
    const started: engine.Trigger = .{ .activation_started = .{ .unit = roaches } };
    exec.state.lookup = &asking;
    try engine.notify.notify(&exec, started);
    try expectEqual(3, s.state.public.decisionTop().?.choice.option_count);
    exec.state.lookup = &asking;
    try expectEqual(.wrong_decision, (try engine.use.handleChoose(&exec, 0, 3)).?);
    exec.state.lookup = &asking;
    try expectEqual(null, try engine.use.handleChoose(&exec, 0, 2));
    try expectEqual(1, s.state.public.findUnit(roaches).?.damage);
    try expectEqual(0, s.state.resolving.len);
}

/// Path of Shadows: HIDDEN until the Unit performs another action.
const shadows: engine.Effect = .{
    .source = .path_of_shadows,
    .kind = .{ .status_grant = .hidden },
    .expires = .until_action,
};

fn shadowed(s: *GameScenario, unit: engine.UnitId) !void {
    try s.apply(.{ .effect_added = .{ .unit = unit, .effect = shadows } });
    try s.apply(.{ .status_changed = .{ .unit = unit, .status = .hidden, .on = true } });
}

test "R-100 Path of Shadows ends when its Unit declares an action, Hold included (FAQ)" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const stalkers = try put(&s, 0, .stalker, at(1000, 1000));
    const others = try put(&s, 0, .stalker, at(1000, 2000));
    _ = try put(&s, 1, .marine, at(3500, 2500));
    try shadowed(&s, stalkers);
    try shadowed(&s, others);
    try s.decide(.{ .activation = .{ .player = 0 } });
    _ = (try s.command(0, .{ .hold = .{ .unit = stalkers } })).accepted;
    const held = s.state.public.findUnit(stalkers).?;
    try expectEqual(0, held.effects.len);
    try expect(!held.statuses.hidden);
    // Passing is not an action (FAQ); the other Unit never acted.
    const other = s.state.public.findUnit(others).?;
    try expectEqual(1, other.effects.len);
    try expect(other.statuses.hidden);
}

test "a Status grant that ends with the Phase takes its Status, one to the Round's end stays" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const phased = try put(&s, 0, .stalker, at(1000, 1000));
    const lasting = try put(&s, 1, .stalker, at(3000, 1000));
    var effect = shadows;
    effect.expires = .end_of_phase;
    try s.apply(.{ .effect_added = .{ .unit = phased, .effect = effect } });
    try s.apply(.{ .status_changed = .{ .unit = phased, .status = .hidden, .on = true } });
    effect.expires = .end_of_round;
    try s.apply(.{ .effect_added = .{ .unit = lasting, .effect = effect } });
    try s.apply(.{ .status_changed = .{ .unit = lasting, .status = .hidden, .on = true } });
    try s.decide(.{ .activation = .{ .player = 0 } });
    _ = (try s.command(0, .pass)).accepted;
    _ = (try s.command(1, .pass)).accepted;
    try expectEqual(.assault, s.state.public.phase);
    try expect(!s.state.public.findUnit(phased).?.statuses.hidden);
    try expect(s.state.public.findUnit(lasting).?.statuses.hidden);
}

// An ability that asks for its targets after it is used.

var answered: ?engine.Command.AbilityInput = null;

fn askTargets(ctx: *engine.Ctx, use: abilities.Use) engine.Ctx.Error!void {
    try ctx.askInput(.{ .player = use.player, .kind = .targets }, rememberAnswer);
}

fn rememberAnswer(
    _: *engine.Ctx,
    _: engine.Ctx.Waiting,
    answer: engine.Command.AbilityInput,
) engine.Ctx.Error!void {
    answered = answer;
}

fn inputting(id: data.AbilityId) abilities.Ability {
    if (id != .stimpack) return abilities.ability(id);
    return .{
        .kind = .active,
        .check = allow,
        .resolve = askTargets,
    };
}

fn askForTargets(s: *GameScenario, exec: *engine.Exec, marines: engine.UnitId) !void {
    const use: abilities.Use = .{
        .player = 0,
        .owner = .{ .unit = marines },
        .ability = .stimpack,
        .acting_unit = marines,
        .targets = &.{},
    };
    exec.state.lookup = &inputting;
    try expectEqual(null, try engine.use.payAndResolve(
        exec,
        use,
        marines,
        &.{},
        &.{},
    ));
    const asked = s.state.public.decisionTop().?.ability_input;
    try expectEqual(.targets, asked.kind);
    try expectEqual(.stimpack, asked.ability);
}

test "an ability_input is answered with targets, and declined when it times out" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, at(1000, 1000));
    const enemy = try put(&s, 1, .marine, at(2000, 1000));
    var exec = execOf(&s);
    try askForTargets(&s, &exec, marines);
    const input = engine.ability_input;
    exec.state.lookup = &inputting;
    try expectEqual(.wrong_decision, (try input.handleInput(&exec, 1, .{})).?);
    exec.state.lookup = &inputting;
    try expectEqual(.target_illegal, (try input.handleInput(&exec, 0, .{})).?);
    const named: []const engine.Target = &.{.{ .unit = enemy }};
    exec.state.lookup = &inputting;
    try expectEqual(null, try input.handleInput(&exec, 0, .{ .targets = named }));
    try expectEqual(enemy, answered.?.targets[0].unit);
    try expect(!answered.?.decline);

    try askForTargets(&s, &exec, marines);
    exec.state.lookup = &inputting;
    try expectEqual(null, try input.handleTimeout(&exec));
    try expect(answered.?.decline);
    try expectEqual(0, s.state.resolving.len);
    try expectEqual(0, s.state.public.decisions.len);
}

// Feedback-style, with an ability that asks a Choice before it is over.

fn stimAndAsk(ctx: *engine.Ctx, use: abilities.Use) engine.Ctx.Error!void {
    try ctx.choose(.{ .player = use.player, .option_count = 2, .default = 0 }, stimAnswered);
}

fn stimAnswered(_: *engine.Ctx, _: engine.Ctx.Waiting, _: u8) engine.Ctx.Error!void {}

fn feedingBackLate(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .feedback => .{ .kind = .passive, .triggers = &.{.ability_resolved}, .on = feedBack },
        .stimpack => .{
            .kind = .active,
            .check = allow,
            .resolve = stimAndAsk,
        },
        else => abilities.ability(id),
    };
}

test "an ability resolves once its Choice is answered, not before" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try put(&s, 0, .high_templar, at(1000, 1000));
    const marines = try put(&s, 1, .marine, at(2000, 1000));
    try s.apply(.{ .effect_added = .{ .unit = marines, .effect = .{
        .source = .feedback,
        .from_unit = templar,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    var exec = execOf(&s);
    const use: abilities.Use = .{
        .player = 1,
        .owner = .{ .unit = marines },
        .ability = .stimpack,
        .acting_unit = marines,
        .targets = &.{},
    };
    exec.state.lookup = &feedingBackLate;
    try expectEqual(null, try engine.use.payAndResolve(
        &exec,
        use,
        marines,
        &.{},
        &.{},
    ));
    try expectEqual(0, s.state.public.findUnit(marines).?.damage);
    exec.state.lookup = &feedingBackLate;
    try expectEqual(null, try engine.use.handleChoose(&exec, 1, 1));
    try expectEqual(1, s.state.public.findUnit(marines).?.damage);
}

/// Asks a Choice, then opens a Reaction Window above it, as an ability that deals Damage after
/// asking would.
fn stimAskAndOpen(ctx: *engine.Ctx, use: abilities.Use) engine.Ctx.Error!void {
    try ctx.choose(.{ .player = use.player, .option_count = 2, .default = 0 }, stimAnswered);
    const window: engine.Decision = .{ .reaction_window = .{
        .player = 0,
        .trigger = .unspecified,
    } };
    try engine.stack.ask(ctx.exec, window, .{ .@"resume" = .{ .scoring = .{} } });
}

fn feedingBackBeneath(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .feedback => .{ .kind = .passive, .triggers = &.{.ability_resolved}, .on = feedBack },
        .stimpack => .{
            .kind = .active,
            .check = allow,
            .resolve = stimAskAndOpen,
        },
        else => abilities.ability(id),
    };
}

test "an ability whose Choice waits beneath a Reaction Window resolves once, when answered" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try put(&s, 0, .high_templar, at(1000, 1000));
    const marines = try put(&s, 1, .marine, at(2000, 1000));
    try s.apply(.{ .effect_added = .{ .unit = marines, .effect = .{
        .source = .feedback,
        .from_unit = templar,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    var exec = execOf(&s);
    const use: abilities.Use = .{
        .player = 1,
        .owner = .{ .unit = marines },
        .ability = .stimpack,
        .acting_unit = marines,
        .targets = &.{},
    };
    const lookup = feedingBackBeneath;
    exec.state.lookup = &lookup;
    try expectEqual(null, try engine.use.payAndResolve(
        &exec,
        use,
        marines,
        &.{},
        &.{},
    ));
    try expectEqual(0, s.state.public.findUnit(marines).?.damage);
    // The window is declined and its offer has nothing more to ask.
    try engine.stack.dismiss(&exec);
    _ = engine.stack.next(&exec).?;
    try expectEqual(0, s.state.public.findUnit(marines).?.damage);
    exec.state.lookup = &lookup;
    try expectEqual(null, try engine.use.handleChoose(&exec, 1, 1));
    try expectEqual(1, s.state.public.findUnit(marines).?.damage);
}

/// Gives its own Unit a DEBUFF, which a passive elsewhere answers with a Choice.
fn stimAndDebuff(ctx: *engine.Ctx, use: abilities.Use) engine.Ctx.Error!void {
    try ctx.addEffect(use.acting_unit.?, .{
        .source = .stimpack,
        .kind = .{ .debuff = .{ .characteristic = .speed, .amount = 1 } },
    });
}

fn feedingBackPastAChoice(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .feedback => .{ .kind = .passive, .triggers = &.{.ability_resolved}, .on = feedBack },
        .stimpack => .{ .kind = .active, .check = allow, .resolve = stimAndDebuff },
        .regeneration => .{
            .kind = .passive,
            .triggers = &.{.debuff_received},
            .on = askHowMuch,
        },
        else => abilities.ability(id),
    };
}

test "an ability resolves though a passive it set off is still asking" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const templar = try put(&s, 0, .high_templar, at(1000, 1000));
    const marines = try put(&s, 1, .marine, at(2000, 1000));
    _ = try put(&s, 0, .roach, at(1000, 2000));
    try s.apply(.{ .effect_added = .{ .unit = marines, .effect = .{
        .source = .feedback,
        .from_unit = templar,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    var exec = execOf(&s);
    const use: abilities.Use = .{
        .player = 1,
        .owner = .{ .unit = marines },
        .ability = .stimpack,
        .acting_unit = marines,
        .targets = &.{},
    };
    const lookup = feedingBackPastAChoice;
    exec.state.lookup = &lookup;
    try expectEqual(null, try engine.use.payAndResolve(
        &exec,
        use,
        marines,
        &.{},
        &.{},
    ));
    try expectEqual(3, s.state.public.decisionTop().?.choice.option_count);
    try expectEqual(1, s.state.public.findUnit(marines).?.damage);
    exec.state.lookup = &lookup;
    try expectEqual(null, try engine.use.handleChoose(&exec, 0, 0));
    try expectEqual(1, s.state.public.findUnit(marines).?.damage);
}

// How often a Unit's Action is reported resolved.

var resolved_count: u8 = 0;

fn countResolved(_: *engine.Ctx, occasion: abilities.Occasion) engine.Ctx.Error!void {
    if (occasion.trigger.action_resolved.unit != occasion.owner.unit) return;
    resolved_count += 1;
}

fn countingResolved(id: data.AbilityId) abilities.Ability {
    if (id != .stimpack) return abilities.ability(id);
    return .{ .kind = .passive, .triggers = &.{.action_resolved}, .on = countResolved };
}

test "a Ranged Attack of several Batches resolves once, after its last" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    // Rules p19: an AGG-12 (last Model) and a Rocket Launcher (the one before).
    const squad = try s.unit(0, .marine, 6, &.{ .agg_12, .rocket_launcher });
    try s.place(squad, &.{
        at(200, 1000),  at(1000, 1150), at(1000, 1300),
        at(1000, 1450), at(1000, 1600), at(1000, 1750),
    });
    const queen = try put(&s, 1, .queen, at(1800, 2000));
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    // Every Attack Die misses, so the Queen is there for every Batch.
    const misses: [20]engine.Event.DieFace = @splat(1);
    try s.forceDice(&misses);
    resolved_count = 0;
    s.useAbilities(&countingResolved);
    // The AGG-12, the Rocket Launcher, then the C-14 Rifles; whatever is asked, the clock answers.
    for ([_]u8{ 2, 3, 0 }) |weapon| {
        const shot: engine.Command = .{ .ranged_attack = .{
            .unit = squad,
            .target = queen,
            .weapon = weapon,
        } };
        _ = (try s.command(0, shot)).accepted;
        for (0..8) |_| {
            const top = s.state.public.decisionTop() orelse break;
            if (top == .activation or top == .unit_turn) break;
            _ = (try s.command(top.player(), .timeout)).accepted;
        }
        if (s.state.public.decisionTop().? == .activation) break;
        try expectEqual(0, resolved_count);
    }
    try expectEqual(.assault, s.state.public.findUnit(squad).?.activated_in.?);
    try expectEqual(1, resolved_count);
}

// A DEBUFF whose `debuff_received` passive gives another DEBUFF: the chain stops.

var debuffs_heard: u8 = 0;

fn debuffAgain(ctx: *engine.Ctx, occasion: abilities.Occasion) engine.Ctx.Error!void {
    debuffs_heard += 1;
    const unit = occasion.trigger.debuff_received.unit;
    try ctx.addEffect(unit, .{
        .source = .concussive_shells,
        .kind = .{ .debuff = .{ .characteristic = .speed, .amount = 1 } },
    });
}

fn debuffing(id: data.AbilityId) abilities.Ability {
    if (id != .regeneration) return abilities.ability(id);
    return .{ .kind = .passive, .triggers = &.{.debuff_received}, .on = debuffAgain };
}

test "Triggers fired from inside `on` code stop at the depth limit" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const roaches = try put(&s, 0, .roach, at(1000, 1000));
    debuffs_heard = 0;
    var exec = execOf(&s);
    const debuffed: engine.Trigger = .{ .debuff_received = .{
        .unit = roaches,
        .source = .concussive_shells,
        .from_unit = null,
    } };
    exec.state.lookup = &debuffing;
    try engine.notify.notify(&exec, debuffed);
    try expectEqual(engine.notify.trigger_depth_max, debuffs_heard);
}

// The attack's Triggers, heard by passives as well as offered to Reactions.

var attack_heard: [16]engine.TriggerKind = undefined;
var attack_heard_count: usize = 0;

fn recordKind(_: *engine.Ctx, occasion: abilities.Occasion) engine.Ctx.Error!void {
    if (attack_heard_count == attack_heard.len) return;
    attack_heard[attack_heard_count] = occasion.trigger;
    attack_heard_count += 1;
}

fn hearingAttacks(id: data.AbilityId) abilities.Ability {
    if (id != .stimpack) return abilities.ability(id);
    return .{
        .kind = .passive,
        .triggers = &.{ .armour_roll, .evade_roll, .attack_resolved, .supply_reduced },
        .on = recordKind,
    };
}

fn heardKind(kind: engine.TriggerKind) bool {
    const kinds = attack_heard[0..attack_heard_count];
    return std.mem.findScalar(engine.TriggerKind, kinds, kind) != null;
}

test "passives hear an attack's Armour and Evade Rolls, its end and the Supply it costs" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const marines = try put(&s, 0, .marine, at(1000, 1000));
    // Seven Zerglings are Supply 1; six are Supply 0.
    const zerglings = try s.unit(1, .zergling, 7, &.{});
    var positions: [7]Point = undefined;
    for (&positions, 0..) |*position, index| {
        position.* = at(1300, 600 + @as(i32, @intCast(index)) * 150);
    }
    try s.place(zerglings, &positions);
    // HIDDEN, so that they roll Evade; seen from within 4".
    try s.apply(.{ .status_changed = .{ .unit = zerglings, .status = .hidden, .on = true } });
    try s.phase(1, .assault);
    try s.decide(.{ .activation = .{ .player = 0 } });
    try s.forceDice(&.{ 6, 6, 1, 1, 1, 1, 1, 1, 1, 1 });
    attack_heard_count = 0;
    s.useAbilities(&hearingAttacks);
    const shot: engine.Command = .{ .ranged_attack = .{
        .unit = marines,
        .target = zerglings,
        .weapon = 0,
    } };
    _ = (try s.command(0, shot)).accepted;
    // Whatever the defender is asked, the clock answers.
    for (0..8) |_| {
        const top = s.state.public.decisionTop() orelse break;
        if (top == .activation or top == .unit_turn) break;
        _ = (try s.command(top.player(), .timeout)).accepted;
    }
    try expect(heardKind(.armour_roll));
    try expect(heardKind(.evade_roll));
    try expect(heardKind(.attack_resolved));
    try expect(heardKind(.supply_reduced));
}

fn healThenRefuse(ctx: *engine.Ctx, occasion: abilities.Occasion) engine.Ctx.Error!void {
    try ctx.heal(occasion.trigger.activation_started.unit, 2);
    _ = try ctx.exec.rollD6(2, null, .unspecified, null);
    return ctx.refuse(.path_blocked);
}

fn refusingFirst(id: data.AbilityId) abilities.Ability {
    if (id == .infantry_armor) {
        return .{ .kind = .passive, .triggers = &.{.activation_started}, .on = healThenRefuse };
    }
    return listening(id);
}

test "R-171 a passive that refuses leaves nothing behind, and the others still run" {
    // The refusal is logged, as it should be.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const activated = try put(&s, 0, .roach, at(1000, 1000));
    s.state.public.players[0].cards = &.{engineering_bay};
    try s.apply(.{ .damage_added = .{ .unit = activated, .amount = 3, .non_lethal = false } });
    s.state.public.active_player = 0;
    heard_count = 0;
    var exec = execOf(&s);
    const dice_before = s.state.prng;
    const resolving_before = s.state.resolving;
    const started: engine.Trigger = .{ .activation_started = .{ .unit = activated } };
    // The refusal is the `on`'s alone: notifying still succeeds, so the command that fired the
    // Trigger goes on.
    exec.state.lookup = &refusingFirst;
    try engine.notify.notify(&exec, started);
    // The card's `on` healed the Roach, rolled dice and then refused: no heal, no event, and
    // the dice are as they were.
    try expectEqual(3, s.state.public.findUnit(activated).?.damage);
    try expectEqual(0, exec.events.items.len);
    try std.testing.expectEqualSlices(
        u8,
        std.mem.asBytes(&dice_before),
        std.mem.asBytes(&s.state.prng),
    );
    try expectEqual(resolving_before.len, s.state.resolving.len);
    try expectHeard(&.{
        .{ .ability = .regeneration, .owner = .{ .unit = activated }, .carrier = null },
    });
}
