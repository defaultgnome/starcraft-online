//! Game tests: Reactions.

const std = @import("std");
const engine = @import("engine");
const data = @import("data");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// A Base radius, in 1/100 inch.
fn radius(profile: data.UnitProfileId) i32 {
    const card = &data.units[@backingInt(profile)];
    return engine.geometry.baseRadiusFromMillimetres(card.base_diameter_mm);
}

/// Player 0 charges Unit 1; player 1 has Marauders (Unit 3) near the charged Unit 2.
const Charge = struct {
    s: GameScenario,

    const charger = 1;
    const charged = 2;
    const marauders = 3;

    /// `gap` is between the Bases of the Marauders and the charged friend, in 1/100 inch.
    fn init(gap: i32) !Charge {
        var s = GameScenario.init(open_ground);
        errdefer s.deinit();
        _ = try s.unit(0, .marauder, 1, &.{});
        _ = try s.unit(1, .marine, 1, &.{});
        _ = try s.unit(1, .marauder, 1, &.{});
        try s.place(charger, &.{.{ .x = 3000, .y = 1000 }});
        try s.place(charged, &.{.{ .x = 2000, .y = 1000 }});
        const x = 2000 - gap - radius(.marine) - radius(.marauder);
        try s.place(marauders, &.{.{ .x = x, .y = 1000 }});
        // Resource 1.
        s.state.public.players[1].cards = &.{
            .{ .card = .{ .faction = .terran_armed_forces } },
        };
        try s.phase(1, .assault);
        try s.apply(.{ .unit_activated = .{ .unit = charger } });
        try s.decide(.{ .unit_turn = .{ .player = 0, .unit = charger, .stage = .in_action } });
        return .{ .s = s };
    }

    fn declare(c: *Charge, targets: []const engine.UnitId) !void {
        var exec: engine.Exec = .{ .arena = c.s.arena.allocator(), .state = &c.s.state };
        try engine.reactions.offer(&exec, .{
            .charge_declared = .{ .unit = charger, .targets = targets },
        });
    }

    fn window(c: *const Charge) ?engine.Decision.ReactionWindow {
        const top = c.s.state.public.decisionTop() orelse return null;
        return if (top == .reaction_window) top.reaction_window else null;
    }
};

const shells: engine.Command = .{ .react = .{
    .unit = Charge.marauders,
    .ability = .concussive_shells,
    .payment = &.{0},
} };

test "Concussive Shells opens a window for the defender and slows the charger" {
    var c = try Charge.init(700);
    defer c.s.deinit();
    try c.declare(&.{Charge.charged});
    const window = c.window().?;
    try expectEqual(1, window.player);
    const charge = window.trigger.charge_declared;
    try expectEqual(Charge.charger, charge.unit);
    try std.testing.expectEqualSlices(engine.UnitId, &.{Charge.charged}, charge.targets);
    // The view alone gives the client the server's list.
    const listed = try engine.query.eligibleReactions(
        c.s.arena.allocator(),
        &c.s.state.public,
        window.player,
        window.trigger,
    );
    try expectEqual(1, listed.len);
    try expectEqual(.concussive_shells, listed[0].ability);

    const speed_before = engine.characteristics.speed(&c.s.reader(), Charge.charger).?;
    const result = try c.s.command(1, shells);
    try expect(result == .accepted);
    try expectEqual(null, c.window());
    const speed_after = engine.characteristics.speed(&c.s.reader(), Charge.charger).?;
    try expectEqual(speed_before - 2, speed_after);
    try expect(c.s.state.public.players[1].reaction_used);
    try expect(c.s.state.public.players[1].cards[0].exhausted);
}

test "a declared Charge waits for Concussive Shells and rolls with the slowed Speed" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    try s.phase(1, .assault);
    const roach = try s.unit(0, .roach, 2, &.{});
    const marauder = try s.unit(1, .marauder, 1, &.{});
    try s.place(roach, &.{ .{ .x = 1000, .y = 1000 }, .{ .x = 860, .y = 1000 } });
    // 6.5 inches of travel to Engagement Range: Speed 4 and a 3 would arrive.
    const x = 1000 + 750 + radius(.roach) + radius(.marauder);
    try s.place(marauder, &.{.{ .x = x, .y = 1000 }});
    s.state.public.players[1].cards = &.{.{ .card = .{ .faction = .terran_armed_forces } }};
    try s.decide(.{ .activation = .{ .player = 0 } });
    try s.forceDice(&.{3});

    const charge: engine.Command = .{ .declare_charge = .{
        .unit = roach,
        .targets = &.{marauder},
    } };
    try expect((try s.command(0, charge)) == .accepted);
    try expectEqual(1, s.state.public.decisionTop().?.reaction_window.player);
    const answered = try s.command(1, .{ .react = .{
        .unit = marauder,
        .ability = .concussive_shells,
        .payment = &.{0},
    } });
    var failed = false;
    for (answered.accepted) |event| {
        if (event == .charge_failed) failed = true;
    }
    try expect(failed);
    try expectEqual(1, s.state.public.decisionTop().?.activation.player);
    try expectEqual(0, s.state.resolving.len);
}

test "no window when the Reaction cannot be paid" {
    var c = try Charge.init(700);
    defer c.s.deinit();
    c.s.state.public.players[1].cards = &.{
        .{ .card = .{ .faction = .terran_armed_forces }, .exhausted = true },
    };
    try c.declare(&.{Charge.charged});
    try expectEqual(null, c.window());
    try expectEqual(0, c.s.state.resolving.len);
}

test "Concussive Shells reaches a charged friend at 8 inches and no further" {
    var near = try Charge.init(800);
    defer near.s.deinit();
    try near.declare(&.{Charge.charged});
    try expect(near.window() != null);

    var far = try Charge.init(801);
    defer far.s.deinit();
    try far.declare(&.{Charge.charged});
    try expectEqual(null, far.window());
    // The Marauders themselves are charged, however far the other friend.
    try far.declare(&.{Charge.marauders});
    try expect(far.window() != null);
}

test "a refused Reaction changes nothing, and declining closes the window" {
    var c = try Charge.init(700);
    defer c.s.deinit();
    try c.declare(&.{Charge.charged});
    var unpaid = shells;
    unpaid.react.payment = &.{};
    try expectEqual(.cost_unpaid, (try c.s.command(1, unpaid)).rejected);
    var wrong = shells;
    wrong.react.unit = Charge.charged;
    try expectEqual(.not_eligible_now, (try c.s.command(1, wrong)).rejected);
    var enemy = shells;
    enemy.react.unit = Charge.charger;
    try expectEqual(.unit_not_yours, (try c.s.command(1, enemy)).rejected);
    var aimed = shells;
    aimed.react.targets = &.{.{ .unit = Charge.charger }};
    try expectEqual(.target_illegal, (try c.s.command(1, aimed)).rejected);

    try expect((try c.s.command(1, .decline_reaction)) == .accepted);
    try expectEqual(null, c.window());
    try expectEqual(0, c.s.state.resolving.len);
    try expect(!c.s.state.public.players[1].reaction_used);
}

test "a timeout declines the window" {
    var c = try Charge.init(700);
    defer c.s.deinit();
    try c.declare(&.{Charge.charged});
    try expect((try c.s.command(1, .timeout)) == .accepted);
    try expectEqual(null, c.window());
}

test "a named Reaction is used once per Round by a Unit, across Phases" {
    var c = try Charge.init(700);
    defer c.s.deinit();
    try c.declare(&.{Charge.charged});
    try expect((try c.s.command(1, shells)) == .accepted);
    try c.s.apply(.phase_cleaned_up);
    c.s.state.public.players[1].cards = &.{
        .{ .card = .{ .faction = .terran_armed_forces } },
    };
    try expect(!c.s.state.public.players[1].reaction_used);
    try c.declare(&.{Charge.charged});
    try expectEqual(null, c.window());
}

test "triggers that arrive while a window is open wait their turn in one queue" {
    var c = try Charge.init(700);
    defer c.s.deinit();
    try c.declare(&.{Charge.charged});
    try c.declare(&.{Charge.marauders});
    // The turn and one window.
    try expectEqual(2, c.s.state.public.decisions.len);
    try expectEqual(1, c.s.state.resolving.len);
    try expectEqual(Charge.charged, c.window().?.trigger.charge_declared.targets[0]);
    try expect((try c.s.command(1, .decline_reaction)) == .accepted);
    try expectEqual(Charge.marauders, c.window().?.trigger.charge_declared.targets[0]);
}

test "the queue behind an open window holds as many Triggers as the board can destroy" {
    var c = try Charge.init(700);
    defer c.s.deinit();
    try c.declare(&.{Charge.charged});
    // Past the old limit of 64, up to the named one.
    for (1..engine.reactions.queued_triggers_max) |_| try c.declare(&.{Charge.charged});
    try expect(c.window() != null);
    try expectEqual(1, c.s.state.resolving.len);
}
