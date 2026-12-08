//! A Borrowed Action through `step`, with a test-only ability standing in for Khassar de
//! Templari.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const activation = @import("../flow/activation.zig");
const activation_order = @import("activation_order.zig");
const ids = @import("../ids.zig");
const stepping = @import("../step.zig");
const use_file = @import("use.zig");
const Command = @import("../command.zig").Command;
const Ctx = @import("ctx.zig").Ctx;
const Decision = @import("../decision.zig").Decision;
const Exec = @import("../exec.zig").Exec;
const Model = @import("../unit.zig").Model;
const Point = @import("../geometry.zig").Point;
const Reader = @import("reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

fn allow(_: *const Reader, _: abilities.Use) ?Rejection {
    return null;
}

/// Stands in for Khassar de Templari: instead of an action, its target borrows one.
fn lend(ctx: *Ctx, use: abilities.Use) Exec.Error!void {
    try ctx.consumeAction();
    try activation_order.borrowActionThen(ctx, use.targets[0].unit, .{ .non_lethal = 3 });
}

fn lending(id: data.AbilityId) abilities.Ability {
    if (id != .khassar_de_templari) return abilities.ability(id);
    return .{ .kind = .active, .check = allow, .resolve = lend };
}

fn useLending(exec: *Exec, used: Command.UseAbility) Exec.Error!?Rejection {
    return use_file.useWith(lending, exec, used);
}

const Lent = struct {
    arena: std.heap.ArenaAllocator,
    state: State,

    /// Assault Phase. Player 0 holds Templar Caste; Marine 1 is to activate, Marine 2 has
    /// activated already, an enemy Marine 3 stands 6" from it.
    fn init(lent: *Lent) !void {
        lent.arena = .init(std.testing.allocator);
        const arena = lent.arena.allocator();
        const setup: @import("../setup.zig").Setup = .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{
                .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
                .{ .id = 2, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
                .{ .id = 3, .owner = 1, .profile = .marine, .deployed = false, .models = &.{} },
            },
        };
        lent.state = try @import("../game.zig").handBuiltGame(arena, setup, .current, 42);
        // Two, so that a refusal is not for the first one being spent.
        lent.state.public.players[0].cards = &.{
            .{ .card = .{ .faction = .templar_caste } },
            .{ .card = .{ .faction = .templar_caste } },
        };
        var exec: Exec = .{ .arena = arena, .state = &lent.state };
        try deploy(&exec, 1, .{ .x = 1000, .y = 1000 });
        try deploy(&exec, 2, .{ .x = 2000, .y = 1000 });
        try deploy(&exec, 3, .{ .x = 2000, .y = 1600 });
        try exec.emit(.{ .phase_started = .{ .round = 1, .phase = .assault } });
        try exec.emit(.{ .activation_marked = .{ .unit = 2, .phase = .assault } });
    }

    fn deploy(exec: *Exec, id: ids.UnitId, at: Point) !void {
        var deployed = exec.view().findUnit(id).?.*;
        deployed.deployed = true;
        deployed.models = try exec.arena.dupe(Model, &.{.{
            .position = at,
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        }});
        try exec.emit(.{ .unit_deployed = deployed });
    }

    fn command(lent: *Lent, sent: Command) !stepping.StepResult {
        return stepping.step(lent.arena.allocator(), &lent.state, 0, sent);
    }

    fn unit(lent: *Lent, id: ids.UnitId) *const Unit {
        return lent.state.public.findUnit(id).?;
    }

    fn turn(lent: *Lent) Decision.UnitTurn {
        return lent.state.public.decisionTop().?.unit_turn;
    }

    /// `from` uses the stand-in on `to`, Marine 1 from the first card, Marine 2 the second.
    fn lendTo(lent: *Lent, from: ids.UnitId, to: ids.UnitId) !stepping.StepResult {
        return lent.command(.{ .use_ability = .{
            .unit = from,
            .owner = .{ .card = from - 1 },
            .ability = .khassar_de_templari,
            .targets = &.{.{ .unit = to }},
            .payment = &.{},
        } });
    }
};

test "R-116 a Borrowed Action is one action, no ability, then NON-LETHAL DAMAGE (3)" {
    var lent: Lent = undefined;
    try lent.init();
    defer lent.arena.deinit();
    activation.test_use = &useLending;
    defer activation.test_use = null;
    try expect((try lent.lendTo(1, 2)) == .accepted);
    try expectEqual(2, lent.turn().unit);
    try expectEqual(.before_action, lent.turn().stage);
    // No Active Ability (FAQ), and no ending the turn without its action.
    try expectEqual(.not_eligible_now, (try lent.lendTo(2, 1)).rejected);
    try expectEqual(.not_eligible_now, (try lent.command(.end_activation)).rejected);
    try expect((try lent.command(.{ .hold = .{ .unit = 2 } })) == .accepted);
    try expectEqual(3, lent.unit(2).damage);
    // Not an Activation: its marker is as it was, and no Unit Turn of its is left.
    try expectEqual(.assault, lent.unit(2).activated_in.?);
    for (lent.state.public.decisions) |decision| {
        if (decision == .unit_turn) try expectEqual(1, decision.unit_turn.unit);
    }
}

test "a Borrowed Ranged Attack spends a first-weapon grant again (FAQ)" {
    var lent: Lent = undefined;
    try lent.init();
    defer lent.arena.deinit();
    activation.test_use = &useLending;
    defer activation.test_use = null;
    var exec: Exec = .{ .arena = lent.arena.allocator(), .state = &lent.state };
    try exec.emit(.{ .effect_added = .{ .unit = 2, .effect = .{
        .source = .quick_strikes,
        .kind = .{ .weapon_keyword = .{
            .weapon = null,
            .phase = .assault,
            .keyword = .{ .critical_hit = 1 },
            .first_only = true,
        } },
    } } });
    try expect((try lent.lendTo(1, 2)) == .accepted);
    // Every die misses.
    lent.state.forced_dice = &.{ 1, 1, 1, 1, 1, 1, 1, 1 };
    const fired = try lent.command(.{ .ranged_attack = .{ .unit = 2, .target = 3, .weapon = 0 } });
    try expect(fired == .accepted);
    try expectEqual(0, lent.unit(2).effects.len);
}
