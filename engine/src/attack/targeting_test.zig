//! Declaring a Batch with the abilities' code supplied by the test: Reactions that decide what
//! a weapon may be aimed at, and grants spent by one Batch.

const std = @import("std");
const stack = @import("../decision_stack.zig");
const data = @import("data");
const abilities = @import("../abilities.zig");
const questions = @import("../rules/question.zig");
const game = @import("../game.zig");
const ranged_attack = @import("../actions/ranged_attack.zig");
const sequence = @import("sequence.zig");
const targeting = @import("targeting.zig");
const Attack = @import("../command.zig").Command.Attack;
const Ctx = @import("../abilities/ctx.zig").Ctx;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Model = @import("../unit.zig").Model;
const Reader = @import("../abilities/reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;
const Unit = @import("../unit.zig").Unit;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

const marine = 1;
const enemy = 2;
const friend = 3;
const second_enemy = 4;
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
        .coordinated_strike => .{ .kind = .active, .answer = spotting },
        else => abilities.ability(id),
    };
}

fn always(_: *const Reader, _: abilities.Occasion) bool {
    return true;
}

fn smartShellsGrant(
    _: *const Reader,
    _: abilities.Holder,
    question: *questions.Question,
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
    question: *questions.Question,
) void {
    if (question.* != .weapon) return;
    const asked = &question.weapon;
    if (asked.target != holder.effect.unit) return;
    asked.addKeywordOnce(.{ .critical_hit = 1 }, .{
        .source = .mark_for_death,
        .lasts = .end_of_activation,
    });
}

/// The Effect's carrier spots for the attacker.
fn spotting(_: *const Reader, holder: abilities.Holder, question: *questions.Question) void {
    if (question.* != .range_origin) return;
    question.range_origin.allowSpotter(holder.effect.unit, 800);
}

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    /// A Siege Tank (it prints Smart Shells as an upgrade) and an enemy `gap` away.
    fn init(fixture: *Fixture, gap: i32) !void {
        try fixture.initWith(.siege_tank, &.{.smart_shells}, gap);
    }

    fn initWith(
        fixture: *Fixture,
        profile: data.UnitProfileId,
        upgrades: []const data.UpgradeId,
        gap: i32,
    ) !void {
        fixture.arena = .init(std.testing.allocator);
        const arena = fixture.arena.allocator();
        var units = [_]Unit{
            reserve(marine, 0, profile),
            reserve(enemy, 1, .marine),
            reserve(friend, 0, .marine),
            reserve(second_enemy, 1, .marine),
        };
        units[0].upgrades = upgrades;
        fixture.state = try game.handBuiltGame(arena, .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &units,
        }, .current, 42);
        fixture.exec = Exec.init(arena, &fixture.state);
        try fixture.deploy(units[0], 500, 1000);
        try fixture.deploy(units[1], 500 + gap, 1000);
        try fixture.exec.emit(.{ .phase_started = .{ .round = 1, .phase = .assault } });
    }

    fn reserve(id: u16, owner: u1, profile: data.UnitProfileId) Unit {
        return .{
            .id = id,
            .owner = owner,
            .profile = profile,
            .deployed = false,
            .models = &.{},
        };
    }

    fn deploy(fixture: *Fixture, unit: Unit, x: i32, y: i32) !void {
        var placed = unit;
        placed.deployed = true;
        placed.models = try fixture.arena.allocator().dupe(Model, &.{.{
            .position = .{ .x = x, .y = y },
            .base = .{ .circle = .{ .radius = 63 } },
            .damage = 0,
        }});
        try fixture.exec.emit(.{ .unit_deployed = placed });
    }

    fn deinit(fixture: *Fixture) void {
        fixture.arena.deinit();
    }

    fn reader(fixture: *Fixture) Reader {
        return fixture.exec.reader();
    }

    fn fire(fixture: *Fixture, weapon: u8, uses: ?data.AbilityId) !?Rejection {
        const sent: Attack = .{ .unit = marine, .target = enemy, .weapon = weapon, .uses = uses };
        fixture.exec.state.lookup = &standIns;
        return ranged_attack.batch(&fixture.exec, sent);
    }

    fn attack(fixture: *Fixture) sequence.AttackResolution {
        // The stand-in Smart Shells is offered as a Reaction above the attack it hears.
        var index = fixture.state.resolving.len;
        while (index > 0) : (index -= 1) {
            const kind = fixture.state.resolving[index - 1].kind;
            if (kind == .attack) return kind.attack;
        }
        unreachable;
    }

    fn effectOn(
        fixture: *Fixture,
        unit: u16,
        source: data.AbilityId,
        kind: @import("../effect.zig").Effect.Kind,
    ) !void {
        try fixture.exec.emit(.{ .effect_added = .{
            .unit = unit,
            .effect = .{ .source = source, .kind = kind },
        } });
    }

    fn used(fixture: *Fixture) bool {
        for (fixture.exec.events.items) |event| {
            if (event == .ability_used) return true;
        }
        return false;
    }
};

test "R-129 a target past the Range needs the command to name Smart Shells" {
    var fixture: Fixture = undefined;
    // The Twin Cannon reaches 12 inches.
    try fixture.init(2000);
    defer fixture.deinit();
    fixture.exec.state.lookup = &standIns;
    const reader = fixture.exec.reader();
    const found = try targeting.validTargets(&reader, marine, c14);
    try expectEqual(1, found.len);
    try expectEqual(.smart_shells, found[0].uses.?);
    try expectEqual(.target_out_of_range, (try fixture.fire(c14, null)).?);
    try expectEqual(.not_eligible_now, (try fixture.fire(c14, .stimpack)).?);
    try expect(!fixture.used());
    try expectEqual(null, try fixture.fire(c14, .smart_shells));
    try expect(fixture.used());
    try expect(fixture.exec.view().players[0].reaction_used);
    try expectEqual(2, fixture.attack().keywords_added.len);
    try expectEqual(1, fixture.attack().spec.long_range_models);
}

test "naming a Reaction does not tell a Unit in Reserves from a missing one" {
    var fixture: Fixture = undefined;
    try fixture.init(800);
    defer fixture.deinit();
    for ([_]u16{ second_enemy, 99 }) |target| {
        const sent: Attack = .{
            .unit = marine,
            .target = target,
            .weapon = c14,
            .uses = .smart_shells,
        };
        fixture.exec.state.lookup = &standIns;
        const why = try ranged_attack.batch(&fixture.exec, sent);
        try expectEqual(.target_illegal, why.?);
    }
}

test "a spent Reaction cannot be named" {
    var fixture: Fixture = undefined;
    try fixture.init(800);
    defer fixture.deinit();
    try fixture.exec.emit(.{ .ability_used = .{
        .owner = .{ .unit = marine },
        .player = 0,
        .ability = .smart_shells,
        .unit = marine,
        .targets = &.{},
    } });
    try expectEqual(.not_eligible_now, (try fixture.fire(c14, .smart_shells)).?);
    try expectEqual(null, try fixture.fire(c14, null));
}

test "validTargets prefers a spotter to spending a Reaction" {
    var fixture: Fixture = undefined;
    try fixture.init(2000);
    defer fixture.deinit();
    try fixture.deploy(Fixture.reserve(friend, 0, .marine), 2500, 1300);
    try fixture.effectOn(friend, .coordinated_strike, .{ .ability_defined = .{ 0, 0 } });
    fixture.exec.state.lookup = &standIns;
    const reader = fixture.exec.reader();
    const found = try targeting.validTargets(&reader, marine, c14);
    try expectEqual(friend, found[0].spotter.?.unit);
    try expectEqual(null, found[0].uses);
}

test "a redirected attack keeps the first-weapon Range it spent" {
    var fixture: Fixture = undefined;
    try fixture.init(1500);
    defer fixture.deinit();
    try fixture.deploy(Fixture.reserve(second_enemy, 1, .marine), 2000, 1300);
    try fixture.effectOn(marine, .weapons_of_the_firstborn, .{ .weapon_buff = .{
        .weapon = null,
        .change = .{ .characteristic = .range, .amount = 4 },
        .first_only = true,
    } });
    try expectEqual(null, try fixture.fire(c14, null));
    try expectEqual(0, fixture.exec.view().findUnit(marine).?.effects.len);
    try expectEqual(null, try sequence.redirect(&fixture.exec, second_enemy));
}

test "R-099 the second Batch is plain" {
    var fixture: Fixture = undefined;
    try fixture.initWith(.marine, &.{}, 800);
    defer fixture.deinit();
    try fixture.effectOn(marine, .infantry_weapons, .{ .weapon_keyword = .{
        .weapon = null,
        .keyword = .{ .critical_hit = 1 },
        .first_only = true,
    } });
    try expectEqual(null, try fixture.fire(c14, null));
    try expectEqual(1, fixture.attack().keywords_added.len);
    _ = stack.next(&fixture.exec).?;
    _ = stack.next(&fixture.exec).?;
    // The same weapon again, as if it had not fired.
    try fixture.exec.emit(.{ .activation_marked = .{ .unit = marine, .phase = .assault } });
    try expectEqual(null, try fixture.fire(c14, null));
    try expectEqual(0, fixture.attack().keywords_added.len);
}

test "R-099 Mark for Death is kept by the first Batch against the Unit and marked spent" {
    var fixture: Fixture = undefined;
    try fixture.init(800);
    defer fixture.deinit();
    try fixture.exec.emit(.{ .effect_added = .{ .unit = enemy, .effect = .{
        .source = .mark_for_death,
        .kind = .{ .ability_defined = .{ 0, 0 } },
    } } });
    try expectEqual(null, try fixture.fire(c14, null));
    try expectEqual(1, fixture.attack().keywords_added[0].critical_hit);
    const spent = fixture.exec.view().findUnit(marine).?.effects;
    try expectEqual(1, spent.len);
    try expectEqual(enemy, spent[0].kind.ability_defined[0]);
}
