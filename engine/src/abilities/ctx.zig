//! How ability code changes a game: every method emits events. Append-only (ADR-0001): never
//! change what a method means, add `name_v2` instead. A method that panics with "M2-I" is
//! declared for ability code to be written against and is not written yet.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const ChoiceKind = @import("../decision.zig").ChoiceKind;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;
const Token = @import("../token.zig").Token;
const Trigger = @import("../trigger.zig").Trigger;

pub const Ctx = struct {
    exec: *Exec,
    reader: Reader,
    use: abilities.Use,

    /// An Effect of the same source on the Unit is replaced (R-047).
    pub fn addEffect(ctx: *Ctx, unit: ids.UnitId, added: effect.Effect) Exec.Error!void {
        try ctx.exec.emit(.{ .effect_added = .{ .unit = unit, .effect = added } });
    }

    pub fn removeEffect(ctx: *Ctx, unit: ids.UnitId, source: data.AbilityId) Exec.Error!void {
        if (ctx.reader.findEffect(unit, source) == null) return;
        try ctx.exec.emit(.{ .effect_removed = .{ .unit = unit, .source = source } });
    }

    /// Gaining BURROWED also gains HIDDEN (Part 11).
    pub fn addStatus(ctx: *Ctx, unit: ids.UnitId, status: effect.StatusKind) Exec.Error!void {
        if (ctx.reader.hasStatus(unit, status)) return;
        try ctx.setStatus(unit, status, true);
        if (status != .burrowed) return;
        if (!ctx.reader.hasStatus(unit, .hidden)) try ctx.setStatus(unit, .hidden, true);
    }

    /// Losing BURROWED also loses HIDDEN (Part 11).
    pub fn removeStatus(ctx: *Ctx, unit: ids.UnitId, status: effect.StatusKind) Exec.Error!void {
        if (!ctx.reader.hasStatus(unit, status)) return;
        try ctx.setStatus(unit, status, false);
        if (status != .burrowed) return;
        if (ctx.reader.hasStatus(unit, .hidden)) try ctx.setStatus(unit, .hidden, false);
    }

    /// Dice the using player rolls; the faces live in the Exec's arena.
    pub fn rollD6(ctx: *Ctx, count: u8) Exec.Error![]const Event.DieFace {
        return ctx.exec.rollD6(count, ctx.use.player, .ability, null);
    }

    /// "Counts as activated this Phase."
    pub fn markActivated(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        _ = ctx;
        _ = unit;
        @panic("M2-I");
    }

    /// "Remove its Activation Marker."
    pub fn clearActivation(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        _ = ctx;
        _ = unit;
        @panic("M2-I");
    }

    pub fn nonLethalDamage(ctx: *Ctx, unit: ids.UnitId, amount: u16) Exec.Error!void {
        _ = ctx;
        _ = unit;
        _ = amount;
        @panic("M2-I");
    }

    pub fn heal(ctx: *Ctx, unit: ids.UnitId, amount: u16) Exec.Error!void {
        _ = ctx;
        _ = unit;
        _ = amount;
        @panic("M2-I");
    }

    /// Of the attack waiting on this Reaction.
    pub fn reducePendingDamage(ctx: *Ctx, amount: u16) Exec.Error!void {
        _ = ctx;
        _ = amount;
        @panic("M2-I");
    }

    /// To the attack waiting on this Reaction, before it rolls.
    pub fn addAttackDice(ctx: *Ctx, amount: i8) Exec.Error!void {
        _ = ctx;
        _ = amount;
        @panic("M2-I");
    }

    /// HITS `count` (`damage`): queued, runs after `resolve` returns.
    pub fn hits(ctx: *Ctx, unit: ids.UnitId, count: u8, damage: u8) Exec.Error!void {
        _ = ctx;
        _ = unit;
        _ = count;
        _ = damage;
        @panic("M2-I");
    }

    /// Asks `player`; the ability's `resume_` gets `stage` and the answer.
    pub fn choose(
        ctx: *Ctx,
        player: ids.PlayerId,
        option_count: u8,
        default: u8,
        kind: ChoiceKind,
        stage: u8,
    ) Exec.Error!void {
        _ = ctx;
        _ = player;
        _ = option_count;
        _ = default;
        _ = kind;
        _ = stage;
        @panic("M2-I");
    }

    pub fn claimFirstPlayer(ctx: *Ctx, player: ids.PlayerId, locked: bool) Exec.Error!void {
        _ = ctx;
        _ = player;
        _ = locked;
        @panic("M2-I");
    }

    pub fn addToken(ctx: *Ctx, token: Token) Exec.Error!void {
        _ = ctx;
        _ = token;
        @panic("M2-I");
    }

    pub fn removeToken(ctx: *Ctx, id: u16) Exec.Error!void {
        _ = ctx;
        _ = id;
        @panic("M2-I");
    }

    /// A Move Action that is not the Unit's Action (Go! Go! Go!).
    pub fn performMove(
        ctx: *Ctx,
        unit: ids.UnitId,
        path: command.LeaderPath,
        distance_max: u32,
    ) Exec.Error!?Rejection {
        _ = ctx;
        _ = unit;
        _ = path;
        _ = distance_max;
        @panic("M2-I");
    }

    fn setStatus(
        ctx: *Ctx,
        unit: ids.UnitId,
        status: effect.StatusKind,
        on: bool,
    ) Exec.Error!void {
        try ctx.exec.emit(.{ .status_changed = .{ .unit = unit, .status = status, .on = on } });
    }
};

/// An ability waiting on a Decision it asked for.
pub const AbilityResolution = struct {
    player: ids.PlayerId,
    owner: command.AbilityOwner,
    ability: data.AbilityId,
    acting_unit: ?ids.UnitId,
    targets: []const command.Target,
    trigger: ?Trigger = null,
    /// Which of the ability's own steps comes next.
    stage: u8 = 0,
};

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    fn init(fixture: *Fixture) !void {
        fixture.arena = .init(std.testing.allocator);
        const arena = fixture.arena.allocator();
        const setup: @import("../setup.zig").Setup = .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{
                .{ .id = 1, .owner = 1, .profile = .marine, .deployed = false, .models = &.{} },
            },
        };
        fixture.state = try @import("../game.zig").newGame(arena, setup, .current, 42);
        fixture.exec = .{ .arena = arena, .state = &fixture.state };
    }

    fn ctx(fixture: *Fixture) Ctx {
        return .{
            .exec = &fixture.exec,
            .reader = .{ .view = &fixture.state.public, .arena = fixture.arena.allocator() },
            .use = .{
                .player = 1,
                .owner = .{ .unit = 1 },
                .ability = .stimpack,
                .acting_unit = 1,
                .targets = &.{},
            },
        };
    }
};

test "every method of Ctx compiles" {
    std.testing.refAllDecls(Ctx);
}

test "effects are added, replaced by source and removed, each as an event" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    var ctx = fixture.ctx();
    var buff: effect.Effect = .{
        .source = .stimpack,
        .kind = .{ .buff = .{ .characteristic = .speed, .amount = 2 } },
    };
    try ctx.addEffect(1, buff);
    buff.kind.buff.amount = 3;
    try ctx.addEffect(1, buff);
    try std.testing.expectEqual(1, ctx.reader.unit(1).effects.len);
    try std.testing.expectEqual(3, ctx.reader.findEffect(1, .stimpack).?.kind.buff.amount);
    try ctx.removeEffect(1, .stimpack);
    try ctx.removeEffect(1, .stimpack);
    try std.testing.expectEqual(0, ctx.reader.unit(1).effects.len);
    try std.testing.expectEqual(3, fixture.exec.events.items.len);
}

test "BURROWED brings HIDDEN and takes it away again" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    var ctx = fixture.ctx();
    try ctx.addStatus(1, .burrowed);
    try std.testing.expect(ctx.reader.hasStatus(1, .burrowed));
    try std.testing.expect(ctx.reader.hasStatus(1, .hidden));
    try ctx.addStatus(1, .burrowed);
    try std.testing.expectEqual(2, fixture.exec.events.items.len);
    try ctx.removeStatus(1, .burrowed);
    try std.testing.expect(!ctx.reader.hasStatus(1, .hidden));
    try std.testing.expectEqual(4, fixture.exec.events.items.len);
}

test "HIDDEN from elsewhere stays when a Unit that is not BURROWED loses BURROWED" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    var ctx = fixture.ctx();
    try ctx.addStatus(1, .hidden);
    try ctx.removeStatus(1, .burrowed);
    try std.testing.expect(ctx.reader.hasStatus(1, .hidden));
    try std.testing.expectEqual(1, fixture.exec.events.items.len);
}

test "an ability's dice are rolled by the player using it" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    var ctx = fixture.ctx();
    fixture.state.forced_dice = &.{ 5, 2 };
    try std.testing.expectEqualSlices(Event.DieFace, &.{ 5, 2 }, try ctx.rollD6(2));
    const rolled = fixture.exec.events.items[0].dice_rolled;
    try std.testing.expectEqual(1, rolled.player.?);
    try std.testing.expectEqual(.ability, rolled.purpose);
}
