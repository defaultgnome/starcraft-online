//! Game tests: Activations, Phases and timeouts.

const std = @import("std");
const engine = @import("engine");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// A one-Model Marine Unit on the battlefield.
fn marine(s: *GameScenario, owner: engine.PlayerId, x: i32, y: i32) !engine.UnitId {
    const id = try s.unit(owner, .marine, 1, &.{});
    try s.place(id, &.{.{ .x = x, .y = y }});
    return id;
}

fn begin(s: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    try s.phase(1, phase);
    try s.decide(.{ .activation = .{ .player = player } });
}

fn accept(s: *GameScenario, player: engine.PlayerId, command: engine.Command) !void {
    const result = try s.command(player, command);
    try expect(result == .accepted);
}

fn refuse(
    s: *GameScenario,
    player: engine.PlayerId,
    command: engine.Command,
    why: engine.Rejection,
) !void {
    const result = try s.command(player, command);
    try expectEqual(why, result.rejected);
}

fn hold(unit: engine.UnitId) engine.Command {
    return .{ .hold = .{ .unit = unit } };
}

fn top(s: *GameScenario) engine.Decision {
    return s.state.public.decisionTop().?;
}

fn find(s: *GameScenario, id: engine.UnitId) *const engine.Unit {
    return s.state.public.findUnit(id).?;
}

test "Hold marks the Unit and the turn goes to the other player" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const first = try marine(&s, 0, 500, 500);
    _ = try marine(&s, 0, 500, 900);
    const enemy = try marine(&s, 1, 3000, 500);
    try begin(&s, .movement, 0);
    try expect(engine.legalActions(&s.state.public, first).len > 0);
    try accept(&s, 0, hold(first));
    try expectEqual(.movement, find(&s, first).activated_in.?);
    try expectEqual(1, top(&s).activation.player);
    try accept(&s, 1, hold(enemy));
    try expectEqual(0, top(&s).activation.player);
    try refuse(&s, 0, hold(first), .already_activated);
}

test "a command must name a Unit of the player's that can take that Action now" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const first = try marine(&s, 0, 500, 500);
    const enemy = try marine(&s, 1, 3000, 500);
    const reserves = try s.unit(0, .marine, 1, &.{});
    try begin(&s, .movement, 0);
    try refuse(&s, 0, hold(99), .unit_not_found);
    try refuse(&s, 0, hold(enemy), .unit_not_yours);
    try refuse(&s, 0, hold(reserves), .unit_in_reserves);
    const to: engine.geometry.Point = .{ .x = 0, .y = 0 };
    try refuse(&s, 0, .{ .run = .{ .unit = first, .to = to } }, .not_eligible_now);
    try refuse(&s, 0, .{ .deploy = .{ .unit = first, .to = to } }, .not_eligible_now);
    try refuse(&s, 0, .end_activation, .wrong_decision);
}

test "after one player passes the other finishes alone, then the next Phase starts" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const first = try marine(&s, 0, 500, 500);
    const second = try marine(&s, 0, 500, 900);
    const enemy = try marine(&s, 1, 3000, 500);
    try begin(&s, .movement, 1);
    // The first to Pass takes the First Player Marker (8.2.1).
    try accept(&s, 1, .pass);
    try expectEqual(1, s.state.public.first_player);
    try expectEqual(.movement, find(&s, enemy).activated_in.?);
    try expectEqual(0, top(&s).activation.player);
    try accept(&s, 0, hold(first));
    try expectEqual(0, top(&s).activation.player);
    try accept(&s, 0, hold(second));
    // No Unit left: player 0 must Pass, and both having passed, the Assault Phase begins.
    try expectEqual(.assault, s.state.public.phase);
    try expectEqual(1, s.state.public.first_player);
    try expect(!s.state.public.players[0].passed);
    try expectEqual(1, top(&s).choice.player);
    try expectEqual(.first_activation, top(&s).choice.kind);
}

test "R-059 the holder of the First Player Marker chooses, and by default goes first" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try marine(&s, 0, 500, 500);
    _ = try marine(&s, 1, 3000, 500);
    try begin(&s, .movement, 0);
    try accept(&s, 0, .pass);
    try accept(&s, 1, .pass);
    try expectEqual(0, top(&s).choice.option_default);
    try refuse(&s, 0, .{ .choose = .{ .option = 2 } }, .wrong_decision);
    try accept(&s, 0, .{ .choose = .{ .option = 1 } });
    try expectEqual(1, top(&s).activation.player);
    try expectEqual(1, s.state.public.decisions.len);
}

test "a locked First Player Marker is not claimed by passing" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try marine(&s, 0, 500, 500);
    _ = try marine(&s, 1, 3000, 500);
    try begin(&s, .movement, 1);
    try s.apply(.{ .first_player_set = .{ .player = 0, .locked = true } });
    try accept(&s, 1, .pass);
    try expectEqual(0, s.state.public.first_player);
}

test "the Assault Phase activates only Units on the battlefield" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const first = try marine(&s, 0, 500, 500);
    const reserves = try s.unit(0, .marine, 1, &.{});
    _ = try s.unit(1, .marine, 1, &.{});
    try begin(&s, .assault, 0);
    try refuse(&s, 0, hold(reserves), .unit_in_reserves);
    try accept(&s, 0, hold(first));
    // Neither side has anything left, so the game moves through Combat into Scoring.
    try expectEqual(.scoring, s.state.public.phase);
    try expectEqual(0, s.state.public.decisions.len);
}

test "a Disengage takes the Ranged Attack and the Charge" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const first = try marine(&s, 0, 500, 500);
    const enemy = try marine(&s, 1, 3000, 500);
    try begin(&s, .assault, 0);
    try s.apply(.{ .disengaged = .{ .unit = first, .penalty = true } });
    const shot: engine.Command = .{
        .ranged_attack = .{ .unit = first, .target = enemy, .weapon = 0 },
    };
    try refuse(&s, 0, shot, .not_eligible_now);
    const charge: engine.Command = .{ .declare_charge = .{ .unit = first, .targets = &.{enemy} } };
    try refuse(&s, 0, charge, .not_eligible_now);
}

test "the Combat Phase activates only Engaged Units, and no one passes while one remains" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const fighting = try marine(&s, 0, 1000, 1000);
    const idle = try marine(&s, 0, 500, 2000);
    const enemy = try marine(&s, 1, 1150, 1000);
    try begin(&s, .combat, 0);
    try expectEqual(1, engine.legalActions(&s.state.public, fighting).len);
    try expectEqual(0, engine.legalActions(&s.state.public, idle).len);
    try refuse(&s, 0, .pass, .pass_not_allowed);
    const attack: engine.Command = .{
        .close_combat_attack = .{ .unit = idle, .target = enemy, .weapon = 0 },
    };
    try refuse(&s, 0, attack, .unit_not_engaged);
}

test "a Unit freed before activating effectively passes" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try marine(&s, 0, 1000, 1000);
    const enemy = try marine(&s, 1, 1150, 1000);
    try begin(&s, .combat, 1);
    try s.apply(.{ .unit_activated = .{ .unit = enemy } });
    try s.decide(.{ .unit_turn = .{ .player = 1, .unit = enemy, .stage = .after_action } });
    try s.apply(.{ .model_removed = .{ .unit = enemy, .model = 0 } });
    try accept(&s, 1, .end_activation);
    try expectEqual(.scoring, s.state.public.phase);
}

test "ending an Activation drops what lasted only that long" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const first = try marine(&s, 0, 500, 500);
    const enemy = try marine(&s, 1, 3000, 500);
    try begin(&s, .assault, 0);
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = first, .stage = .in_action } });
    try s.apply(.{ .effect_added = .{ .unit = enemy, .effect = .{
        .source = .stimpack,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = 2 } },
        .expires = .end_of_activation,
    } } });
    try refuse(&s, 0, .pass, .pass_not_allowed);
    try accept(&s, 0, .end_activation);
    try expectEqual(0, find(&s, enemy).effects.len);
    try expectEqual(.assault, find(&s, first).activated_in.?);
    try expectEqual(1, top(&s).activation.player);
}

test "an Activation does not end before its Action" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const first = try marine(&s, 0, 500, 500);
    try begin(&s, .assault, 0);
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = first, .stage = .before_action } });
    try refuse(&s, 0, .end_activation, .not_eligible_now);
}

test "R-062 a timeout at an activation is a Pass" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const first = try marine(&s, 0, 500, 500);
    _ = try marine(&s, 1, 3000, 500);
    try begin(&s, .movement, 0);
    try accept(&s, 0, .timeout);
    try expect(s.state.public.players[0].passed);
    try expectEqual(.movement, find(&s, first).activated_in.?);
    try expectEqual(1, top(&s).activation.player);
}

test "R-062 in the Combat Phase the eligible Unit with the lowest id attacks" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try marine(&s, 0, 3000, 2000);
    const fighting = try marine(&s, 0, 1000, 1000);
    _ = try marine(&s, 1, 1150, 1000);
    try begin(&s, .combat, 0);
    const result = try s.command(0, .timeout);
    try expectEqual(fighting, result.accepted[0].unit_activated.unit);
}

test "a timeout in a Unit Turn ends it, holding if there was no Action yet" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    const first = try marine(&s, 0, 500, 500);
    _ = try marine(&s, 1, 3000, 500);
    try begin(&s, .movement, 0);
    try s.decide(.{ .unit_turn = .{ .player = 0, .unit = first, .stage = .before_action } });
    try accept(&s, 0, .timeout);
    try expectEqual(.movement, find(&s, first).activated_in.?);
    try expectEqual(1, top(&s).activation.player);
}

test "a timeout at a Choice takes its default" {
    var s = GameScenario.init(open_ground);
    defer s.deinit();
    _ = try marine(&s, 0, 500, 500);
    _ = try marine(&s, 1, 3000, 500);
    try s.decide(.{ .choice = .{
        .player = 0,
        .option_count = 2,
        .option_default = 1,
        .kind = .first_activation,
    } });
    try accept(&s, 0, .timeout);
    try expectEqual(1, top(&s).activation.player);
}
