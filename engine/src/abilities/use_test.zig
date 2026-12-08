//! Using abilities, through `handleUse`. It is tested here and not through `step`, which hands
//! `use_ability` to the Activation flow first.

const std = @import("std");
const stack = @import("../decision_stack.zig");
const data = @import("data");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const content = @import("../content.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const redaction = @import("../view_redaction.zig");
const use = @import("use.zig");
const usable = @import("../query/abilities.zig");
const Ctx = @import("ctx.zig").Ctx;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const Model = @import("../unit.zig").Model;
const UseAbility = command.Command.UseAbility;

const marines = 1;
const tank = 2;
const friend = 3;
const enemy = 4;
const reserves = 5;
const second_tank = 6;

/// An ability that always may and does nothing.
fn written(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = allow, .resolve = nothing };
}

fn allow(_: *const @import("reader.zig").Reader, _: abilities.Use) ?Rejection {
    return null;
}

fn nothing(_: *Ctx, _: abilities.Use) Ctx.Error!void {}

/// Asks its user to choose, then marks its Unit activated if they took option 1.
fn asking(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = allow, .resolve = ask };
}

fn ask(ctx: *Ctx, used: abilities.Use) Ctx.Error!void {
    try ctx.choose(.{ .player = used.player, .option_count = 2, .default = 0 }, answered);
}

fn answered(ctx: *Ctx, waiting: @import("ctx.zig").AbilityResolution, option: u8) Exec.Error!void {
    if (option == 1) try ctx.markActivated(waiting.acting_unit.?);
}

const Table = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,
    units: [6]Unit,

    fn init(table: *Table) !void {
        table.arena = .init(std.testing.allocator);
        const arena = table.arena.allocator();
        table.units = .{
            try table.unit(marines, 0, .marine, 1000),
            try table.unit(tank, 0, .siege_tank, 1400),
            try table.unit(friend, 0, .marine, 1800),
            try table.unit(enemy, 1, .marine, 2800),
            try table.unit(reserves, 0, .marine, 0),
            try table.unit(second_tank, 0, .siege_tank, 2200),
        };
        table.units[reserves - 1].deployed = false;
        table.units[reserves - 1].models = &.{};
        table.units[tank - 1].upgrades = &.{.coordinated_strike};
        table.units[second_tank - 1].upgrades = &.{.coordinated_strike};
        table.state = .{
            .seed = 0,
            .prng = .init(0),
            .public = .{
                .rules_version = .current,
                .round = 1,
                .phase = .movement,
                .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
                .units = try arena.dupe(Unit, &table.units),
                .decisions = &.{},
            },
        };
        table.state.public.players[0].cards = &.{
            .{ .card = .{ .faction = .terran_armed_forces } },
            .{ .card = .{ .tactical = .barracks_proxy } },
            .{ .card = .{ .tactical = .academy } },
        };
        table.exec = Exec.init(arena, &table.state);
    }

    fn deinit(table: *Table) void {
        table.arena.deinit();
    }

    fn unit(
        table: *Table,
        id: ids.UnitId,
        owner: ids.PlayerId,
        profile: data.UnitProfileId,
        x: i32,
    ) !Unit {
        const models = try table.arena.allocator().alloc(Model, 1);
        models[0] = .{
            .position = .{ .x = x, .y = 1000 },
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        };
        return .{
            .id = id,
            .owner = owner,
            .profile = profile,
            .deployed = true,
            .models = models,
        };
    }

    fn turn(table: *Table, id: ids.UnitId) !void {
        const view = &table.state.public;
        if (view.decisions.len > 0) try stack.dismiss(&table.exec);
        try stack.ask(&table.exec, .{ .unit_turn = .{
            .player = view.findUnit(id).?.owner,
            .unit = id,
            .stage = .before_action,
        } }, .nothing);
        table.exec.events.clearRetainingCapacity();
    }

    fn get(table: *Table, id: ids.UnitId) *const Unit {
        return table.state.public.findUnit(id).?;
    }
};

const stim: UseAbility = .{
    .unit = marines,
    .owner = .{ .unit = marines },
    .ability = .stimpack,
    .targets = &.{},
    .payment = &.{2},
};

const tenacity: UseAbility = .{
    .unit = marines,
    .owner = .{ .card = 0 },
    .ability = .terran_tenacity,
    .targets = &.{},
    .payment = &.{},
};

fn strike(from: ids.UnitId, targets: []const command.Target) UseAbility {
    return .{
        .unit = from,
        .owner = .{ .unit = from },
        .ability = .coordinated_strike,
        .targets = targets,
        .payment = &.{},
    };
}

fn expectRefused(table: *Table, expected: Rejection, used: UseAbility) !void {
    const before = table.exec.events.items.len;
    table.exec.state.lookup = &written;
    try std.testing.expectEqual(expected, try use.handleUse(&table.exec, used));
    try std.testing.expectEqual(before, table.exec.events.items.len);
}

test "a cost is paid with cards, the use is recorded, and once per Round" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    table.exec.state.lookup = &written;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, stim));
    try std.testing.expect(table.state.public.players[0].cards[2].exhausted);
    try std.testing.expectEqual(.card_exhausted, std.meta.activeTag(table.exec.events.items[0]));
    try std.testing.expectEqual(.ability_used, std.meta.activeTag(table.exec.events.items[1]));
    var again = stim;
    again.payment = &.{1};
    try expectRefused(&table, .ability_used_up, again);
}

test "an option, discount or path the ability does not take is refused" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    var used = stim;
    used.option = 1;
    try expectRefused(&table, .target_illegal, used);
    used = stim;
    used.discounts = &.{.{ .card = 1 }};
    try expectRefused(&table, .payment_illegal, used);
    used = stim;
    used.path = .{ .to = .{ .x = 1000, .y = 1000 } };
    try expectRefused(&table, .end_illegal, used);
}

test "payment must cover the cost with no card to spare" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    var used = stim;
    used.payment = &.{ 1, 2 };
    try expectRefused(&table, .payment_illegal, used);
    used.payment = &.{};
    try expectRefused(&table, .cost_unpaid, used);
    // A 2-resource card pays 1 CP.
    used.payment = &.{1};
    table.exec.state.lookup = &written;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, used));
}

test "a card's ability exhausts the card, and a Once per Game one is gone" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    table.exec.state.lookup = &written;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, tenacity));
    try std.testing.expect(table.state.public.players[0].cards[0].exhausted);
    try table.turn(friend);
    var again = tenacity;
    again.unit = friend;
    try expectRefused(&table, .ability_used_up, again);
    try table.exec.emit(.round_cleaned_up);
    try expectRefused(&table, .ability_used_up, again);
}

test "a card ability is once per Round for the Unit, whichever copy of the card" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    table.state.public.players[0].cards = &.{
        .{ .card = .{ .tactical = .barracks } },
        .{ .card = .{ .tactical = .barracks } },
    };
    const printed = content.tacticalCard(.current, .barracks).abilities[0];
    table.state.public.phase = @fromBackingInt(@intCast(@backingInt(printed.phase)));
    try table.turn(marines);
    var used = tenacity;
    used.ability = printed.id;
    table.exec.state.lookup = &written;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, used));
    used.owner = .{ .card = 1 };
    try expectRefused(&table, .ability_used_up, used);
}

test "a REPEATABLE ability may be used again in the Round" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    var units = table.units;
    units[0].profile = .jim_raynor;
    table.state.public.units = &units;
    const orders = printed: {
        for (content.unitProfile(.current, .jim_raynor).abilities) |text| {
            if (text.id == .orders) break :printed text;
        }
        unreachable;
    };
    table.state.public.phase = @fromBackingInt(@intCast(@backingInt(orders.phase)));
    try table.turn(marines);
    var used = stim;
    used.ability = .orders;
    table.exec.state.lookup = &written;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, used));
    used.payment = &.{1};
    table.exec.state.lookup = &written;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, used));
}

test "an ability is refused outside its Phase, during the action and away from its turn" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    table.state.public.phase = .assault;
    try expectRefused(&table, .ability_wrong_phase, stim);
    table.state.public.phase = .movement;
    try stack.dismiss(&table.exec);
    try stack.ask(&table.exec, .{ .unit_turn = .{
        .player = 0,
        .unit = marines,
        .stage = .in_action,
    } }, .nothing);
    try expectRefused(&table, .not_eligible_now, stim);
    try table.turn(friend);
    try expectRefused(&table, .not_eligible_now, stim);
}

test "a Unit may use an ability as it activates, unless it already has this Phase" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try stack.ask(&table.exec, .{ .activation = .{ .player = 0 } }, .nothing);
    try table.exec.emit(.{ .activation_marked = .{ .unit = marines, .phase = .movement } });
    try expectRefused(&table, .already_activated, stim);
    try table.exec.emit(.{ .activation_cleared = .{ .unit = marines } });
    table.exec.state.lookup = &written;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, stim));
}

test "only the player's own Unit on the battlefield, using what it has" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    var used = stim;
    used.unit = 99;
    try expectRefused(&table, .unit_not_found, used);
    used.unit = enemy;
    try expectRefused(&table, .unit_not_yours, used);
    used.unit = reserves;
    used.owner = .{ .unit = reserves };
    try expectRefused(&table, .unit_in_reserves, used);
    used = stim;
    used.owner = .{ .unit = friend };
    try expectRefused(&table, .not_eligible_now, used);
    used = stim;
    used.ability = .coordinated_strike;
    try expectRefused(&table, .not_eligible_now, used);
    // Blocked on the Point Defence Drone's data, so not written.
    table.state.public.players[0].cards = &.{.{ .card = .{ .faction = .raynors_raiders } }};
    used = tenacity;
    used.ability = .rapid_ingress;
    table.exec.state.lookup = &abilities.ability;
    try std.testing.expectEqual(.ability_not_implemented, try use.handleUse(&table.exec, used));
}

test "a hidden enemy Unit named as the actor is not found" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    var units = table.units;
    units[enemy - 1].deployed = false;
    units[enemy - 1].models = &.{};
    table.state.public.units = &units;
    table.state.public.roster = .closed;
    var used = stim;
    used.unit = enemy;
    used.owner = .{ .unit = enemy };
    try expectRefused(&table, .unit_not_found, used);
}

test "targets must exist, stay within the limit and give no hidden Unit away" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    var used = stim;
    used.targets = &.{.{ .unit = 99 }};
    try expectRefused(&table, .unit_not_found, used);
    used.targets = &.{.{ .model = .{ .unit = enemy, .model = 1 } }};
    try expectRefused(&table, .target_illegal, used);
    used.targets = &.{.{ .marker = 200 }};
    try expectRefused(&table, .target_illegal, used);
    used.targets = &.{.{ .point = .{ .x = -1, .y = 0 } }};
    try expectRefused(&table, .target_illegal, used);
    const many: [use.command_targets_max + 1]command.Target = @splat(.{ .unit = friend });
    used.targets = &many;
    try expectRefused(&table, .target_illegal, used);
    table.state.public.roster = .closed;
    try std.testing.expect(redaction.isHidden(table.get(reserves)));
    used.targets = &.{.{ .unit = reserves }};
    try expectRefused(&table, .unit_in_reserves, used);
    used.targets = many[0..use.command_targets_max];
    table.exec.state.lookup = &written;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, used));
}

test "an ability's Choice is answered by the same ability" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    table.exec.state.lookup = &asking;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, stim));
    try std.testing.expectEqual(1, table.state.resolving.len);
    try std.testing.expectEqual(2, table.state.public.decisions.len);
    table.exec.state.lookup = &asking;
    try std.testing.expectEqual(.wrong_decision, try use.handleChoose(&table.exec, 0, 2));
    table.exec.state.lookup = &asking;
    try std.testing.expectEqual(null, try use.handleChoose(&table.exec, 0, 1));
    try std.testing.expectEqual(0, table.state.resolving.len);
    try std.testing.expectEqual(1, table.state.public.decisions.len);
    try std.testing.expect(table.get(marines).activated_in != null);
}

fn askInput(ctx: *Ctx, used: abilities.Use) Ctx.Error!void {
    try ctx.askInput(.{ .player = used.player, .kind = .generic }, noInput);
}

fn noInput(
    _: *Ctx,
    _: @import("ctx.zig").AbilityResolution,
    _: @import("../command.zig").Command.AbilityInput,
) Ctx.Error!void {}

fn askingInput(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = allow, .resolve = askInput };
}

test "a Choice is not answered into an input continuation, nor an input into a Choice" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    table.exec.state.lookup = &askingInput;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, stim));
    try std.testing.expect(table.state.public.decisionTop().? == .ability_input);
    // The wrong kind of Decision is refused before anything is taken.
    table.exec.state.lookup = &askingInput;
    const refused = try use.handleChoose(&table.exec, 0, 0);
    try std.testing.expectEqual(.wrong_decision, refused);
    try std.testing.expectEqual(1, table.state.resolving.len);
}

test "a Choice whose Resolution holds an input continuation is refused" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    table.exec.state.lookup = &asking;
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, stim));
    const held = try @import("../decision_stack.zig").writable(&table.exec);
    held[held.len - 1].kind.ability.then = .{ .input = noInput };
    table.exec.state.lookup = &asking;
    try std.testing.expectEqual(.wrong_decision, try use.handleChoose(&table.exec, 0, 0));
    try std.testing.expectEqual(1, table.state.resolving.len);
}

test "R-057 Coordinated Strike picks a friendly Unit that is not Engaged now" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(tank);
    const refused = [_]ids.UnitId{ enemy, reserves };
    for (refused) |target| {
        const used = strike(tank, &.{.{ .unit = target }});
        try std.testing.expectEqual(.target_illegal, try use.handleUse(&table.exec, used));
    }
    try std.testing.expectEqual(
        .target_illegal,
        try use.handleUse(&table.exec, strike(tank, &.{})),
    );
    try table.exec.emit(.{ .model_moved = .{
        .unit = enemy,
        .model = 0,
        .to = .{ .x = 1930, .y = 1000 },
    } });
    const engaged = strike(tank, &.{.{ .unit = friend }});
    try std.testing.expectEqual(.target_illegal, try use.handleUse(&table.exec, engaged));
}

test "R-047 a second tank's Coordinated Strike replaces the first, and ends with its Unit" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    const target: []const command.Target = &.{.{ .unit = friend }};
    try table.turn(tank);
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, strike(tank, target)));
    try table.turn(second_tank);
    try std.testing.expectEqual(
        null,
        try use.handleUse(&table.exec, strike(second_tank, target)),
    );
    try std.testing.expectEqual(1, table.get(friend).effects.len);
    try std.testing.expectEqual(second_tank, table.get(friend).effects[0].from_unit.?);
    try expectSpotters(&table, tank, "Shock Cannon", 0);
    try expectSpotters(&table, second_tank, "Twin Cannon", 0);
    try expectSpotters(&table, second_tank, "Shock Cannon", 1);
    // Rules 7.4: a Destroyed Unit's effects have ended.
    try table.exec.emit(.{ .model_removed = .{ .unit = friend, .model = 0 } });
    try expectSpotters(&table, second_tank, "Shock Cannon", 0);
}

fn expectSpotters(table: *Table, attacker: ids.UnitId, weapon: []const u8, count: usize) !void {
    const ask_rules = @import("../rules/ask.zig");
    const questions = @import("../rules/question.zig");
    var question: questions.Question = .{ .range_origin = .{
        .attacker = attacker,
        .weapon_name = weapon,
    } };
    const reader: @import("reader.zig").Reader = .{
        .view = &table.state.public,
        .arena = table.exec.arena,
    };
    ask_rules.ask(&reader, attacker, &question);
    try std.testing.expectEqual(count, question.range_origin.spotters().len);
    if (count == 1) {
        try std.testing.expectEqual(friend, question.range_origin.spotters()[0].unit);
        try std.testing.expectEqual(800, question.range_origin.spotters()[0].distance);
    }
}

/// Moves its Unit 5" with 2" to go, which cannot be.
fn overreaching(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = allow, .resolve = overreach };
}

fn overreach(ctx: *Ctx, used: abilities.Use) Ctx.Error!void {
    const unit = used.acting_unit.?;
    try ctx.performMove(unit, .{ .to = .{ .x = 1000, .y = 1500 } }, 200);
}

/// Asks, and the answer is the Move it cannot make.
fn askingOverreach(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = allow, .resolve = askOverreach };
}

fn askOverreach(ctx: *Ctx, used: abilities.Use) Ctx.Error!void {
    try ctx.choose(.{ .player = used.player, .option_count = 2, .default = 0 }, overreached);
}

fn overreached(ctx: *Ctx, waiting: @import("ctx.zig").AbilityResolution, _: u8) Ctx.Error!void {
    try ctx.performMove(waiting.acting_unit.?, .{ .to = .{ .x = 1000, .y = 1500 } }, 200);
}

test "a Move an ability cannot make refuses the command, used or answered" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    table.exec.state.lookup = &overreaching;
    const refused = try use.handleUse(&table.exec, stim);
    try std.testing.expectEqual(.path_too_long, refused.?);
    // `step` runs on a copy of the State, so what was paid is dropped with the refusal.
    var again: Table = undefined;
    try again.init();
    defer again.deinit();
    try again.turn(marines);
    again.exec.state.lookup = &askingOverreach;
    try std.testing.expectEqual(null, try use.handleUse(&again.exec, stim));
    again.exec.state.lookup = &askingOverreach;
    const answer = try use.handleChoose(&again.exec, 0, 0);
    try std.testing.expectEqual(.path_too_long, answer.?);
}

test "usableAbilities lists what is written, in its Phase, unused" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    const view = &table.state.public;
    const arena = table.exec.arena;
    const listed = try usable.usableAbilities(arena, view, tank);
    // Go! Go! Go! is not among them: its `gate` refuses a tank.
    try std.testing.expectEqual(3, listed.len);
    try std.testing.expectEqual(.coordinated_strike, listed[0].ability);
    try std.testing.expectEqual(.tactical_retreat, listed[1].ability);
    try std.testing.expectEqual(.terran_tenacity, listed[2].ability);
    try table.turn(tank);
    const used = strike(tank, &.{.{ .unit = friend }});
    try std.testing.expectEqual(null, try use.handleUse(&table.exec, used));
    const left = try usable.usableAbilities(arena, view, tank);
    try std.testing.expectEqual(2, left.len);
    try std.testing.expectEqual(.tactical_retreat, left[0].ability);
}

test "a Use owns the option and path of its command" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var waypoints = [_]geometry.Point{.{ .x = 100, .y = 200 }};
    var followers = [_]geometry.Point{.{ .x = 300, .y = 400 }};
    var sent = stim;
    sent.option = 2;
    sent.path = .{
        .to = .{ .x = 500, .y = 600 },
        .waypoints = &waypoints,
        .followers = &followers,
    };
    const used = try use.useOf(arena.allocator(), 0, sent);
    waypoints[0] = .{ .x = 0, .y = 0 };
    followers[0] = .{ .x = 0, .y = 0 };
    try std.testing.expectEqual(2, used.option);
    try std.testing.expectEqual(500, used.path.?.to.x);
    try std.testing.expectEqual(100, used.path.?.waypoints[0].x);
    try std.testing.expectEqual(300, used.path.?.followers[0].x);
}

/// What `remembered` was last resumed with.
var resumed_use: ?abilities.Use = null;

fn remembering(_: data.AbilityId) abilities.Ability {
    return .{ .kind = .active, .check = allow, .resolve = askRemembered };
}

fn askRemembered(ctx: *Ctx, used: abilities.Use) Ctx.Error!void {
    try ctx.choose(.{ .player = used.player, .option_count = 2, .default = 0 }, remembered);
}

fn remembered(ctx: *Ctx, _: @import("ctx.zig").AbilityResolution, _: u8) Ctx.Error!void {
    resumed_use = ctx.use;
}

test "the option, path and resources paid are still there after a Choice" {
    var table: Table = undefined;
    try table.init();
    defer table.deinit();
    try table.turn(marines);
    var sent = stim;
    sent.option = 1;
    sent.path = .{ .to = .{ .x = 500, .y = 600 } };
    var used = try use.useOf(table.exec.arena, 0, sent);
    used.paid = 2;
    table.exec.state.lookup = &remembering;
    const refused = try use.payAndResolve(&table.exec, used, marines, &.{}, &.{});
    try std.testing.expectEqual(null, refused);
    table.exec.state.lookup = &remembering;
    try std.testing.expectEqual(null, try use.handleChoose(&table.exec, 0, 0));
    try std.testing.expectEqual(1, resumed_use.?.option);
    try std.testing.expectEqual(600, resumed_use.?.path.?.to.y);
    try std.testing.expectEqual(2, resumed_use.?.paid);
}
