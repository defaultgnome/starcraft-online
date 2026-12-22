//! Moving the game from Phase to Phase and Round to Round (rules 8.1).

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const abilities = @import("../abilities.zig");
const content = @import("../content.zig");
const ids = @import("../ids.zig");
const owners = @import("../abilities/owner.zig");
const notify = @import("../abilities/notify.zig");
const expiry = @import("../abilities/expiry.zig");
const reactions = @import("../reactions.zig");
const stack = @import("../decision_stack.zig");
const statuses = @import("../statuses.zig");
const activation_order = @import("activation_order.zig");
const eligibility = @import("../query/eligibility.zig");
const scoring = @import("scoring.zig");
const AbilityOwner = @import("../command.zig").AbilityOwner;
const Ctx = @import("../abilities/ctx.zig").Ctx;
const Effect = @import("../effect.zig").Effect;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Phase = @import("../phase.zig").Phase;
const Reader = @import("../abilities/reader.zig").Reader;
const Resolution = @import("../resolution.zig").Resolution;
const Rejection = @import("../rejection.zig").Rejection;
const Trigger = @import("../trigger.zig").Trigger;
const Unit = @import("../unit.zig").Unit;
const TriggerKind = @import("../trigger.zig").TriggerKind;

/// Moves the turn on when the player at `activation` has passed or must, and the Phase on when
/// both have. `step` asks again for as long as it returns true.
pub fn advance(exec: *Exec) Exec.Error!bool {
    const view = exec.view();
    if (view.stage != .playing) return false;
    const top = view.decisionTop() orelse return false;
    if (top != .activation) return false;
    const player = top.player();
    if (!view.players[player].passed) {
        const reader = exec.reader();
        if (eligibility.eligibleUnit(&reader, player) != null) return false;
        // 8.2.1: a player with no eligible Unit must Pass.
        try activation_order.pass(exec, player);
        return true;
    }
    // Once the phase_ending Triggers are answered, cleanup drops Effects without events, so the
    // Status grants it would drop end first, taking their Statuses. A `hidden_lost` window this
    // opens is answered before the Phase changes.
    const ending = view.players[1 - player].passed;
    if (ending and try expiry.endGrantsBeforeCleanup(exec, Effect.kept_by_phase_cleanup)) {
        return true;
    }
    try stack.dismiss(exec);
    if (!exec.view().players[1 - player].passed) {
        try stack.ask(exec, .{ .activation = .{ .player = 1 - player } }, .nothing);
        return true;
    }
    try activation_order.clearOrder(exec);
    try exec.emit(.phase_cleaned_up);
    try startPhase(exec, switch (exec.view().phase) {
        .movement => .assault,
        .assault => .combat,
        .combat => .scoring,
        .scoring => unreachable,
    });
    return true;
}

/// "Start of the Round" effects still to resolve, in R-061's default order.
pub const RoundStartResolution = struct {
    effects: []const RoundEffect,
};

/// Which "Start of the Round" or "End of the Round" a list of effects belongs to.
pub const RoundMoment = enum { start, end };

pub const RoundEffect = struct {
    player: ids.PlayerId,
    owner: AbilityOwner,
    ability: data.AbilityId,
};

/// The next Round after Scoring; before that, the game's first.
pub fn startRound(exec: *Exec) Exec.Error!void {
    const view = exec.view();
    const round = if (view.phase == .scoring) view.round + 1 else view.round;
    try exec.emit(.{ .round_started = .{ .round = round } });
    try exec.emit(.{ .phase_started = .{ .round = round, .phase = .movement } });
    try resolveEffects(exec, try roundEffects(exec, .round_started), .start);
}

pub fn @"resume"(exec: *Exec, resolution: *RoundStartResolution) Exec.Error!void {
    try resolveEffects(exec, resolution.effects, .start);
}

/// No Decision may be pending from the Phase before.
pub fn startPhase(exec: *Exec, phase: Phase) Exec.Error!void {
    assert(exec.view().decisions.len == 0);
    try exec.emit(.{ .phase_started = .{ .round = exec.view().round, .phase = phase } });
    if (phase == .scoring) return scoring.run(exec);
    try askFirstActivation(exec);
}

/// `step` sends it the first activation and Start of Round order Choices.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    const choice = exec.view().decisionTop().?.choice;
    assert(choice.player == player);
    if (option >= choice.option_count) return .wrong_decision;
    if (choice.kind == .effect_order) {
        const waiting = try stack.answer(exec, .round_start);
        try resolveOne(exec, waiting.effects, option, .start);
        return null;
    }
    try stack.dismiss(exec);
    try stack.ask(exec, .{ .activation = .{ .player = @intCast(option) } }, .nothing);
    return null;
}

/// R-059: the holder of the First Player Marker says who starts, by default themself. With no
/// Unit to activate on either side there is nothing to choose.
fn askFirstActivation(exec: *Exec) Exec.Error!void {
    const view = exec.view();
    const holder = view.first_player;
    const reader = exec.reader();
    const anyone = eligibility.eligibleUnit(&reader, 0) != null or
        eligibility.eligibleUnit(&reader, 1) != null;
    if (!anyone) return stack.ask(exec, .{ .activation = .{ .player = holder } }, .nothing);
    try stack.ask(exec, .{ .choice = .{
        .player = holder,
        .option_count = ids.player_count,
        .option_default = holder,
        .kind = .first_activation,
    } }, .nothing);
}

/// What acts on `kind`, the start or the end of a Round, in R-061's default order: the First
/// Player's first; within a player, cards then Units by id.
pub fn roundEffects(exec: *Exec, kind: TriggerKind) Exec.Error![]const RoundEffect {
    var found: std.ArrayList(RoundEffect) = .empty;
    const holder = exec.view().first_player;
    for ([_]ids.PlayerId{ holder, 1 - holder }) |player| {
        try addCardEffects(exec, &found, player, kind);
        try addUnitEffects(exec, &found, player, kind);
    }
    return found.items;
}

/// A player with several effects left chooses which resolves next (R-061). With none left, the
/// Round opens or the Scoring Phase goes on.
pub fn resolveEffects(
    exec: *Exec,
    effects: []const RoundEffect,
    moment: RoundMoment,
) Exec.Error!void {
    if (effects.len == 0) return switch (moment) {
        .start => openRound(exec),
        .end => scoring.closeEffects(exec),
    };
    var count: u8 = 1;
    while (count < effects.len and effects[count].player == effects[0].player) count += 1;
    if (count == 1) return resolveOne(exec, effects, 0, moment);
    try stack.ask(exec, .{ .choice = .{
        .player = effects[0].player,
        .option_count = count,
        .option_default = 0,
        .kind = .effect_order,
    } }, .{ .answer = waitingFor(effects, moment) });
}

/// The rest waits beneath whatever this effect asks.
pub fn resolveOne(
    exec: *Exec,
    effects: []const RoundEffect,
    index: usize,
    moment: RoundMoment,
) Exec.Error!void {
    const rest = try std.mem.concat(exec.arena, RoundEffect, &.{
        effects[0..index],
        effects[index + 1 ..],
    });
    try stack.wait(exec, waitingFor(rest, moment));
    const round: Event.RoundStarted = .{ .round = exec.view().round };
    try resolveEffect(exec, effects[index], switch (moment) {
        .start => .{ .round_started = round },
        .end => .{ .round_ending = round },
    });
}

fn waitingFor(effects: []const RoundEffect, moment: RoundMoment) Resolution.Kind {
    return switch (moment) {
        .start => .{ .round_start = .{ .effects = effects } },
        .end => .{ .scoring = .{ .next = .effects, .effects = effects } },
    };
}

fn openRound(exec: *Exec) Exec.Error!void {
    try askFirstActivation(exec);
    // After the activation is asked, so that a window is answered before anyone activates.
    try reactions.offer(exec, .{ .round_started = .{ .round = exec.view().round } });
    // R-109: BURROWED Units have gained HIDDEN. A loss's window is answered first of all.
    try statuses.revealDetected(exec);
}

fn addCardEffects(
    exec: *Exec,
    found: *std.ArrayList(RoundEffect),
    player: ids.PlayerId,
    kind: TriggerKind,
) Exec.Error!void {
    const view = exec.view();
    for (view.players[player].cards, 0..) |held, index| {
        const owner: AbilityOwner = .{ .card = @intCast(index) };
        for (owners.cardAbilities(view.rules_version, held.card)) |text| {
            try addEffect(exec, found, kind, .{
                .player = player,
                .owner = owner,
                .ability = text.id,
            });
        }
    }
}

fn addUnitEffects(
    exec: *Exec,
    found: *std.ArrayList(RoundEffect),
    player: ids.PlayerId,
    kind: TriggerKind,
) Exec.Error!void {
    const view = exec.view();
    for (view.units) |unit| {
        if (unit.owner != player or unit.destroyed) continue;
        const profile = content.unitProfile(view.rules_version, unit.profile);
        const owner: AbilityOwner = .{ .unit = unit.id };
        for (profile.abilities) |text| {
            if (!heard(exec, unit, text.id)) continue;
            try addEffect(exec, found, kind, .{
                .player = player,
                .owner = owner,
                .ability = text.id,
            });
        }
        for (profile.upgrades) |upgrade| {
            const text = upgrade.ability orelse continue;
            // `printed` knows whether the Unit took the upgrade.
            if (owners.printed(view, player, owner, text.id) == null) continue;
            if (!heard(exec, unit, text.id)) continue;
            try addEffect(exec, found, kind, .{
                .player = player,
                .owner = owner,
                .ability = text.id,
            });
        }
    }
}

/// A Unit in Reserves hears only the abilities that say they work there (Shuttle).
fn heard(exec: *const Exec, unit: Unit, ability: data.AbilityId) bool {
    return unit.onBattlefield() or exec.state.lookup(ability).in_reserves;
}

/// Keeps only what acts on `kind`.
fn addEffect(
    exec: *Exec,
    found: *std.ArrayList(RoundEffect),
    kind: TriggerKind,
    effect: RoundEffect,
) Exec.Error!void {
    const written = exec.state.lookup(effect.ability);
    if (written.on == null) return;
    if (std.mem.findScalar(TriggerKind, written.triggers, kind) == null) return;
    // One with nothing to do must not make the player order it (R-061).
    if (written.eligible) |eligible| {
        const reader = exec.reader();
        if (!eligible(&reader, .{
            .player = effect.player,
            .owner = effect.owner,
            .ability = effect.ability,
            .trigger = roundTrigger(exec, kind),
        })) return;
    }
    try found.append(exec.arena, effect);
}

/// `kind` is the start or the end of the Round.
fn roundTrigger(exec: *const Exec, kind: TriggerKind) Trigger {
    const round: Event.RoundStarted = .{ .round = exec.state.public.round };
    if (kind == .round_started) return .{ .round_started = round };
    assert(kind == .round_ending);
    return .{ .round_ending = round };
}

fn resolveEffect(
    exec: *Exec,
    effect: RoundEffect,
    trigger: Trigger,
) Exec.Error!void {
    try notify.runOn(exec, .{
        .player = effect.player,
        .owner = effect.owner,
        .ability = effect.ability,
        .trigger = trigger,
    }, .{});
}

test "R-061 a player orders their own Start of Round effects, the First Player's first" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    try stack.dismiss(&exec);
    const one: RoundEffect = .{ .player = 1, .owner = .{ .card = 0 }, .ability = .stimpack };
    var two = one;
    two.ability = .medpack;
    var theirs = one;
    theirs.player = 0;
    try resolveEffects(&exec, &.{ one, two, theirs }, .start);
    const asked = state.public.decisionTop().?.choice;
    try std.testing.expectEqual(.effect_order, asked.kind);
    try std.testing.expectEqual(1, asked.player);
    try std.testing.expectEqual(2, asked.option_count);
    try std.testing.expectEqual(0, asked.option_default);
    // Only the chooser's view names each option.
    const game = @import("../game.zig");
    const named = (try game.view(arena.allocator(), &state, 1)).effect_options;
    try std.testing.expectEqual(2, named.len);
    try std.testing.expectEqual(.medpack, named[1].ability);
    const other = try game.view(arena.allocator(), &state, 0);
    try std.testing.expectEqual(0, other.effect_options.len);
    try std.testing.expectEqual(.wrong_decision, (try handleChoose(&exec, 1, 2)).?);
    try std.testing.expectEqual(null, try handleChoose(&exec, 1, 1));
    const rest = state.resolving[0].kind.round_start.effects;
    try std.testing.expectEqual(2, rest.len);
    try std.testing.expectEqual(.stimpack, rest[0].ability);
}

test "a new Round makes Units Stationary and asks the First Player who starts" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{
            .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
            // A side with nothing left would end the game in Scoring.
            .{ .id = 2, .owner = 1, .profile = .marine, .deployed = false, .models = &.{} },
        },
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    try stack.dismiss(&exec);
    try startPhase(&exec, .scoring);
    try startRound(&exec);
    try std.testing.expectEqual(2, state.public.round);
    try std.testing.expectEqual(.movement, state.public.phase);
    const choice = state.public.decisionTop().?.choice;
    try std.testing.expectEqual(.first_activation, choice.kind);
}

fn askAtRoundEnd(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try ctx.askInput(.{ .player = occasion.player, .kind = .path }, ignoreInput);
}

fn ignoreInput(
    _: *Ctx,
    _: Ctx.Waiting,
    _: @import("../command.zig").Command.AbilityInput,
) Exec.Error!void {}

fn askingLookup(id: data.AbilityId) abilities.Ability {
    return .{
        .kind = .passive,
        .triggers = &.{.round_ending},
        .on = askAtRoundEnd,
        .implemented = id == .stimpack,
    };
}

test "an End of the Round effect may ask for input" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    state.public.players[1].cards = &.{.{ .card = .{ .tactical = .engineering_bay } }};
    const effect: RoundEffect = .{ .player = 1, .owner = .{ .card = 0 }, .ability = .stimpack };
    state.lookup = &askingLookup;
    try resolveEffect(&exec, effect, .{ .round_ending = .{ .round = 1 } });
    const asked = state.public.decisionTop().?.ability_input;
    try std.testing.expectEqual(1, asked.player);
    try std.testing.expectEqual(.path, asked.kind);
    const waiting = state.resolving[state.resolving.len - 1].kind.ability;
    try std.testing.expectEqual(.stimpack, waiting.ability);
}

/// Collecting the Round's effects only asks that there is a handler; none is run.
fn unrunAtRoundStart(_: *Ctx, _: abilities.Occasion) Exec.Error!void {
    unreachable;
}

fn roundStartLookup(_: data.AbilityId) abilities.Ability {
    return .{
        .kind = .passive,
        .triggers = &.{.round_started},
        .on = unrunAtRoundStart,
        .implemented = true,
    };
}

test "the Round's effects are read from the State's abilities" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{},
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    state.public.players[1].cards = &.{.{ .card = .{ .tactical = .engineering_bay } }};
    // The engine's own Engineering Bay acts at no Start of the Round; the stand-in does.
    try std.testing.expectEqual(0, (try roundEffects(&exec, .round_started)).len);
    state.lookup = &roundStartLookup;
    const found = try roundEffects(&exec, .round_started);
    try std.testing.expect(found.len > 0);
    try std.testing.expectEqual(1, found[0].player);
}
