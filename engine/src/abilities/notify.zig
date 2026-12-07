//! Trigger dispatch: running the passives and Effects that listen for a Trigger, and what an
//! ability does to its Unit's turn.
//!
//! A Trigger that Reactions answer is offered first (`reactions.offer` queues its windows),
//! then notified here. Start and End of the Round keep R-061's Choice (`flow/phases.zig`).

const std = @import("std");
const assert = std.debug.assert;
const abilities = @import("../abilities.zig");
const content = @import("../content.zig");
const ids = @import("../ids.zig");
const owners = @import("owner.zig");
const reactions = @import("../reactions.zig");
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

const Lookup = abilities.Lookup;
const Occasion = abilities.Occasion;

/// Runs every written passive and Effect `on` for `trigger` (R-098).
pub fn notify(exec: *Exec, trigger: Trigger) Exec.Error!void {
    return notifyWith(abilities.ability, exec, trigger);
}

/// `notify` with the abilities' code from `lookup`, so tests can supply their own.
pub fn notifyWith(comptime lookup: Lookup, exec: *Exec, trigger: Trigger) Exec.Error!void {
    return notifyAbove(lookup, exec, trigger, exec.state.resolving.len);
}

/// `notifyWith` whose HITS wait at `floor`, beneath what lay above it (`hits.zig`). A Choice an
/// `on` asks is answered after the other listeners of the Trigger have run.
pub fn notifyAbove(
    comptime lookup: Lookup,
    exec: *Exec,
    trigger: Trigger,
    floor: usize,
) Exec.Error!void {
    assert(trigger != .round_started);
    assert(trigger != .round_ending);
    assert(floor <= exec.state.resolving.len);
    // A Choice keeps the Trigger in a Resolution: its slices must outlive the command.
    const kept = try reactions.owned(exec.arena, trigger);
    const heard = try listeners(lookup, exec, kept);
    for (heard) |occasion| {
        if (!stillThere(exec, occasion)) continue;
        try run(lookup, exec, occasion, floor);
    }
}

/// `offer` then `notify`: a Trigger Reactions answer, from inside ability code.
pub fn fire(exec: *Exec, trigger: Trigger) Exec.Error!void {
    try reactions.offer(exec, trigger);
    try notify(exec, trigger);
}

/// "Instead of performing an action": the ability is the Unit's action, and nothing else
/// follows; abilities used after an action still may (R-101).
pub fn consumeAction(ctx: *Ctx) Exec.Error!void {
    const use = ctx.use.?;
    try activation.consumeAction(ctx.exec, use.acting_unit.?);
}

/// R-098: the Active Player's first, else the First Player Marker holder's; each player's cards
/// in card order, then their Units by id, then the Effects they made, by carrier.
fn listeners(
    comptime lookup: Lookup,
    exec: *Exec,
    trigger: Trigger,
) Exec.Error![]const Occasion {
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
    }
    return found.items;
}

fn addCards(
    comptime lookup: Lookup,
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
    comptime lookup: Lookup,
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
    comptime lookup: Lookup,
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

/// The Unit that made the Effect, else the one carrying it.
fn makerOf(exec: *const Exec, carrier: *const Unit, held: Effect) *const Unit {
    const from = held.from_unit orelse return carrier;
    return exec.view().findUnit(from) orelse carrier;
}

/// Keeps a written passive with `on` for this kind whose `eligible`, if any, agrees.
fn add(
    comptime lookup: Lookup,
    exec: *Exec,
    found: *std.ArrayList(Occasion),
    occasion: Occasion,
) Exec.Error!void {
    const written = lookup(occasion.ability);
    if (!written.implemented or written.on == null) return;
    const kind: TriggerKind = occasion.trigger;
    if (std.mem.findScalar(TriggerKind, written.triggers, kind) == null) return;
    if (written.eligible) |eligible| {
        const reader: Reader = .{ .view = exec.view(), .arena = exec.arena };
        if (!eligible(&reader, occasion)) return;
    }
    try found.append(exec.arena, occasion);
}

/// An earlier listener may have removed the Unit or the Effect.
fn stillThere(exec: *const Exec, occasion: Occasion) bool {
    const view = exec.view();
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

/// The `on` gets a Use, so that it may `choose` like a resolving ability.
fn run(comptime lookup: Lookup, exec: *Exec, occasion: Occasion, floor: usize) Exec.Error!void {
    const written = lookup(occasion.ability);
    var ctx: Ctx = .{
        .exec = exec,
        .reader = .{ .view = exec.view(), .arena = exec.arena },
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
        .resolving_floor = floor,
    };
    try written.on.?(&ctx, occasion);
    // No compile-time check sees `choose`: an `on` that asked must be able to hear back.
    const resolving = exec.state.resolving;
    if (resolving.len > 0 and resolving[resolving.len - 1].kind == .ability) {
        if (resolving[resolving.len - 1].kind.ability.ability == occasion.ability) {
            assert(written.resume_ != null or written.resume_input != null);
        }
    }
    // Nothing waits on an `on` to refuse: the command that triggered it stands.
    if (ctx.rejected) |why| log.warn("{t} on {t} refused: {t}", .{
        occasion.ability,
        @as(TriggerKind, occasion.trigger),
        why,
    });
}
