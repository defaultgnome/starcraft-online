//! Rules about who reacts when, tried with test-only Reaction code on printed abilities.

const std = @import("std");
const data = @import("data");
const abilities = @import("abilities.zig");
const ids = @import("ids.zig");
const reactions = @import("reactions.zig");
const casualties = @import("attack/casualties.zig");
const TriggerKind = @import("trigger.zig").TriggerKind;
const CardState = @import("player.zig").CardState;
const Command = @import("command.zig").Command;
const Exec = @import("exec.zig").Exec;
const Model = @import("unit.zig").Model;
const Reader = @import("abilities/reader.zig").Reader;
const State = @import("state.zig").State;
const Trigger = @import("trigger.zig").Trigger;
const Unit = @import("unit.zig").Unit;
const expectEqual = std.testing.expectEqual;

/// Infantry Armor (Engineering Bay), Life Support (Medic) and Dark Swarm (Defiler, REPEATABLE)
/// answer any attack and do nothing.
fn testLookup(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .infantry_armor, .life_support, .dark_swarm => .{
            .kind = .reaction,
            .triggers = &.{ .attack_declared, .model_destroyed, .unit_destroyed },
            .eligible = always,
            .resolve = nothing,
        },
        else => abilities.Ability.todo(.passive),
    };
}

fn always(_: *const Reader, _: abilities.Occasion) bool {
    return true;
}

fn nothing(_: *@import("abilities/ctx.zig").Ctx, _: abilities.Use) Exec.Error!void {}

const attack: Trigger = .{ .attack_declared = .{ .unit = 1, .weapon = "C-14 Rifle", .target = 2 } };

const model: Model = .{
    .position = .{ .x = 1000, .y = 1000 },
    .base = .{ .circle = .{ .radius = 63 } },
    .damage = 0,
};

/// Engineering Bay prints Infantry Armor; both cards pay.
const cards = [_]CardState{
    .{ .card = .{ .tactical = .engineering_bay } },
    .{ .card = .{ .tactical = .barracks_proxy } },
};

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// Unit 1 is player 0's, Unit 2 player 1's. Player 0 is the Active Player; both hold cards.
    fn init(fixture: *Fixture, first: data.UnitProfileId, second: data.UnitProfileId) !void {
        fixture.arena = .init(std.testing.allocator);
        const arena = fixture.arena.allocator();
        const setup: @import("setup.zig").Setup = .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{},
        };
        fixture.state = try @import("game.zig").handBuiltGame(arena, setup, .current, 42);
        var other = model;
        other.position.x = 2000;
        fixture.state.public.units = try arena.dupe(Unit, &.{
            .{
                .id = 1,
                .owner = 0,
                .profile = first,
                .deployed = true,
                .models = try arena.dupe(Model, &.{model}),
            },
            .{
                .id = 2,
                .owner = 1,
                .profile = second,
                .deployed = true,
                .models = try arena.dupe(Model, &.{other}),
            },
        });
        fixture.state.public.decisions = &.{};
        fixture.state.resolving = &.{};
        fixture.state.public.phase = .assault;
        fixture.state.public.active_player = 0;
        for (&fixture.state.public.players) |*player| player.cards = &cards;
        fixture.exec = .{ .arena = arena, .state = &fixture.state };
    }

    fn reactor(fixture: *const Fixture) ?ids.PlayerId {
        const top = fixture.state.public.decisionTop() orelse return null;
        return top.reaction_window.player;
    }

    fn offer(fixture: *Fixture) !void {
        try reactions.offerWith(testLookup, &fixture.exec, attack);
    }

    fn react(fixture: *Fixture, sent: Command.React) !?@import("rejection.zig").Rejection {
        const player = fixture.reactor().?;
        return reactions.reactWith(testLookup, &fixture.exec, player, sent);
    }

    /// What `step` does once a window is answered.
    fn drive(fixture: *Fixture) !void {
        var resolution = fixture.exec.popResolution();
        const waiting = &resolution.kind.reaction_offer;
        try reactions.resumeWith(testLookup, &fixture.exec, waiting);
    }

    fn decline(fixture: *Fixture) !void {
        const player = fixture.reactor().?;
        try expectEqual(null, try reactions.handleDecline(&fixture.exec, player));
        try fixture.drive();
    }
};

test "the Active Player's window comes first when both can react, then the opponent's" {
    var fixture: Fixture = undefined;
    try fixture.init(.medic, .medic);
    defer fixture.arena.deinit();
    fixture.state.public.active_player = 1;
    try fixture.offer();
    try expectEqual(1, fixture.reactor().?);
    try fixture.decline();
    try expectEqual(0, fixture.reactor().?);
    try fixture.decline();
    try expectEqual(null, fixture.reactor());
}

test "a window opened mid-removal lets the removal finish and queues what follows" {
    var fixture: Fixture = undefined;
    try fixture.init(.marine, .medic);
    defer fixture.arena.deinit();
    const arena = fixture.arena.allocator();
    const units = try arena.dupe(Unit, fixture.state.public.units);
    var other = units[1].models[0];
    other.position.x = 2200;
    units[1].models = try arena.dupe(Model, &.{ units[1].models[0], other });
    fixture.state.public.units = units;
    try fixture.offer();
    try casualties.destroy(&fixture.exec, 2, &.{ 0, 1 }, false);
    try std.testing.expect(fixture.state.public.findUnit(2).?.destroyed);
    // One window and one Resolution, whatever the removal said.
    try expectEqual(1, fixture.state.public.decisions.len);
    try expectEqual(1, fixture.state.resolving.len);
    const queued = fixture.state.resolving[0].kind.reaction_offer.triggers;
    try expectEqual(4, queued.len);
    try expectEqual(.model_destroyed, @as(TriggerKind, queued[1]));
    try expectEqual(.model_destroyed, @as(TriggerKind, queued[2]));
    try expectEqual(.unit_destroyed, @as(TriggerKind, queued[3]));
    // The open window is still the first one, the Active Player's.
    try expectEqual(0, fixture.reactor().?);
    try fixture.decline();
    // Player 1 has no Unit left, so only player 0 hears of the removals.
    try expectEqual(0, fixture.reactor().?);
    const window = fixture.state.public.decisionTop().?.reaction_window;
    try expectEqual(.model_destroyed, @as(TriggerKind, window.trigger));
}

test "a card Reaction opens no window once every Unit has used it" {
    var fixture: Fixture = undefined;
    try fixture.init(.marine, .marine);
    defer fixture.arena.deinit();
    fixture.state.public.players[0].cards = &.{};
    const units = try fixture.arena.allocator().dupe(Unit, fixture.state.public.units);
    units[1].used_round = &.{.infantry_armor};
    fixture.state.public.units = units;
    try fixture.offer();
    try expectEqual(null, fixture.reactor());
}

test "R-076 outside an Activation the First Player Marker's holder is asked first" {
    var fixture: Fixture = undefined;
    try fixture.init(.medic, .medic);
    defer fixture.arena.deinit();
    fixture.state.public.active_player = null;
    fixture.state.public.first_player = 1;
    try fixture.offer();
    try expectEqual(1, fixture.reactor().?);
}

test "a player who reacted with Infantry Armor is not offered Life Support" {
    var fixture: Fixture = undefined;
    try fixture.init(.marine, .medic);
    defer fixture.arena.deinit();
    fixture.state.public.players[0].cards = &.{};
    try fixture.offer();
    const armor: Command.React = .{ .unit = 2, .ability = .infantry_armor };
    try expectEqual(null, try fixture.react(armor));
    try fixture.drive();
    fixture.state.public.players[1].cards = &cards;
    try fixture.offer();
    try expectEqual(null, fixture.reactor());
}

test "a REPEATABLE Reaction is still one per Activation, and comes back in the next" {
    var fixture: Fixture = undefined;
    try fixture.init(.marine, .defiler);
    defer fixture.arena.deinit();
    fixture.state.public.players[0].cards = &.{};
    fixture.state.public.players[1].cards = cards[1..];
    try fixture.offer();
    const swarm: Command.React = .{ .unit = 2, .ability = .dark_swarm, .payment = &.{0} };
    try expectEqual(null, try fixture.react(swarm));
    try fixture.drive();
    fixture.state.public.players[1].cards = cards[1..];
    try fixture.offer();
    try expectEqual(null, fixture.reactor());
    try fixture.exec.emit(.{ .unit_activated = .{ .unit = 1 } });
    try fixture.offer();
    try expectEqual(1, fixture.reactor().?);
}
