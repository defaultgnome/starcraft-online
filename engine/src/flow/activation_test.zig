//! The Triggers of an Activation, heard by test-only passive code on printed abilities.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const activation = @import("activation.zig");
const use = @import("../abilities/use.zig");
const Ctx = @import("../abilities/ctx.zig").Ctx;
const Command = @import("../command.zig").Command;
const Decision = @import("../decision.zig").Decision;
const Exec = @import("../exec.zig").Exec;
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
    try ctx.choose(.{ .player = occasion.player, .option_count = 2, .default = 0 });
}

fn hearAnswer(_: *Ctx, _: Ctx.Waiting, _: u8) Exec.Error!void {}

/// Regeneration asks a Choice as its Unit is Activated.
fn asking(id: data.AbilityId) abilities.Ability {
    if (id != .regeneration) return abilities.ability(id);
    return .{
        .kind = .passive,
        .triggers = &.{.activation_started},
        .on = askWhich,
        .resume_ = hearAnswer,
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
        fixture.exec = .{ .arena = arena, .state = &fixture.state };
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
        try fixture.exec.pushDecision(.{ .unit_turn = turned });
    }

    /// Resumes the Activation's Resolutions that no Decision holds back, as `step` would.
    fn drain(fixture: *Fixture, lookup: *const abilities.Lookup) !void {
        for (0..16) |_| {
            const resolving = fixture.state.resolving;
            if (resolving.len == 0) return;
            const top = resolving[resolving.len - 1];
            if (top.waits_on_depth <= fixture.state.public.decisions.len) return;
            var waiting = fixture.exec.popResolution().kind.activation;
            try activation.resumeWith(lookup, &fixture.exec, &waiting);
        }
        unreachable;
    }

    fn leader(fixture: *const Fixture) @import("../geometry.zig").Point {
        return fixture.state.public.findUnit(1).?.models[0].position;
    }
};

fn move(to_x: i32) Command {
    return .{ .move = .{ .unit = 1, .to = .{ .x = to_x, .y = start.y } } };
}

test "a command waits for what its Activation's Triggers ask, then runs" {
    var fixture: Fixture = undefined;
    try fixture.init(.movement);
    defer fixture.arena.deinit();
    const exec = &fixture.exec;
    try expectEqual(null, try activation.commandWith(&asking, exec, 0, move(start.x + 200)));
    try expectEqual(2, fixture.state.public.decisionTop().?.choice.option_count);
    // The Unit has not moved, and cannot act again meanwhile.
    try expectEqual(start.x, fixture.leader().x);
    try expectEqual(null, try use.chooseWith(asking, exec, 0, 1));
    try fixture.drain(&asking);
    try expectEqual(start.x + 200, fixture.leader().x);
    try expectEqual(.movement, fixture.state.public.findUnit(1).?.activated_in.?);
}

test "a waiting command is judged as the game stood, and refused at once" {
    var fixture: Fixture = undefined;
    try fixture.init(.movement);
    defer fixture.arena.deinit();
    const refused = try activation.commandWith(&asking, &fixture.exec, 0, move(start.x + 2500));
    try std.testing.expect(refused != null);
}

test "R-100 an Action starts once, not again for each Ranged Attack Batch" {
    for ([_]bool{ false, true }) |further| {
        var fixture: Fixture = undefined;
        try fixture.init(.assault);
        defer fixture.arena.deinit();
        try fixture.turn(if (further) .in_action else .before_action);
        // The Roach's own Unit is no target: refused, after its Triggers.
        const attack: Command = .{ .ranged_attack = .{ .unit = 1, .target = 1, .weapon = 0 } };
        _ = try activation.commandWith(&listening, &fixture.exec, 0, attack);
        const expected: []const TriggerKind = if (further) &.{} else &.{.action_started};
        try expectEqualSlices(TriggerKind, expected, heard());
    }
}

test "a Ranged Attack ended between Batches resolves before the Activation ends" {
    var fixture: Fixture = undefined;
    try fixture.init(.assault);
    defer fixture.arena.deinit();
    try fixture.turn(.in_action);
    try activation.endActivationWith(&listening, &fixture.exec, 1);
    const expected = [_]TriggerKind{ .action_resolved, .activation_ending };
    try expectEqualSlices(TriggerKind, &expected, heard());
}

test "a failed Charge resolves its Action before the Activation ends" {
    var fixture: Fixture = undefined;
    try fixture.init(.assault);
    defer fixture.arena.deinit();
    try fixture.turn(.before_action);
    // As the `declare_charge` command waits beneath the Charge.
    try fixture.exec.pushResolution(.{ .activation = .{ .unit = 1, .action = .charge } });
    try activation.endActivationWith(&listening, &fixture.exec, 1);
    try fixture.drain(&listening);
    const expected = [_]TriggerKind{ .action_resolved, .activation_ending };
    try expectEqualSlices(TriggerKind, &expected, heard());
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
    try std.testing.expect(!activation.actionTaken(&fixture.state.public, 1));
    // As `handleActivationCommand` waits on a `use_ability` before the Action.
    try fixture.exec.pushResolution(.{ .activation = .{ .unit = 1, .stage = .before_action } });
    try activation.consumeAction(&listening, &fixture.exec, 1);
    try expectEqual(0, fixture.state.public.findUnit(1).?.effects.len);
    try fixture.drain(&listening);
    // No ability is left to use after the Action, so the Activation is over.
    try expectEqual(.movement, fixture.state.public.findUnit(1).?.activated_in.?);
    const expected = [_]TriggerKind{ .action_started, .action_resolved, .activation_ending };
    try expectEqualSlices(TriggerKind, &expected, heard());
}
