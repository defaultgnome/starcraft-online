//! How ability code changes a game: every method emits events. Append-only (ADR-0001): never
//! change what a method means, add `name_v2` instead.

const std = @import("std");
const data = @import("data");
const abilities = @import("../abilities.zig");
const command = @import("../command.zig");
const effect = @import("../effect.zig");
const ids = @import("../ids.zig");
const sequence = @import("../attack/sequence.zig");
const movement = @import("../actions/movement.zig");
const ChoiceKind = @import("../decision.zig").ChoiceKind;
const Event = @import("../event.zig").Event;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Resolution = @import("../resolution.zig").Resolution;
const RulesVersion = @import("../rules_version.zig").RulesVersion;
const State = @import("../state.zig").State;
const token_file = @import("../token.zig");
const Token = token_file.Token;
const Trigger = @import("../trigger.zig").Trigger;

const log = std.log.scoped(.abilities);
const decision_stack_depth_max = @import("../apply.zig").decision_stack_depth_max;

/// Soft limit: work waiting on the Resolution stack at which no more HITS are queued, which
/// leaves the rest of the stack to resolving them. One ability hitting many Units can reach it.
pub const hits_waiting_max = decision_stack_depth_max / 2;

pub const Ctx = struct {
    exec: *Exec,
    reader: Reader,
    /// Whose ability is running, and which.
    player: ids.PlayerId,
    ability: data.AbilityId,
    /// The use being resolved, for `choose`; null when a trigger runs an ability's `on`.
    use: ?abilities.Use = null,
    /// Set by the first work this `Ctx` leaves waiting: queued HITS go beneath all of it.
    base: ?Base = null,
    /// Why a Move the ability made was refused: whoever ran the ability returns it for the
    /// command.
    rejected: ?Rejection = null,

    const Base = struct {
        index: usize,
        waits_on_depth: u8,
    };

    pub const Choice = struct {
        player: ids.PlayerId,
        option_count: u8,
        default: u8,
        kind: ChoiceKind = .generic,
        /// Which of the ability's own steps the answer continues.
        stage: u8 = 0,
    };

    /// HITS `count` (`damage`).
    pub const Hits = struct {
        unit: ids.UnitId,
        count: u8,
        damage: u8,
    };

    pub fn before(ctx: *const Ctx, comptime version: RulesVersion) bool {
        return ctx.reader.before(version);
    }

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
        return ctx.exec.rollD6(count, ctx.player, .ability, null);
    }

    /// "Counts as activated this Phase" (R-055).
    pub fn markActivated(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        if (ctx.reader.activatedThisPhase(unit)) return;
        const phase = ctx.exec.view().phase;
        try ctx.exec.emit(.{ .activation_marked = .{ .unit = unit, .phase = phase } });
    }

    /// "Remove its Activation Marker" (R-055).
    pub fn clearActivation(ctx: *Ctx, unit: ids.UnitId) Exec.Error!void {
        if (ctx.reader.unit(unit).activated_in == null) return;
        try ctx.exec.emit(.{ .activation_cleared = .{ .unit = unit } });
    }

    /// Removes no Model; it can end SHIELDED (R-078).
    pub fn nonLethalDamage(ctx: *Ctx, unit: ids.UnitId, amount: u16) Exec.Error!void {
        if (amount == 0) return;
        try ctx.exec.emit(.{ .damage_added = .{
            .unit = unit,
            .amount = amount,
            .non_lethal = true,
        } });
        const shield = ctx.reader.profile(unit).shield orelse return;
        if (ctx.reader.unit(unit).damage > shield) try ctx.removeStatus(unit, .shielded);
    }

    /// HEAL never restores SHIELDED.
    pub fn heal(ctx: *Ctx, unit: ids.UnitId, amount: u16) Exec.Error!void {
        const healed = @min(amount, ctx.reader.unit(unit).damage);
        if (healed == 0) return;
        try ctx.exec.emit(.{ .damage_removed = .{ .unit = unit, .amount = healed } });
    }

    /// Of the attack waiting on this Reaction; nothing when none has Damage still to total.
    pub fn reducePendingDamage(ctx: *Ctx, amount: u16) Exec.Error!void {
        const stage = ctx.waitingStage() orelse return;
        // Between two pools nothing is pending: the next one is yet to be announced.
        if (stage == .announce) return;
        try sequence.reducePendingDamage(ctx.exec, amount);
    }

    /// To the attack waiting on this Reaction; nothing when none has yet to roll.
    pub fn addAttackDice(ctx: *Ctx, amount: i8) Exec.Error!void {
        if (ctx.waitingStage() != .hit) return;
        try sequence.addAttackDice(ctx.exec, amount);
    }

    /// Queued: runs after `resolve` returns, in call order, with no roll to hit. Nothing
    /// happens to a Unit that is not on the battlefield.
    pub fn hits(ctx: *Ctx, queued: Hits) Exec.Error!void {
        if (queued.count == 0) return;
        const target = ctx.exec.view().findUnit(queued.unit) orelse return;
        if (!target.onBattlefield()) return;
        if (ctx.exec.state.resolving.len >= hits_waiting_max) {
            log.warn("{d} HITS on Unit {d} dropped", .{ queued.count, queued.unit });
            return;
        }
        const base = ctx.markBase();
        try sequence.start(ctx.exec, .{
            .attacker = ctx.hitsSource(queued.unit),
            .weapon = 0,
            .target = queued.unit,
            .phase = .assault,
            .acting_models = &.{},
            .long_range_models = 0,
            .hits = .{ .count = queued.count, .damage = queued.damage },
            .casualty_rule = .any,
        });
        try ctx.sink(base);
    }

    /// Asks a player; the ability's `resume_` gets the answer. Only while an ability is being
    /// used or resumed, and only a `.generic` Choice: `step` routes the other kinds elsewhere.
    pub fn choose(ctx: *Ctx, asked: Choice) Exec.Error!void {
        std.debug.assert(asked.kind == .generic);
        std.debug.assert(asked.default < asked.option_count);
        const use = ctx.use.?;
        _ = ctx.markBase();
        try ctx.exec.pushResolution(.{ .ability = .{
            .player = use.player,
            .owner = use.owner,
            .ability = use.ability,
            .acting_unit = use.acting_unit,
            .targets = use.targets,
            .trigger = use.trigger,
            .stage = asked.stage,
        } });
        try ctx.exec.pushDecision(.{ .choice = .{
            .player = asked.player,
            .option_count = asked.option_count,
            .option_default = asked.default,
            .kind = asked.kind,
        } });
    }

    /// Once locked, the marker stays where it is until the Phase ends.
    pub fn claimFirstPlayer(ctx: *Ctx, player: ids.PlayerId, locked: bool) Exec.Error!void {
        if (ctx.exec.view().first_player_locked) return;
        try ctx.exec.emit(.{ .first_player_set = .{ .player = player, .locked = locked } });
    }

    /// Past the soft limit of tokens in a game none is added, and nothing tells the player. No
    /// written ability places one; one that does must refuse in its `check` at `tokens_max`.
    pub fn addToken(ctx: *Ctx, token: Token) Exec.Error!void {
        if (ctx.exec.view().tokens.len >= token_file.tokens_max) return;
        try ctx.exec.emit(.{ .token_added = token });
    }

    pub fn removeToken(ctx: *Ctx, id: u16) Exec.Error!void {
        for (ctx.exec.view().tokens) |held| {
            if (held.id != id) continue;
            return ctx.exec.emit(.{ .token_removed = .{ .id = id } });
        }
    }

    /// A Move Action that is not the Unit's Action (Go! Go! Go!), of at most `distance_max`
    /// (1/100 inch). A refused one emits nothing and refuses the whole command (`rejected`).
    pub fn performMove(
        ctx: *Ctx,
        unit: ids.UnitId,
        path: command.LeaderPath,
        distance_max: i32,
    ) Exec.Error!?Rejection {
        const refused = try movement.moveWithin(ctx.exec, unit, .{
            .unit = unit,
            .leader = path.leader,
            .to = path.to,
            .waypoints = path.waypoints,
            .followers = path.followers,
        }, @intCast(@max(distance_max, 0)));
        if (refused) |why| ctx.rejected = why;
        return refused;
    }

    fn markBase(ctx: *Ctx) Base {
        if (ctx.base == null) ctx.base = .{
            .index = ctx.exec.state.resolving.len,
            .waits_on_depth = @intCast(ctx.exec.view().decisions.len + 1),
        };
        return ctx.base.?;
    }

    /// Moves the Resolution just pushed down to `base`, so that it resumes last.
    fn sink(ctx: *Ctx, base: Base) Exec.Error!void {
        const held = try ctx.exec.arena.dupe(Resolution, ctx.exec.state.resolving);
        held[held.len - 1].waits_on_depth = base.waits_on_depth;
        std.mem.rotate(Resolution, held[base.index..], held.len - 1 - base.index);
        ctx.exec.state.resolving = held;
    }

    /// The Unit the HITS come from: the Activated one, else the one whose ability it is. A
    /// card's ability with neither has none, which the attack sequence is told by naming the
    /// target itself.
    fn hitsSource(ctx: *const Ctx, target: ids.UnitId) ids.UnitId {
        const use = ctx.use orelse return target;
        if (use.acting_unit) |unit| return unit;
        return switch (use.owner) {
            .unit => |unit| unit,
            .card => target,
        };
    }

    /// Where the topmost attack on the Resolution stack has got to.
    fn waitingStage(ctx: *const Ctx) ?sequence.AttackResolution.Stage {
        const resolving = ctx.exec.state.resolving;
        var index = resolving.len;
        while (index > 0) {
            index -= 1;
            if (resolving[index].kind == .attack) return resolving[index].kind.attack.stage;
        }
        return null;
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
        fixture.state = try @import("../game.zig").handBuiltGame(arena, setup, .current, 42);
        fixture.exec = .{ .arena = arena, .state = &fixture.state };
    }

    fn ctx(fixture: *Fixture) Ctx {
        return .{
            .exec = &fixture.exec,
            .reader = .{ .view = &fixture.state.public, .arena = fixture.arena.allocator() },
            .player = 1,
            .ability = .stimpack,
        };
    }
};

test "R-055 an Activation Marker is set and cleared, each once" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    var ctx = fixture.ctx();
    try ctx.markActivated(1);
    try ctx.markActivated(1);
    try std.testing.expect(ctx.reader.activatedThisPhase(1));
    try ctx.clearActivation(1);
    try ctx.clearActivation(1);
    try std.testing.expect(!ctx.reader.activatedThisPhase(1));
    try std.testing.expectEqual(2, fixture.exec.events.items.len);
}

test "NON-LETHAL DAMAGE past the Shield ends SHIELDED, and HEAL does not restore it" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    fixture.state.public.units = &.{
        .{ .id = 1, .owner = 1, .profile = .zealot, .deployed = false, .models = &.{} },
    };
    var ctx = fixture.ctx();
    const shield = ctx.reader.profile(1).shield.?;
    try ctx.addStatus(1, .shielded);
    try ctx.nonLethalDamage(1, shield);
    try std.testing.expect(ctx.reader.hasStatus(1, .shielded));
    try ctx.nonLethalDamage(1, 1);
    try std.testing.expect(!ctx.reader.hasStatus(1, .shielded));
    try ctx.heal(1, 200);
    try std.testing.expectEqual(0, ctx.reader.unit(1).damage);
    try std.testing.expect(!ctx.reader.hasStatus(1, .shielded));
    const events = fixture.exec.events.items.len;
    try ctx.heal(1, 1);
    try ctx.nonLethalDamage(1, 0);
    try std.testing.expectEqual(events, fixture.exec.events.items.len);
}

test "a locked First Player Marker cannot be claimed again" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    var ctx = fixture.ctx();
    try ctx.claimFirstPlayer(1, true);
    try ctx.claimFirstPlayer(0, false);
    try std.testing.expectEqual(1, fixture.state.public.first_player);
    try std.testing.expect(fixture.state.public.first_player_locked);
}

test "tokens are added up to the limit and removed once" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    var ctx = fixture.ctx();
    var token: Token = .{
        .id = 0,
        .kind = .faction_indicator,
        .owner = 1,
        .from_unit = null,
        .circle = .{ .centre = .{ .x = 100, .y = 100 }, .radius = 50 },
    };
    for (0..token_file.tokens_max + 1) |id| {
        token.id = @intCast(id);
        try ctx.addToken(token);
    }
    try std.testing.expectEqual(token_file.tokens_max, fixture.state.public.tokens.len);
    try ctx.removeToken(0);
    try ctx.removeToken(0);
    try std.testing.expectEqual(token_file.tokens_max - 1, fixture.state.public.tokens.len);
}

test {
    _ = @import("ctx_test.zig");
}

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
