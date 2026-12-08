//! The Triggers of an Activation, heard by test-only passive code on printed abilities.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const activation = @import("activation.zig");
const activation_order = @import("activation_order.zig");
const eligibility = @import("../query/eligibility.zig");
const stack = @import("../decision_stack.zig");
const use = @import("../abilities/use.zig");
const Ctx = @import("../abilities/ctx.zig").Ctx;
const Command = @import("../command.zig").Command;
const ActivationCommand = @import("activation_command.zig").ActivationCommand;
const Decision = @import("../decision.zig").Decision;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;
const TriggerKind = @import("../trigger.zig").TriggerKind;
const Unit = @import("../unit.zig").Unit;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;

/// What Regeneration heard, in order. Bounded: no test hears more.
var heard_buffer: [8]TriggerKind = undefined;
var heard_count: usize = 0;

fn heard() []const TriggerKind {
    return heard_buffer[0..heard_count];
}

fn record(_: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    heard_buffer[heard_count] = occasion.trigger;
    heard_count += 1;
}

/// The Roach's Regeneration hears every Trigger of an Activation.
fn listening(id: data.AbilityId) abilities.Ability {
    if (id != .regeneration) return abilities.ability(id);
    return .{
        .kind = .passive,
        .triggers = &.{
            .activation_started,
            .action_started,
            .action_resolved,
            .activation_ending,
        },
        .on = record,
    };
}

fn askWhich(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try ctx.choose(.{ .player = occasion.player, .option_count = 2, .default = 0 }, hearAnswer);
}

fn hearAnswer(_: *Ctx, _: Ctx.Waiting, _: u8) Exec.Error!void {}

/// Regeneration asks a Choice as its Unit is Activated.
fn asking(id: data.AbilityId) abilities.Ability {
    if (id != .regeneration) return abilities.ability(id);
    return .{
        .kind = .passive,
        .triggers = &.{.activation_started},
        .on = askWhich,
    };
}

const start: @import("../geometry.zig").Point = .{ .x = 1000, .y = 1000 };

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// Player 0's Roach (Unit 1) stands on the battlefield; player 0 is to activate.
    fn init(fixture: *Fixture, phase: @import("../phase.zig").Phase) !void {
        fixture.arena = .init(std.testing.allocator);
        const arena = fixture.arena.allocator();
        const setup: @import("../setup.zig").Setup = .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{
                .{ .id = 1, .owner = 0, .profile = .roach, .deployed = false, .models = &.{} },
                .{ .id = 2, .owner = 1, .profile = .marine, .deployed = false, .models = &.{} },
            },
        };
        fixture.state = try @import("../game.zig").handBuiltGame(arena, setup, .current, 42);
        fixture.exec = Exec.init(arena, &fixture.state);
        try fixture.deploy(1, start);
        try fixture.deploy(2, .{ .x = 3500, .y = 2500 });
        try fixture.exec.emit(.{ .phase_started = .{ .round = 1, .phase = phase } });
        heard_count = 0;
    }

    fn deploy(fixture: *Fixture, id: u16, at: @import("../geometry.zig").Point) !void {
        var unit = fixture.state.public.findUnit(id).?.*;
        unit.deployed = true;
        unit.models = try fixture.arena.allocator().dupe(@import("../unit.zig").Model, &.{.{
            .position = at,
            .base = .{ .circle = .{ .radius = 100 } },
            .damage = 0,
        }});
        try fixture.exec.emit(.{ .unit_deployed = unit });
    }

    /// The Roach's Activation is open at `stage`.
    fn turn(fixture: *Fixture, stage: Decision.UnitTurn.Stage) !void {
        try fixture.exec.emit(.{ .unit_activated = .{ .unit = 1 } });
        const turned: Decision.UnitTurn = .{ .player = 0, .unit = 1, .stage = stage };
        try stack.ask(&fixture.exec, .{ .unit_turn = turned }, .nothing);
    }

    /// Resumes the Activation's Resolutions that no Decision holds back, as `step` would.
    fn drain(fixture: *Fixture, lookup: *const abilities.Lookup) !void {
        for (0..16) |_| {
            var waiting = (stack.next(&fixture.exec) orelse return).kind.activation;
            fixture.exec.state.lookup = lookup;
            try activation.@"resume"(&fixture.exec, &waiting);
        }
        unreachable;
    }

    fn leader(fixture: *const Fixture) @import("../geometry.zig").Point {
        return fixture.state.public.findUnit(1).?.models[0].position;
    }
};

fn move(to_x: i32) ActivationCommand {
    return .{ .move = .{ .unit = 1, .to = .{ .x = to_x, .y = start.y } } };
}

test "a command waits for what its Activation's Triggers ask, then runs" {
    var fixture: Fixture = undefined;
    try fixture.init(.movement);
    defer fixture.arena.deinit();
    const exec = &fixture.exec;
    exec.state.lookup = &asking;
    try expectEqual(null, try activation.handleActivationCommand(exec, 0, move(start.x + 200)));
    try expectEqual(2, fixture.state.public.decisionTop().?.choice.option_count);
    // The Unit has not moved, and cannot act again meanwhile.
    try expectEqual(start.x, fixture.leader().x);
    exec.state.lookup = &asking;
    try expectEqual(null, try use.handleChoose(exec, 0, 1));
    try fixture.drain(&asking);
    try expectEqual(start.x + 200, fixture.leader().x);
    try expectEqual(.movement, fixture.state.public.findUnit(1).?.activated_in.?);
}

test "a waiting command is judged as the game stood, and refused at once" {
    var fixture: Fixture = undefined;
    try fixture.init(.movement);
    defer fixture.arena.deinit();
    fixture.exec.state.lookup = &asking;
    const refused = try activation.handleActivationCommand(&fixture.exec, 0, move(start.x + 2500));
    try std.testing.expect(refused != null);
}

test "R-100 an Action starts once, not again for each Ranged Attack Batch" {
    for ([_]bool{ false, true }) |further| {
        var fixture: Fixture = undefined;
        try fixture.init(.assault);
        defer fixture.arena.deinit();
        try fixture.turn(if (further) .in_action else .before_action);
        // The Roach's own Unit is no target: refused, after its Triggers.
        const attack: ActivationCommand = .{ .ranged_attack = .{
            .unit = 1,
            .target = 1,
            .weapon = 0,
        } };
        fixture.exec.state.lookup = &listening;
        _ = try activation.handleActivationCommand(&fixture.exec, 0, attack);
        const expected: []const TriggerKind = if (further) &.{} else &.{.action_started};
        try expectEqualSlices(TriggerKind, expected, heard());
    }
}

test "a Ranged Attack ended between Batches resolves before the Activation ends" {
    var fixture: Fixture = undefined;
    try fixture.init(.assault);
    defer fixture.arena.deinit();
    try fixture.turn(.in_action);
    fixture.exec.state.lookup = &listening;
    try activation.endActivation(&fixture.exec, 1);
    try fixture.drain(&listening);
    const expected = [_]TriggerKind{ .action_resolved, .activation_ending };
    try expectEqualSlices(TriggerKind, &expected, heard());
}

test "a failed Charge resolves its Action before the Activation ends" {
    var fixture: Fixture = undefined;
    try fixture.init(.assault);
    defer fixture.arena.deinit();
    try fixture.turn(.before_action);
    // As the `declare_charge` command waits beneath the Charge.
    try stack.wait(&fixture.exec, .{ .activation = .{
        .unit = 1,
        .waiting = .{ .turn = .{ .action = .charge } },
    } });
    fixture.exec.state.lookup = &listening;
    try activation.endActivation(&fixture.exec, 1);
    try fixture.drain(&listening);
    const expected = [_]TriggerKind{ .action_resolved, .activation_ending };
    try expectEqualSlices(TriggerKind, &expected, heard());
}

test "a Ranged Attack its last Batch finishes resolves once" {
    var fixture: Fixture = undefined;
    try fixture.init(.assault);
    defer fixture.arena.deinit();
    try fixture.turn(.in_action);
    // As a further Batch's command waits beneath it, and then finds nothing left to fire at.
    try stack.wait(&fixture.exec, .{ .activation = .{
        .unit = 1,
        .waiting = .{ .turn = .{ .stage = .in_action, .action = .ranged_attack } },
    } });
    try activation.finishAction(&fixture.exec);
    try fixture.drain(&listening);
    try expectEqual(.assault, fixture.state.public.findUnit(1).?.activated_in.?);
    const expected = [_]TriggerKind{ .action_resolved, .activation_ending };
    try expectEqualSlices(TriggerKind, &expected, heard());
}

fn askResolved(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try record(ctx, occasion);
    if (occasion.trigger != .action_resolved) return;
    try ctx.choose(.{ .player = occasion.player, .option_count = 2, .default = 0 }, hearAnswer);
}

/// Regeneration asks a Choice once its Unit's Action has resolved.
fn askingResolved(id: data.AbilityId) abilities.Ability {
    if (id != .regeneration) return abilities.ability(id);
    return .{
        .kind = .passive,
        .triggers = &.{ .action_resolved, .activation_ending },
        .on = askResolved,
    };
}

/// The Activation ends once the Choice an `action_resolved` listener asks is answered.
fn expectEndsAfterAnswer(fixture: *Fixture) !void {
    try fixture.drain(&askingResolved);
    try expectEqualSlices(TriggerKind, &.{.action_resolved}, heard());
    try expectEqual(2, fixture.state.public.decisionTop().?.choice.option_count);
    try expectEqual(null, fixture.state.public.findUnit(1).?.activated_in);
    fixture.exec.state.lookup = &askingResolved;
    try expectEqual(null, try use.handleChoose(&fixture.exec, 0, 1));
    try fixture.drain(&askingResolved);
    const expected = [_]TriggerKind{ .action_resolved, .activation_ending };
    try expectEqualSlices(TriggerKind, &expected, heard());
    try expectEqual(.assault, fixture.state.public.findUnit(1).?.activated_in.?);
    try expectEqual(1, fixture.state.public.decisionTop().?.activation.player);
}

test "an action_resolved listener may ask as a Ranged Attack is ended between Batches" {
    var fixture: Fixture = undefined;
    try fixture.init(.assault);
    defer fixture.arena.deinit();
    try fixture.turn(.in_action);
    fixture.exec.state.lookup = &askingResolved;
    try activation.endActivation(&fixture.exec, 1);
    try expectEndsAfterAnswer(&fixture);
}

test "an action_resolved listener may ask as a failed Charge ends the Activation" {
    var fixture: Fixture = undefined;
    try fixture.init(.assault);
    defer fixture.arena.deinit();
    try fixture.turn(.before_action);
    try stack.wait(&fixture.exec, .{ .activation = .{
        .unit = 1,
        .waiting = .{ .turn = .{ .action = .charge } },
    } });
    fixture.exec.state.lookup = &askingResolved;
    try activation.endActivation(&fixture.exec, 1);
    try expectEndsAfterAnswer(&fixture);
}

/// Whether `refuseLate` refuses, after its use is paid for and recorded.
var refusing = false;

fn refuseLate(ctx: *Ctx, _: abilities.Use) Ctx.Error!void {
    if (refusing) return ctx.refuse(.path_blocked);
}

fn allow(_: *const @import("../abilities/reader.zig").Reader, _: abilities.Use) ?Rejection {
    return null;
}

/// Regeneration asks, and Burrow refuses once it is paid for.
fn lateRefusal(id: data.AbilityId) abilities.Ability {
    if (id != .burrow) return asking(id);
    return .{ .kind = .active, .check = allow, .resolve = refuseLate };
}

test "a waiting use_ability refused after paying is forfeited with nothing paid or used" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var fixture: Fixture = undefined;
    try fixture.init(.movement);
    defer fixture.arena.deinit();
    const exec = &fixture.exec;
    fixture.state.public.players[0].cards = &.{
        .{ .card = .{ .faction = .zerg_swarm } },
        .{ .card = .{ .faction = .kerrigans_swarm } },
    };
    fixture.state.lookup = &lateRefusal;
    refusing = false;
    const burrow: ActivationCommand = .{ .use_ability = .{
        .unit = 1,
        .owner = .{ .unit = 1 },
        .ability = .burrow,
        .targets = &.{},
        .payment = &.{ 0, 1 },
    } };
    // Judged as the game stood, before Regeneration asked: it may.
    exec.state.lookup = &lateRefusal;
    try expectEqual(null, try activation.handleActivationCommand(exec, 0, burrow));
    const events_before_answer = exec.events.items.len;
    // The answer changes the game: now the ability refuses once it is paid for.
    refusing = true;
    exec.state.lookup = &lateRefusal;
    try expectEqual(null, try use.handleChoose(exec, 0, 1));
    try fixture.drain(&lateRefusal);
    for (exec.events.items[events_before_answer..]) |event| {
        try std.testing.expect(event != .ability_used);
        try std.testing.expect(event != .card_exhausted);
    }
    for (fixture.state.public.players[0].cards) |held| try std.testing.expect(!held.exhausted);
    try expectEqual(0, fixture.state.public.findUnit(1).?.used_round.len);
    // The Unit Turn is still open, for something else.
    try expectEqual(1, fixture.state.public.decisionTop().?.unit_turn.unit);
}

fn askStarted(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try record(ctx, occasion);
    if (occasion.trigger != .action_started) return;
    try ctx.choose(.{ .player = occasion.player, .option_count = 2, .default = 0 }, hearAnswer);
}

/// Regeneration asks a Choice as its Unit's Action starts, and hears the rest.
fn askingStarted(id: data.AbilityId) abilities.Ability {
    if (id != .regeneration) return abilities.ability(id);
    return .{
        .kind = .passive,
        .triggers = &.{ .action_started, .action_resolved, .activation_ending },
        .on = askStarted,
    };
}

test "the clock's attack, refused after its Triggers asked, is forfeited once they are answered" {
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    var fixture: Fixture = undefined;
    try fixture.init(.combat);
    defer fixture.arena.deinit();
    const exec = &fixture.exec;
    try fixture.turn(.before_action);
    fixture.state.lookup = &askingStarted;
    // Nothing is Engaged with the Roach, so the attack the clock makes for it is refused.
    try expectEqual(null, try @import("timeout.zig").handleTimeout(exec, 0));
    try expectEqual(2, fixture.state.public.decisionTop().?.choice.option_count);
    exec.state.lookup = &askingStarted;
    try expectEqual(null, try use.handleChoose(exec, 0, 0));
    try fixture.drain(&askingStarted);
    try expectEqual(.combat, fixture.state.public.findUnit(1).?.activated_in.?);
    const expected = [_]TriggerKind{ .action_started, .activation_ending };
    try expectEqualSlices(TriggerKind, &expected, heard());
}

fn askAtPhaseEnd(ctx: *Ctx, occasion: abilities.Occasion) Exec.Error!void {
    try ctx.choose(.{ .player = occasion.player, .option_count = 2, .default = 0 }, hideRoach);
}

/// The answer gives the Roach HIDDEN to the end of the Phase.
fn hideRoach(ctx: *Ctx, _: Ctx.Waiting, _: u8) Exec.Error!void {
    try ctx.addEffect(1, phase_hidden);
}

const phase_hidden: @import("../effect.zig").Effect = .{
    .source = .regeneration,
    .kind = .{ .status_grant = .hidden },
    .expires = .end_of_phase,
};

/// Regeneration asks a Choice as the Phase ends.
fn askingAtPhaseEnd(id: data.AbilityId) abilities.Ability {
    if (id != .regeneration) return abilities.ability(id);
    return .{
        .kind = .passive,
        .triggers = &.{.phase_ending},
        .on = askAtPhaseEnd,
    };
}

test "a Phase's Status grants end after its phase_ending Choices, and take their Statuses" {
    var fixture: Fixture = undefined;
    try fixture.init(.movement);
    defer fixture.arena.deinit();
    const exec = &fixture.exec;
    var marine_hidden = phase_hidden;
    marine_hidden.source = .stimpack;
    try exec.emit(.{ .effect_added = .{ .unit = 2, .effect = marine_hidden } });
    try exec.emit(.{ .status_changed = .{ .unit = 2, .status = .hidden, .on = true } });
    fixture.state.lookup = &askingAtPhaseEnd;
    try activation_order.pass(exec, 0);
    try activation_order.pass(exec, 1);
    // The Marine keeps HIDDEN while the Choice waits.
    try expectEqual(2, fixture.state.public.decisionTop().?.choice.option_count);
    try std.testing.expect(fixture.state.public.findUnit(2).?.statuses.hidden);
    exec.state.lookup = &askingAtPhaseEnd;
    try expectEqual(null, try use.handleChoose(exec, 0, 0));
    try std.testing.expect(fixture.state.public.findUnit(1).?.statuses.hidden);
    const phases = @import("phases.zig");
    for (0..4) |_| {
        if (fixture.state.public.phase != .movement) break;
        try std.testing.expect(try phases.advance(exec));
    }
    try expectEqual(.assault, fixture.state.public.phase);
    for ([_]u16{ 1, 2 }) |id| {
        const unit = fixture.state.public.findUnit(id).?;
        try expectEqual(0, unit.effects.len);
        try std.testing.expect(!unit.statuses.hidden);
    }
}

test "R-101 an ability used instead of an action starts and resolves the Action" {
    var fixture: Fixture = undefined;
    try fixture.init(.movement);
    defer fixture.arena.deinit();
    try fixture.exec.emit(.{ .effect_added = .{ .unit = 1, .effect = .{
        .source = .path_of_shadows,
        .kind = .{ .ability_defined = .{ 0, 0 } },
        .expires = .until_action,
    } } });
    try fixture.turn(.before_action);
    try std.testing.expect(!eligibility.actionTaken(&fixture.state.public, 1));
    // As `handleActivationCommand` waits on a `use_ability` before the Action.
    try stack.wait(&fixture.exec, .{ .activation = .{
        .unit = 1,
        .waiting = .{ .turn = .{ .stage = .before_action } },
    } });
    fixture.exec.state.lookup = &listening;
    try activation.consumeAction(&fixture.exec, 1);
    try expectEqual(0, fixture.state.public.findUnit(1).?.effects.len);
    try fixture.drain(&listening);
    // No ability is left to use after the Action, so the Activation is over.
    try expectEqual(.movement, fixture.state.public.findUnit(1).?.activated_in.?);
    const expected = [_]TriggerKind{ .action_started, .action_resolved, .activation_ending };
    try expectEqualSlices(TriggerKind, &expected, heard());
}

test "R-100 the Move an ability gives is an Action besides the Unit's own" {
    for ([_]data.AbilityId{ .go_go_go, .leg_enhancements }) |ability| {
        var fixture: Fixture = undefined;
        try fixture.init(.movement);
        defer fixture.arena.deinit();
        try fixture.exec.emit(.{ .effect_added = .{ .unit = 1, .effect = .{
            .source = .path_of_shadows,
            .kind = .{ .ability_defined = .{ 0, 0 } },
            .expires = .until_action,
        } } });
        try fixture.turn(.before_action);
        const used: abilities.Use = .{
            .player = 0,
            .owner = .{ .unit = 1 },
            .ability = ability,
            .acting_unit = 1,
            .targets = &.{},
            .path = .{ .to = .{ .x = start.x + 200, .y = start.y } },
        };
        fixture.state.lookup = &listening;
        var ctx: Ctx = .{
            .exec = &fixture.exec,
            .reader = fixture.exec.reader(),
            .player = 0,
            .ability = ability,
            .use = used,
            .resolving_floor = @intCast(fixture.state.resolving.len),
        };
        try abilities.ability(ability).resolve.?(&ctx, used);
        try expectEqual(start.x + 200, fixture.leader().x);
        try expectEqual(0, fixture.state.public.findUnit(1).?.effects.len);
        const expected = [_]TriggerKind{ .action_started, .action_resolved };
        try expectEqualSlices(TriggerKind, &expected, heard());
        try std.testing.expect(!eligibility.actionTaken(&fixture.state.public, 1));
    }
}

test "a forfeited command no longer runs: its deferred state becomes a turn that ends" {
    var fixture: Fixture = undefined;
    try fixture.init(.assault);
    defer fixture.arena.deinit();
    try fixture.turn(.before_action);
    try stack.wait(&fixture.exec, .{ .activation = .{ .unit = 1, .waiting = .{ .deferred = .{
        .turn = .{ .stage = .in_action, .action = .charge },
        .command = .{ .hold = .{ .unit = 1 } },
    } } } });
    try activation.forfeit(&fixture.exec, 1);
    const forfeited = fixture.state.resolving[0].kind.activation.waiting.turn;
    try expectEqual(null, forfeited.action);
    try std.testing.expect(forfeited.ends);
    try expectEqual(.in_action, forfeited.stage);
}

test "a forfeited hidden command stays revealing" {
    var fixture: Fixture = undefined;
    try fixture.init(.assault);
    defer fixture.arena.deinit();
    try fixture.turn(.before_action);
    try stack.wait(&fixture.exec, .{ .activation = .{
        .unit = 1,
        .waiting = .{ .revealing = .{ .action = .charge } },
    } });
    try activation.forfeit(&fixture.exec, 1);
    const hidden = fixture.state.resolving[0].kind.activation.waiting.revealing;
    try expectEqual(null, hidden.action);
    try std.testing.expect(hidden.ends);
}
