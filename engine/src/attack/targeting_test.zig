//! Declaring a Batch with the abilities' code supplied by the test: Reactions that decide what
//! a weapon may be aimed at, and grants spent by one Batch.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const characteristics = @import("../rules/characteristics.zig");
const game = @import("../game.zig");
const ranged_attack = @import("../actions/ranged_attack.zig");
const targeting = @import("targeting.zig");
const Ctx = @import("../abilities/ctx.zig").Ctx;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("../abilities/reader.zig").Reader;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const marine = 1;
const enemy = 2;
const c14 = 0;

/// Smart Shells and Mark for Death as their cards read, on abilities the Marine can be given.
fn standIns(id: data.AbilityId) abilities.Ability {
    return switch (id) {
        .smart_shells => .{
            .kind = .reaction,
            .triggers = &.{.attack_declared},
            .eligible = always,
            .answer = smartShellsGrant,
            .resolve = smartShells,
        },
        .mark_for_death => .{ .kind = .active, .answer = markForDeath },
        else => abilities.ability(id),
    };
}

fn always(_: *const Reader, _: abilities.Occasion) bool {
    return true;
}

fn smartShellsGrant(
    _: *const Reader,
    _: abilities.Holder,
    question: *characteristics.Question,
) void {
    if (question.* != .targeting_grant) return;
    question.targeting_grant.indirect_fire = true;
    question.targeting_grant.long_range_inches = 24;
}

fn smartShells(ctx: *Ctx, _: abilities.Use) Exec.Error!void {
    try ctx.attackModifiers(.{ .keywords = &.{ .indirect_fire, .{ .long_range_inches = 24 } } });
}

/// The mark is an Effect on the enemy; the attacker's own says this Action has had it.
fn markForDeath(
    _: *const Reader,
    holder: abilities.Holder,
    question: *characteristics.Question,
) void {
    if (question.* != .weapon) return;
    const asked = &question.weapon;
    if (asked.target != holder.effect.unit) return;
    asked.addKeywordOnce(.{ .critical_hit = 1 }, .{
        .source = .mark_for_death,
        .lasts = .end_of_activation,
    });
}

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// A Siege Tank (it prints Smart Shells as an upgrade) and an enemy `gap` away.
    fn init(fixture: *Fixture, gap: i32) !void {
        fixture.arena = .init(std.testing.allocator);
        const arena = fixture.arena.allocator();
        var tank: Unit = .{
            .id = marine,
            .owner = 0,
            .profile = .siege_tank,
            .deployed = false,
            .models = &.{},
            .upgrades = &.{.smart_shells},
        };
        var other: Unit = .{
            .id = enemy,
            .owner = 1,
            .profile = .marine,
            .deployed = false,
            .models = &.{},
        };
        fixture.state = try game.handBuiltGame(arena, .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{ tank, other },
        }, .current, 42);
        fixture.exec = .{ .arena = arena, .state = &fixture.state };
        tank.deployed = true;
        tank.models = try fixture.model(500);
        other.deployed = true;
        other.models = try fixture.model(500 + gap);
        try fixture.exec.emit(.{ .unit_deployed = tank });
        try fixture.exec.emit(.{ .unit_deployed = other });
        try fixture.exec.emit(.{ .phase_started = .{ .round = 1, .phase = .assault } });
    }

    fn model(fixture: *Fixture, x: i32) ![]const @import("../unit.zig").Model {
        return fixture.arena.allocator().dupe(@import("../unit.zig").Model, &.{.{
            .position = .{ .x = x, .y = 1000 },
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        }});
    }

    fn deinit(fixture: *Fixture) void {
        fixture.arena.deinit();
    }

    fn reader(fixture: *Fixture) Reader {
        return .{ .view = fixture.exec.view(), .arena = fixture.arena.allocator() };
    }

    fn fire(fixture: *Fixture) !?@import("../rejection.zig").Rejection {
        const Attack = @import("../command.zig").Command.Attack;
        const sent: Attack = .{ .unit = marine, .target = enemy, .weapon = c14 };
        return ranged_attack.batchWith(standIns, &fixture.exec, sent);
    }

    fn used(fixture: *Fixture) bool {
        for (fixture.exec.events.items) |event| {
            if (event == .ability_used) return true;
        }
        return false;
    }
};

test "Smart Shells: a target past the Range is listed, and declaring it uses the Reaction" {
    var fixture: Fixture = undefined;
    // The Twin Cannon reaches 12 inches.
    try fixture.init(2000);
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    const view = fixture.exec.view();
    const found = try targeting.validTargetsWith(standIns, arena, view, marine, c14);
    try expectEqual(1, found.len);
    try expectEqual(.smart_shells, found[0].uses.?);
    const reader = fixture.reader();
    const result = try targeting.aimWith(standIns, &reader, marine, c14, enemy, null);
    try expectEqual(1, result.aimed.long_range_models);
    try expectEqual(null, try fixture.fire());
    try expect(fixture.used());
    try expect(fixture.exec.view().players[0].reaction_used);
    const attack = fixture.state.resolving[fixture.state.resolving.len - 1].kind.attack;
    try expectEqual(2, attack.keywords_added.len);
}

test "a target in Range uses no Reaction, and a spent one grants nothing" {
    var fixture: Fixture = undefined;
    try fixture.init(800);
    defer fixture.deinit();
    try expectEqual(null, try fixture.fire());
    try expect(!fixture.used());
    var far: Fixture = undefined;
    try far.init(2000);
    defer far.deinit();
    try far.exec.emit(.{ .ability_used = .{
        .owner = .{ .unit = marine },
        .player = 0,
        .ability = .smart_shells,
        .unit = marine,
        .targets = &.{},
    } });
    try expectEqual(.target_out_of_range, (try far.fire()).?);
}

test "R-099 Mark for Death is kept by the first Batch against the Unit and marked spent" {
    var fixture: Fixture = undefined;
    try fixture.init(800);
    defer fixture.deinit();
    try fixture.exec.emit(.{ .effect_added = .{ .unit = enemy, .effect = .{
        .source = .mark_for_death,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    try expectEqual(null, try fixture.fire());
    const attack = fixture.state.resolving[fixture.state.resolving.len - 1].kind.attack;
    try expectEqual(1, attack.keywords_added[0].critical_hit);
    const spent = fixture.exec.view().findUnit(marine).?.effects;
    try expectEqual(1, spent.len);
    try expectEqual(enemy, spent[0].kind.ability_defined[0]);
}
