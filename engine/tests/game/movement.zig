//! Game tests: the movement Actions, from command to Activation through `step`.

const std = @import("std");
const engine = @import("engine");
const GameScenario = @import("../game_scenario.zig").GameScenario;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const Point = engine.geometry.Point;

const table: engine.Battlefield = .{ .width = 5400, .height = 3600, .terrain = &.{} };

/// Acropolis, player 0 on Red, with `reserves` for player 0 and a Marine for player 1.
fn begin(scenario: *GameScenario, model_count: u8) !engine.UnitId {
    try scenario.apply(.{ .deployment_set = .acropolis });
    try scenario.apply(.{ .colour_set = .{ .player = 0, .colour = .red } });
    try scenario.apply(.{ .colour_set = .{ .player = 1, .colour = .blue } });
    const reserves = try scenario.unit(0, .marine, 0, &.{});
    const enemy = try scenario.unit(1, .marine, 1, &.{});
    try scenario.place(enemy, &.{.{ .x = 3000, .y = 2000 }});
    // As setup builds a Unit in Reserves: no Models yet.
    const units = try scenario.arena.allocator().dupe(engine.Unit, scenario.state.public.units);
    units[0].model_count_starting = model_count;
    scenario.state.public.units = units;
    try scenario.decide(.{ .activation = .{ .player = 0 } });
    return reserves;
}

test "a Deploy through step activates the Unit and hands the turn over" {
    for ([_]engine.GameView.Roster{ .open, .closed }) |roster| {
        var scenario = GameScenario.init(table);
        defer scenario.deinit();
        scenario.state.public.roster = roster;
        const marines = try begin(&scenario, 6);
        const from: Point = .{ .x = 900, .y = -63 };
        const result = try scenario.command(0, .{ .deploy = .{
            .unit = marines,
            .from = from,
            .to = .{ .x = 900, .y = 337 },
        } });
        const events = result.accepted;
        if (roster == .open) {
            try expectEqual(marines, events[0].unit_activated.unit);
        } else {
            // The Unit is named only once the Deploy has shown it.
            try expectEqual(0, events[0].activation_started.player);
            try expectEqual(marines, events[1].unit_deployed.id);
        }
        const deployed = scenario.state.public.findUnit(marines).?;
        try expect(deployed.deployed);
        try expectEqual(6, deployed.models.len);
        try expectEqual(.movement, deployed.activated_in.?);
        try expectEqual(1, scenario.state.public.decisions.len);
        try expectEqual(1, scenario.state.public.decisionTop().?.activation.player);
        try expectEqual(0, scenario.state.resolving.len);
    }
}
