//! Game tests: Activations, Phases and timeouts.

const std = @import("std");
const engine = @import("engine");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const open_ground: engine.Battlefield = .{ .width = 4400, .height = 3000, .terrain = &.{} };

/// A one-Model Marine Unit on the battlefield.
fn marine(scenario: *GameScenario, owner: engine.PlayerId, x: i32, y: i32) !engine.UnitId {
    const id = try scenario.unit(owner, .marine, 1, &.{});
    try scenario.place(id, &.{.{ .x = x, .y = y }});
    return id;
}

fn begin(scenario: *GameScenario, phase: engine.Phase, player: engine.PlayerId) !void {
    try scenario.phase(1, phase);
    try scenario.decide(.{ .activation = .{ .player = player } });
}

fn accept(scenario: *GameScenario, player: engine.PlayerId, command: engine.Command) !void {
    const result = try scenario.command(player, command);
    try expect(result == .accepted);
}

fn refuse(
    scenario: *GameScenario,
    player: engine.PlayerId,
    command: engine.Command,
    why: engine.Rejection,
) !void {
    const result = try scenario.command(player, command);
    try expectEqual(why, result.rejected);
}

fn hold(unit: engine.UnitId) engine.Command {
    return .{ .hold = .{ .unit = unit } };
}

fn top(scenario: *GameScenario) engine.Decision {
    return scenario.state.public.decisionTop().?;
}

fn find(scenario: *GameScenario, id: engine.UnitId) *const engine.Unit {
    return scenario.state.public.findUnit(id).?;
}

test "Hold marks the Unit and the turn goes to the other player" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    _ = try marine(&scenario, 0, 500, 900);
    const enemy = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 0);
    try expect(engine.legalActions(&scenario.state.public, mover).len > 0);
    try accept(&scenario, 0, hold(mover));
    try expectEqual(.movement, find(&scenario, mover).activated_in.?);
    try expectEqual(1, top(&scenario).activation.player);
    try accept(&scenario, 1, hold(enemy));
    try expectEqual(0, top(&scenario).activation.player);
    try refuse(&scenario, 0, hold(mover), .already_activated);
}

test "a command must name a Unit of the player's that can take that Action now" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    const enemy = try marine(&scenario, 1, 3000, 500);
    const reserves = try scenario.unit(0, .marine, 1, &.{});
    try begin(&scenario, .movement, 0);
    try refuse(&scenario, 0, hold(99), .unit_not_found);
    try refuse(&scenario, 0, hold(enemy), .unit_not_yours);
    try refuse(&scenario, 0, hold(reserves), .unit_in_reserves);
    const to: engine.geometry.Point = .{ .x = 0, .y = 0 };
    try refuse(&scenario, 0, .{ .run = .{ .unit = mover, .to = to } }, .not_eligible_now);
    try refuse(&scenario, 0, .{ .deploy = .{ .unit = mover, .to = to } }, .not_eligible_now);
    try refuse(&scenario, 0, .end_activation, .wrong_decision);
}

test "after one player passes the other finishes alone, then the next Phase starts" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    const second = try marine(&scenario, 0, 500, 900);
    const enemy = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 1);
    // The first to Pass takes the First Player Marker (8.2.1).
    try accept(&scenario, 1, .pass);
    try expectEqual(1, scenario.state.public.first_player);
    try expectEqual(.movement, find(&scenario, enemy).activated_in.?);
    try expectEqual(0, top(&scenario).activation.player);
    try accept(&scenario, 0, hold(mover));
    try expectEqual(0, top(&scenario).activation.player);
    try accept(&scenario, 0, hold(second));
    // No Unit left: player 0 must Pass, and both having passed, the Assault Phase begins.
    try expectEqual(.assault, scenario.state.public.phase);
    try expectEqual(1, scenario.state.public.first_player);
    try expect(!scenario.state.public.players[0].passed);
    try expectEqual(1, top(&scenario).choice.player);
    try expectEqual(.first_activation, top(&scenario).choice.kind);
}

test "R-059 the holder of the First Player Marker chooses, and by default goes first" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    _ = try marine(&scenario, 0, 500, 500);
    _ = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 0);
    try accept(&scenario, 0, .pass);
    try accept(&scenario, 1, .pass);
    try expectEqual(0, top(&scenario).choice.option_default);
    try refuse(&scenario, 0, .{ .choose = .{ .option = 2 } }, .wrong_decision);
    try accept(&scenario, 0, .{ .choose = .{ .option = 1 } });
    try expectEqual(1, top(&scenario).activation.player);
    try expectEqual(1, scenario.state.public.decisions.len);
}

test "a locked First Player Marker is not claimed by passing" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    _ = try marine(&scenario, 0, 500, 500);
    _ = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 1);
    try scenario.apply(.{ .first_player_set = .{ .player = 0, .locked = true } });
    try accept(&scenario, 1, .pass);
    try expectEqual(0, scenario.state.public.first_player);
}

test "the Assault Phase activates only Units on the battlefield" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    const reserves = try scenario.unit(0, .marine, 1, &.{});
    _ = try scenario.unit(1, .marine, 1, &.{});
    try begin(&scenario, .assault, 0);
    try refuse(&scenario, 0, hold(reserves), .unit_in_reserves);
    try accept(&scenario, 0, hold(mover));
    // Neither side has anything left, so the game moves through Combat and Scoring.
    try expectEqual(2, scenario.state.public.round);
    try expectEqual(.movement, scenario.state.public.phase);
}

test "a Disengage takes the Ranged Attack and the Charge" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    const enemy = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .assault, 0);
    try scenario.apply(.{ .disengaged = .{ .unit = mover, .penalty = true } });
    const shot: engine.Command = .{
        .ranged_attack = .{ .unit = mover, .target = enemy, .weapon = 0 },
    };
    try refuse(&scenario, 0, shot, .not_eligible_now);
    const charge: engine.Command = .{ .declare_charge = .{ .unit = mover, .targets = &.{enemy} } };
    try refuse(&scenario, 0, charge, .not_eligible_now);
}

test "the Combat Phase activates only Engaged Units, and no one passes while one remains" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const fighting = try marine(&scenario, 0, 1000, 1000);
    const idle = try marine(&scenario, 0, 500, 2000);
    const enemy = try marine(&scenario, 1, 1150, 1000);
    try begin(&scenario, .combat, 0);
    try expectEqual(1, engine.legalActions(&scenario.state.public, fighting).len);
    try expectEqual(0, engine.legalActions(&scenario.state.public, idle).len);
    try refuse(&scenario, 0, .pass, .pass_not_allowed);
    const attack: engine.Command = .{
        .close_combat_attack = .{ .unit = idle, .target = enemy, .weapon = 0 },
    };
    try refuse(&scenario, 0, attack, .unit_not_engaged);
}

test "a Unit freed before activating effectively passes" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    _ = try marine(&scenario, 0, 1000, 1000);
    const enemy = try marine(&scenario, 1, 1150, 1000);
    try begin(&scenario, .combat, 1);
    try scenario.apply(.{ .unit_activated = .{ .unit = enemy } });
    try scenario.decide(.{ .unit_turn = .{ .player = 1, .unit = enemy, .stage = .after_action } });
    try scenario.apply(.{ .model_removed = .{ .unit = enemy, .model = 0 } });
    try accept(&scenario, 1, .end_activation);
    try expectEqual(.scoring, scenario.state.public.phase);
}

test "ending an Activation drops what lasted only that long" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    const enemy = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .assault, 0);
    try scenario.decide(.{ .unit_turn = .{ .player = 0, .unit = mover, .stage = .in_action } });
    try scenario.apply(.{ .effect_added = .{ .unit = enemy, .effect = .{
        .source = .stimpack,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = 2 } },
        .expires = .end_of_activation,
    } } });
    try refuse(&scenario, 0, .pass, .pass_not_allowed);
    try accept(&scenario, 0, .end_activation);
    try expectEqual(0, find(&scenario, enemy).effects.len);
    try expectEqual(.assault, find(&scenario, mover).activated_in.?);
    try expectEqual(1, top(&scenario).activation.player);
}

test "an Activation does not end before its Action" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    try begin(&scenario, .assault, 0);
    try scenario.decide(.{ .unit_turn = .{ .player = 0, .unit = mover, .stage = .before_action } });
    try refuse(&scenario, 0, .end_activation, .not_eligible_now);
}

test "R-062 a timeout at an activation is a Pass" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    _ = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 0);
    try accept(&scenario, 0, .timeout);
    try expect(scenario.state.public.players[0].passed);
    try expectEqual(.movement, find(&scenario, mover).activated_in.?);
    try expectEqual(1, top(&scenario).activation.player);
}

test "R-062 in the Combat Phase the eligible Unit with the lowest id attacks" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    _ = try marine(&scenario, 0, 3000, 2000);
    const fighting = try marine(&scenario, 0, 1000, 1000);
    _ = try marine(&scenario, 1, 1150, 1000);
    try begin(&scenario, .combat, 0);
    const result = try scenario.command(0, .timeout);
    try expectEqual(fighting, result.accepted[0].unit_activated.unit);
}

test "a timeout in a Unit Turn ends it, holding if there was no Action yet" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    _ = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 0);
    try scenario.decide(.{ .unit_turn = .{ .player = 0, .unit = mover, .stage = .before_action } });
    try accept(&scenario, 0, .timeout);
    try expectEqual(.movement, find(&scenario, mover).activated_in.?);
    try expectEqual(1, top(&scenario).activation.player);
}

test "a timeout at a Choice takes its default" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    _ = try marine(&scenario, 0, 500, 500);
    _ = try marine(&scenario, 1, 3000, 500);
    try scenario.decide(.{ .choice = .{
        .player = 0,
        .option_count = 2,
        .option_default = 1,
        .kind = .first_activation,
    } });
    try accept(&scenario, 0, .timeout);
    try expectEqual(1, top(&scenario).activation.player);
}

test "R-053 an Activation ends at once after the Action when no ability is usable" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    _ = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 0);
    try accept(&scenario, 0, hold(mover));
    try expectEqual(1, scenario.state.public.decisions.len);
    try expectEqual(1, top(&scenario).activation.player);
}

test "legalActions offers Deploy to Reserves only, and Hold to the battlefield only" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    const reserves = try scenario.unit(0, .marine, 1, &.{});
    try begin(&scenario, .movement, 0);
    const view = &scenario.state.public;
    const waiting = engine.legalActions(view, reserves);
    try expectEqual(1, waiting.len);
    try expectEqual(.deploy, waiting[0]);
    const moving = engine.legalActions(view, mover);
    try expectEqual(3, moving.len);
    try expect(std.mem.findScalar(@TypeOf(moving[0]), moving, .deploy) == null);
}

test "a hidden enemy Unit is refused like one that does not exist" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    _ = try marine(&scenario, 0, 500, 500);
    // Never on the battlefield: no Models.
    const hidden = try scenario.unit(1, .marine, 0, &.{});
    try begin(&scenario, .movement, 0);
    try refuse(&scenario, 0, hold(hidden), .unit_not_yours);
    scenario.state.public.roster = .closed;
    try refuse(&scenario, 0, hold(hidden), .unit_not_found);
}

test "R-053 an Activation waits after the Action while an ability is usable" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const tank = try scenario.unit(0, .siege_tank, 1, &.{.coordinated_strike});
    try scenario.place(tank, &.{.{ .x = 500, .y = 500 }});
    _ = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 0);
    try accept(&scenario, 0, hold(tank));
    try expectEqual(.after_action, top(&scenario).unit_turn.stage);
    try accept(&scenario, 0, .end_activation);
    try expectEqual(1, top(&scenario).activation.player);
}

/// Steps `command` with a scratch that fails at its first, second, ... allocation, until the
/// command has what it needs: every failure is `OutOfMemory` and leaves the State as it was.
fn failsThenAccepted(
    scenario: *GameScenario,
    player: engine.PlayerId,
    command: engine.Command,
) !void {
    var before: engine.State = undefined;
    @memcpy(std.mem.asBytes(&before), std.mem.asBytes(&scenario.state));
    var failed: u32 = 0;
    for (0..64) |fail_index| {
        var failing: std.testing.FailingAllocator = .init(
            std.testing.allocator,
            .{ .fail_index = fail_index },
        );
        var scratch: std.heap.ArenaAllocator = .init(failing.allocator());
        defer scratch.deinit();
        const arena = scenario.arena.allocator();
        const result = engine.step(
            arena,
            &scratch,
            &scenario.state,
            player,
            command,
        ) catch |err| {
            try expectEqual(error.OutOfMemory, err);
            try std.testing.expectEqualSlices(
                u8,
                std.mem.asBytes(&before),
                std.mem.asBytes(&scenario.state),
            );
            failed += 1;
            continue;
        };
        try expect(result == .accepted);
        break;
    } else return error.NeverAccepted;
    try expect(failed > 0);
}

test "a command that cannot get memory for its Boards fails and leaves the State as it was" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const mover = try marine(&scenario, 0, 500, 500);
    _ = try marine(&scenario, 1, 3000, 500);
    try begin(&scenario, .movement, 0);
    const go: engine.Command = .{ .move = .{ .unit = mover, .to = .{ .x = 900, .y = 500 } } };
    try failsThenAccepted(&scenario, 0, go);
}

test "a ranged attack that cannot get memory fails and leaves the State as it was" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const shooter = try marine(&scenario, 0, 1000, 1000);
    const target = try marine(&scenario, 1, 1500, 1000);
    try begin(&scenario, .assault, 0);
    const fire: engine.Command = .{ .ranged_attack = .{
        .unit = shooter,
        .weapon = 0,
        .target = target,
    } };
    try failsThenAccepted(&scenario, 0, fire);
}

test "a charge that cannot get memory fails and leaves the State as it was" {
    var scenario = GameScenario.init(open_ground);
    defer scenario.deinit();
    const roaches = try scenario.unit(0, .roach, 2, &.{});
    const marauders = try scenario.unit(1, .marauder, 1, &.{});
    try scenario.place(roaches, &.{ .{ .x = 1000, .y = 1000 }, .{ .x = 860, .y = 1000 } });
    try scenario.place(marauders, &.{.{ .x = 1000 + 126 + 750, .y = 1000 }});
    try scenario.forceDice(&.{3});
    try begin(&scenario, .assault, 0);
    const charge: engine.Command = .{ .declare_charge = .{
        .unit = roaches,
        .targets = &.{marauders},
    } };
    try failsThenAccepted(&scenario, 0, charge);
}
