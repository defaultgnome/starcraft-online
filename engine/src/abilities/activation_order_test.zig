//! A Borrowed Action through `step`, with a test-only ability standing in for Khassar de
//! Templari.

const std = @import("std");
const stack = @import("../decision_stack.zig");
const data = @import("data");
const abilities = @import("../abilities.zig");
const activation = @import("../flow/activation.zig");
const eligibility = @import("../query/eligibility.zig");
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

const Lent = struct {
    arena: std.heap.ArenaAllocator,
    /// What `step` builds Boards in. Its memory is the arena's, which is freed whole.
    step_scratch: std.heap.ArenaAllocator,
    state: State,

    /// Assault Phase. Player 0 holds Templar Caste; Marine 1 is to activate, Marine 2 has
    /// activated already, an enemy Marine 3 stands 6" from it and enemy Marine 4 farther off.
    fn init(lent: *Lent) !void {
        lent.arena = .init(std.testing.allocator);
        const arena = lent.arena.allocator();
        lent.step_scratch = .init(arena);
        const setup: @import("../setup.zig").Setup = .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{
                .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
                .{ .id = 2, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
                .{ .id = 3, .owner = 1, .profile = .marine, .deployed = false, .models = &.{} },
                .{ .id = 4, .owner = 1, .profile = .marine, .deployed = false, .models = &.{} },
            },
        };
        lent.state = try @import("../game.zig").handBuiltGame(arena, setup, .current, 42);
        // Two, so that a refusal is not for the first one being spent.
        lent.state.public.players[0].cards = &.{
            .{ .card = .{ .faction = .templar_caste } },
            .{ .card = .{ .faction = .templar_caste } },
        };
        var exec = Exec.init(arena, &lent.state);
        try deploy(&exec, 1, .{ .x = 1000, .y = 1000 });
        try deploy(&exec, 2, .{ .x = 2000, .y = 1000 });
        try deploy(&exec, 3, .{ .x = 2000, .y = 1600 });
        try deploy(&exec, 4, .{ .x = 3500, .y = 2500 });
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
        return lent.commandOf(0, sent);
    }

    fn commandOf(lent: *Lent, player: ids.PlayerId, sent: Command) !stepping.StepResult {
        return stepping.step(lent.arena.allocator(), &lent.step_scratch, &lent.state, player, sent);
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
    lent.state.lookup = &lending;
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
    lent.state.lookup = &lending;
    var exec = Exec.init(lent.arena.allocator(), &lent.state);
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

test "R-163 the weapons a Borrowed Action fires are forgotten after it, not those fired before" {
    var lent: Lent = undefined;
    try lent.init();
    defer lent.arena.deinit();
    lent.state.lookup = &lending;
    const units = try lent.arena.allocator().dupe(Unit, lent.state.public.units);
    units[1].weapons_fired = &.{"Earlier"};
    lent.state.public.units = units;
    try expect((try lent.lendTo(1, 2)) == .accepted);
    lent.state.forced_dice = &.{ 1, 1, 1, 1, 1, 1, 1, 1 };
    const fired = try lent.command(.{ .ranged_attack = .{ .unit = 2, .target = 3, .weapon = 0 } });
    try expect(fired == .accepted);
    var declared = false;
    for (fired.accepted) |event| {
        if (event == .attack_declared) declared = true;
    }
    try expect(declared);
    const top = lent.state.public.decisionTop().?;
    if (top == .unit_turn and top.unit_turn.unit == 2) {
        try expect((try lent.command(.end_activation)) == .accepted);
    }
    // The Borrowed Action is over, and Marine 1's Activation with it.
    try expectEqual(1, lent.state.public.decisionTop().?.activation.player);
    const kept = lent.unit(2).weapons_fired;
    try expectEqual(1, kept.len);
    try expect(std.mem.eql(u8, "Earlier", kept[0]));
}

test "a Unit may borrow an action while it could take one, beside another's Unit Turn" {
    var lent: Lent = undefined;
    try lent.init();
    defer lent.arena.deinit();
    var exec = Exec.init(lent.arena.allocator(), &lent.state);
    const reader = exec.reader();
    // No Unit Turn is open yet.
    try expect(!eligibility.canBorrow(&reader, 2));
    try exec.emit(.{ .unit_activated = .{ .unit = 1 } });
    const turn1: Decision = .{ .unit_turn = .{ .player = 0, .unit = 1, .stage = .before_action } };
    try stack.ask(&exec, turn1, .nothing);
    try expect(eligibility.canBorrow(&reader, 2));
    try expect(!eligibility.canBorrow(&reader, 99));
    // Not the active Unit itself, and not while a Borrowed Action is under way.
    try expect(!eligibility.canBorrow(&reader, 1));
    const turn2: Decision = .{ .unit_turn = .{ .player = 0, .unit = 2, .stage = .before_action } };
    try stack.ask(&exec, turn2, .nothing);
    try expect(!eligibility.canBorrow(&reader, 4));
    try stack.dismiss(&exec);
    // In the Combat Phase only an Engaged Unit has an action to take.
    lent.state.public.phase = .combat;
    try expect(!eligibility.canBorrow(&reader, 2));
}

test "a Borrowed Action with no memory for the Board is out of memory" {
    var lent: Lent = undefined;
    try lent.init();
    defer lent.arena.deinit();
    var exec = Exec.init(lent.arena.allocator(), &lent.state);
    try exec.emit(.{ .unit_activated = .{ .unit = 1 } });
    const turn: Decision = .{ .unit_turn = .{ .player = 0, .unit = 1, .stage = .before_action } };
    try stack.ask(&exec, turn, .nothing);
    lent.state.public.phase = .combat;
    exec.scratch.arena = .failing;
    const borrowed = activation.borrow(&exec, 2, .{ .player = 0, .ability = .stimpack });
    try std.testing.expectError(error.OutOfMemory, borrowed);
}

test "R-170 a Closed Lists Unit in Reserves named to activate next is shown first (ADR-0012)" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{
            .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
        },
        .roster = .closed,
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    var ctx = ctxOf(&exec, 0);
    try activation_order.forceNextActivation(&ctx, 1);
    try expectEqual(1, state.public.next_activation.?);
    try expect(state.public.units[0].revealed);
}

test "R-164 a player owed two Activations (Executor's Will) takes them one after the other" {
    var lent: Lent = undefined;
    try lent.init();
    defer lent.arena.deinit();
    var exec = Exec.init(lent.arena.allocator(), &lent.state);
    // Marine 2 is still to activate, so player 0 would have the turn back each time.
    try exec.emit(.{ .activation_cleared = .{ .unit = 2 } });
    var ctx = ctxOf(&exec, 1);
    try activation_order.activateConsecutively(&ctx, 1, 2);
    try expect((try lent.command(.{ .hold = .{ .unit = 1 } })) == .accepted);
    try expectEqual(1, lent.state.public.decisionTop().?.activation.player);
    try expect((try lent.commandOf(1, .{ .hold = .{ .unit = 3 } })) == .accepted);
    try expectEqual(1, lent.state.public.decisionTop().?.activation.player);
    try expect((try lent.commandOf(1, .{ .hold = .{ .unit = 4 } })) == .accepted);
    try expectEqual(0, lent.state.public.decisionTop().?.activation.player);
}

fn ctxOf(exec: *Exec, player: ids.PlayerId) Ctx {
    return .{
        .exec = exec,
        .reader = exec.reader(),
        .player = player,
        .ability = .executors_will,
        .resolving_floor = @intCast(exec.state.resolving.len),
    };
}
