//! Trigger dispatch: running the passives and Effects that listen for a Trigger, and what an
//! ability does to its Unit's turn.
//!
//! A Trigger that Reactions answer is offered first (`reactions.offer` queues its windows),
//! then notified here. Start and End of the Round keep R-061's Choice (`flow/phases.zig`), and
//! run each `on` through `runOn`.
//!
//! A passive whose effect cannot be carried out does nothing at all (R-171): what it changed is
//! undone, with the dice it rolled, the Choices it asked and the HITS it queued. The command
//! that triggered it, and the other listeners, stand. A refusal in the answer to a Choice that
//! an `on` asked refuses that answer, like any answer.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const abilities = @import("../abilities.zig");
const content = @import("../content.zig");
const ids = @import("../ids.zig");
const owners = @import("owner.zig");
const reactions = @import("../reactions.zig");
const statuses = @import("../statuses.zig");
const activation = @import("../flow/activation.zig");
const AbilityOwner = @import("../command.zig").AbilityOwner;
const Ctx = @import("ctx.zig").Ctx;
const Effect = @import("../effect.zig").Effect;
const Exec = @import("../exec.zig").Exec;
const Reader = @import("reader.zig").Reader;
const Trigger = @import("../trigger.zig").Trigger;
const TriggerKind = @import("../trigger.zig").TriggerKind;
const Unit = @import("../unit.zig").Unit;

const log = std.log.scoped(.abilities);

/// Soft limit: Triggers fired from inside `on` code, one inside another (a DEBUFF whose
/// `debuff_received` passive gives another DEBUFF). Card text can chain them; at this depth the
/// Trigger is not notified, and that is reported.
pub const trigger_depth_max = 4;

const Lookup = abilities.Lookup;
const Occasion = abilities.Occasion;

/// Where a dispatch's HITS wait, and how deep inside other `on` code it runs.
pub const Nesting = struct {
    /// `hits.zig`: the Resolution stack's length they wait at. Null is its length now.
    floor: ?usize = null,
    depth: u8 = 0,
};

/// Tests only: the code `notify` and `fire` run in place of the engine's own abilities, so a
/// test hears the Triggers flow fires deep inside an attack or an Activation.
pub var test_lookup: if (builtin.is_test) ?*const Lookup else void =
    if (builtin.is_test) null else {};

/// Runs every written passive and Effect `on` for `trigger` (R-098).
pub fn notify(exec: *Exec, trigger: Trigger) Exec.Error!void {
    return notifyFrom(engineLookup(), exec, trigger, .{});
}

/// `notify` with the abilities' code from `lookup`, so tests can supply their own.
pub fn notifyWith(comptime lookup: Lookup, exec: *Exec, trigger: Trigger) Exec.Error!void {
    return notifyFrom(&lookup, exec, trigger, .{});
}

/// A Choice an `on` asks is answered after the other listeners of the Trigger have run.
pub fn notifyFrom(
    lookup: *const Lookup,
    exec: *Exec,
    trigger: Trigger,
    nesting: Nesting,
) Exec.Error!void {
    assert(trigger != .round_started);
    assert(trigger != .round_ending);
    assert(nesting.depth <= trigger_depth_max);
    const floor = nesting.floor orelse exec.state.resolving.len;
    assert(floor <= exec.state.resolving.len);
    if (nesting.depth == trigger_depth_max) {
        log.warn("{t} not notified: {d} Triggers deep", .{
            @as(TriggerKind, trigger),
            trigger_depth_max,
        });
        return;
    }
    switch (trigger) {
        // R-109: the start and end of every Action, and the end of every ability.
        .action_started, .action_resolved, .ability_resolved => {
            try statuses.revealDetected(lookup, exec);
        },
        else => {},
    }
    // A Choice keeps the Trigger in a Resolution: its slices must outlive the command.
    const kept = try reactions.owned(exec.arena, trigger);
    const heard = try listeners(lookup, exec, kept);
    for (heard) |occasion| {
        if (!stillThere(exec, occasion)) continue;
        try runOn(lookup, exec, occasion, .{ .floor = floor, .depth = nesting.depth });
    }
}

/// `offer` then `notify`: a Trigger that Reactions and passives both answer.
pub fn fire(exec: *Exec, trigger: Trigger) Exec.Error!void {
    try reactions.offer(exec, trigger);
    try notify(exec, trigger);
}

/// `fire` from inside ability code: one Trigger deeper, with the running code's lookup.
/// Reactions are offered with the engine's own abilities.
pub fn fireFrom(ctx: *const Ctx, trigger: Trigger) Exec.Error!void {
    try reactions.offer(ctx.exec, trigger);
    try notifyFrom(ctx.lookup, ctx.exec, trigger, .{ .depth = ctx.depth + 1 });
}

/// "Instead of performing an action": the ability is the Unit's action, and nothing else
/// follows; abilities used after an action still may (R-101). The ability's `check` refuses
/// once the Action is spent (`activation.actionTaken`).
pub fn consumeAction(ctx: *Ctx) Exec.Error!void {
    const use = ctx.use.?;
    try activation.consumeAction(ctx.lookup, ctx.exec, use.acting_unit.?);
}

/// Runs one passive's `on`, giving it a Use so that it may `choose` or `askInput` like a
/// resolving ability.
pub fn runOn(
    lookup: *const Lookup,
    exec: *Exec,
    occasion: Occasion,
    nesting: Nesting,
) Exec.Error!void {
    const written = lookup(occasion.ability);
    // Only passives with `on` are listed; a test may list one without.
    const on = written.on orelse return;
    var ctx: Ctx = .{
        .exec = exec,
        .reader = exec.reader(),
        .player = occasion.player,
        .ability = occasion.ability,
        .use = .{
            .player = occasion.player,
            .owner = occasion.owner,
            .ability = occasion.ability,
            .acting_unit = null,
            .targets = &.{},
            .trigger = occasion.trigger,
        },
        .resolving_floor = nesting.floor orelse exec.state.resolving.len,
        .lookup = lookup,
        .depth = nesting.depth,
    };
    const before = exec.mark();
    on(&ctx, occasion) catch |err| switch (err) {
        // Nothing waits on an `on` to refuse: the command that triggered it stands, and the
        // passive leaves nothing behind.
        error.Refused => {
            exec.rollBack(before);
            return log.warn("{t} on {t} refused: {t}", .{
                occasion.ability,
                @as(TriggerKind, occasion.trigger),
                ctx.rejected.?,
            });
        },
        else => |rest| return rest,
    };
    // No compile-time check sees `choose`: an `on` that asked must be able to hear back.
    const resolving = exec.state.resolving;
    if (resolving.len > 0 and resolving[resolving.len - 1].kind == .ability) {
        if (resolving[resolving.len - 1].kind.ability.ability == occasion.ability) {
            assert(written.resume_ != null or written.resume_input != null);
        }
    }
}

/// The engine's own abilities, else in tests `test_lookup`.
pub fn engineLookup() *const Lookup {
    if (builtin.is_test) {
        if (test_lookup) |lookup| return lookup;
    }
    return &abilities.ability;
}

/// R-098: the Active Player's first, else the First Player Marker holder's; each player's cards
/// in card order, then their Units by id, then the Effects they made, by carrier, then their
/// tokens.
fn listeners(lookup: *const Lookup, exec: *Exec, trigger: Trigger) Exec.Error![]const Occasion {
    var found: std.ArrayList(Occasion) = .empty;
    const view = exec.view();
    const first = view.active_player orelse view.first_player;
    for ([_]ids.PlayerId{ first, 1 - first }) |player| {
        try addCards(lookup, exec, &found, player, trigger);
        for (view.units) |*unit| {
            if (unit.owner != player or !unit.onBattlefield()) continue;
            try addUnit(lookup, exec, &found, unit, trigger);
        }
        for (view.units) |*unit| {
            if (!unit.onBattlefield()) continue;
            try addEffects(lookup, exec, &found, player, unit, trigger);
        }
        try addTokens(lookup, exec, &found, player, trigger);
    }
    return found.items;
}

fn addCards(
    lookup: *const Lookup,
    exec: *Exec,
    found: *std.ArrayList(Occasion),
    player: ids.PlayerId,
    trigger: Trigger,
) Exec.Error!void {
    const view = exec.view();
    for (view.players[player].cards, 0..) |held, index| {
        for (owners.cardAbilities(view.rules_version, held.card)) |text| {
            try add(lookup, exec, found, .{
                .player = player,
                .owner = .{ .card = @intCast(index) },
                .ability = text.id,
                .trigger = trigger,
            });
        }
    }
}

fn addUnit(
    lookup: *const Lookup,
    exec: *Exec,
    found: *std.ArrayList(Occasion),
    unit: *const Unit,
    trigger: Trigger,
) Exec.Error!void {
    const view = exec.view();
    const profile = content.unitProfile(view.rules_version, unit.profile);
    const owner: AbilityOwner = .{ .unit = unit.id };
    var occasion: Occasion = .{
        .player = unit.owner,
        .owner = owner,
        .ability = undefined,
        .trigger = trigger,
    };
    for (profile.abilities) |text| {
        occasion.ability = text.id;
        try add(lookup, exec, found, occasion);
    }
    for (profile.upgrades) |upgrade| {
        const text = upgrade.ability orelse continue;
        // `printed` knows whether the Unit took the upgrade.
        if (owners.printed(view, unit.owner, owner, text.id) == null) continue;
        occasion.ability = text.id;
        try add(lookup, exec, found, occasion);
    }
}

/// The Effects on `carrier` that `player` made: its source answers for them (`Holder.effect`).
fn addEffects(
    lookup: *const Lookup,
    exec: *Exec,
    found: *std.ArrayList(Occasion),
    player: ids.PlayerId,
    carrier: *const Unit,
    trigger: Trigger,
) Exec.Error!void {
    for (carrier.effects) |held| {
        const maker = makerOf(exec, carrier, held);
        if (maker.owner != player) continue;
        try add(lookup, exec, found, .{
            .player = player,
            .owner = .{ .unit = maker.id },
            .ability = held.source,
            .trigger = trigger,
            .carrier = carrier.id,
            .effect = held,
        });
    }
}

/// One listener for each Unit's tokens of an ability that `listens_from_token`.
fn addTokens(
    lookup: *const Lookup,
    exec: *Exec,
    found: *std.ArrayList(Occasion),
    player: ids.PlayerId,
    trigger: Trigger,
) Exec.Error!void {
    const held = exec.view().tokens;
    for (held, 0..) |token, index| {
        if (token.owner != player) continue;
        const ability = token.ability orelse continue;
        const maker = token.from_unit orelse continue;
        if (!lookup(ability).listens_from_token) continue;
        const listed = for (held[0..index]) |earlier| {
            if (earlier.ability == ability and earlier.from_unit == maker) break true;
        } else false;
        if (listed) continue;
        try add(lookup, exec, found, .{
            .player = player,
            .owner = .{ .unit = maker },
            .ability = ability,
            .trigger = trigger,
            .token = token.id,
        });
    }
}

/// The Unit that made the Effect, else the one carrying it.
fn makerOf(exec: *const Exec, carrier: *const Unit, held: Effect) *const Unit {
    const from = held.from_unit orelse return carrier;
    return exec.view().findUnit(from) orelse carrier;
}

/// Keeps a written passive with `on` for this kind whose `eligible`, if any, agrees.
fn add(
    lookup: *const Lookup,
    exec: *Exec,
    found: *std.ArrayList(Occasion),
    occasion: Occasion,
) Exec.Error!void {
    const written = lookup(occasion.ability);
    if (!written.implemented or written.on == null) return;
    const kind: TriggerKind = occasion.trigger;
    if (std.mem.findScalar(TriggerKind, written.triggers, kind) == null) return;
    if (written.eligible) |eligible| {
        const reader = exec.reader();
        if (!eligible(&reader, occasion)) return;
    }
    try found.append(exec.arena, occasion);
}

/// An earlier listener may have removed the Unit or the Effect.
fn stillThere(exec: *const Exec, occasion: Occasion) bool {
    const view = exec.view();
    if (occasion.token) |id| {
        for (view.tokens) |token| {
            if (token.id == id) return true;
        }
        return false;
    }
    if (occasion.carrier) |carrier| {
        const unit = view.findUnit(carrier) orelse return false;
        if (!unit.onBattlefield()) return false;
        for (unit.effects) |held| {
            if (held.source == occasion.ability) return true;
        }
        return false;
    }
    return switch (occasion.owner) {
        .unit => |id| (view.findUnit(id) orelse return false).onBattlefield(),
        .card => true,
    };
}
