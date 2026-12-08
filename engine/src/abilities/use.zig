//! Using an Active Ability: its limits and cost, then its own check and resolution.

const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @import("data");
const abilities = @import("../abilities.zig");
const activation = @import("../flow/activation.zig");
const arrival = @import("arrival.zig");
const command = @import("../command.zig");
const geometry = @import("../geometry.zig");
const ids = @import("../ids.zig");
const availability = @import("availability.zig");
const casualties = @import("../attack/casualties.zig");
const costs = @import("costs.zig");
const ctx_file = @import("ctx.zig");
const notify = @import("notify.zig");
const payment = @import("payment.zig");
const redaction = @import("../view_redaction.zig");
const scene = @import("../query/scene.zig");
const statuses = @import("../statuses.zig");
const CardIndex = @import("../player.zig").CardIndex;
const Event = @import("../event.zig").Event;
const Command = command.Command;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;

/// Soft limit: targets one command may name.
pub const command_targets_max = 8;

const Lookup = abilities.Lookup;

/// The player is the one the top Decision names. Everything is checked before the first event
/// (R-054), except a Move the ability makes: its refusal comes after, and `step` drops the lot.
pub fn handleUse(exec: *Exec, used: Command.UseAbility) Exec.Error!?Rejection {
    return useWith(abilities.ability, exec, used);
}

/// `handleUse` with the abilities' code from `lookup`, so tests can supply their own.
pub fn useWith(
    comptime lookup: Lookup,
    exec: *Exec,
    used: Command.UseAbility,
) Exec.Error!?Rejection {
    const view = exec.view();
    const top = view.decisionTop() orelse return .no_decision_pending;
    const player = top.player();
    const printed = switch (availability.of(view, player, used.unit, used.owner, used.ability)) {
        .refused => |refused| return refused,
        .printed => |printed| printed,
    };
    if (turnRefusal(exec.state, used.unit)) |refused| return refused;
    const written = lookup(used.ability);
    if (!written.implemented) return .ability_not_implemented;
    // Logged now, a path nothing reads could replay differently later.
    if (used.path != null and !written.takes_path) return .end_illegal;
    const hiding = ownHiddenFor(written);
    if (targetsRefusalHiding(view, player, used.targets, hiding)) |refused| return refused;
    if (used.option >= written.option_count) return .target_illegal;
    const used_card = switch (used.owner) {
        .card => |index| index,
        .unit => null,
    };
    var use = try useOf(exec.arena, player, used);
    const reader = exec.readerOf(view);
    const priced = costs.price(
        lookup,
        &reader,
        use,
        used.unit,
        printed,
        used.payment,
        used.discounts,
    );
    const due = switch (priced) {
        .refused => |refused| return refused,
        .due => |due| due,
    };
    if (payment.check(view, player, due.cost, used_card, used.payment)) |refused| {
        return refused;
    }
    use.paid = due.paid;
    if (written.check.?(&reader, use)) |refused| return refused;

    const discounts = try exec.arena.dupe(command.Discount, used.discounts);
    // Before the first event of the use, which names the Unit and its targets.
    try arrival.revealInReserves(exec, used.unit);
    if (written.own_reserves_targets) {
        for (used.targets) |target| {
            if (target == .unit) try arrival.revealInReserves(exec, target.unit);
        }
    }
    try useCards(lookup, exec, use, discounts);
    return payAndResolve(lookup, exec, use, use.acting_unit, used.payment, discounts);
}

/// R-104: each card discount is the player's Reaction, and the card stays Ready.
fn useCards(
    comptime lookup: Lookup,
    exec: *Exec,
    use: abilities.Use,
    discounts: []const command.Discount,
) Exec.Error!void {
    for (discounts) |discount| {
        if (discount != .card) continue;
        const reader = exec.reader();
        try exec.emit(.{ .ability_used = .{
            .owner = .{ .card = discount.card },
            .player = use.player,
            .ability = costs.discountAbility(
                lookup,
                &reader,
                use,
                use.acting_unit.?,
                discount.card,
            ),
            .unit = use.acting_unit,
            .targets = &.{},
        } });
    }
}

/// The command as ability code sees it. The command's slices live only for this step, and
/// events and Resolutions keep a Use's, so they are copied into `arena`.
pub fn useOf(
    arena: Allocator,
    player: ids.PlayerId,
    used: Command.UseAbility,
) Allocator.Error!abilities.Use {
    var path = used.path;
    if (path) |*owned| {
        owned.waypoints = try arena.dupe(geometry.Point, owned.waypoints);
        owned.followers = try arena.dupe(geometry.Point, owned.followers);
    }
    return .{
        .player = player,
        .owner = used.owner,
        .ability = used.ability,
        .acting_unit = used.unit,
        .targets = try arena.dupe(command.Target, used.targets),
        .option = used.option,
        .path = path,
    };
}

/// Pays for a use that passed every check, records it and runs the ability; once it is over,
/// `ability_resolved`. `unit` is the one the use counts against. Returns why a Move the ability
/// made was refused, for the command.
pub fn payAndResolve(
    comptime lookup: Lookup,
    exec: *Exec,
    use: abilities.Use,
    unit: ?ids.UnitId,
    paid: []const CardIndex,
    discounts: []const command.Discount,
) Exec.Error!?Rejection {
    switch (use.owner) {
        .card => |card| try payment.pay(exec, use.player, &.{card}),
        .unit => {},
    }
    try payment.pay(exec, use.player, paid);
    try exec.emit(.{ .ability_used = .{
        .owner = use.owner,
        .player = use.player,
        .ability = use.ability,
        .unit = unit,
        .targets = use.targets,
    } });
    if (unit) |counted| try costs.spend(lookup, exec, use, counted);
    // R-109: the start of an ability. Before the Ctx, so that a window it opens is not taken
    // for a Decision the ability asked.
    try statuses.revealDetected(&lookup, exec);
    var ctx: ctx_file.Ctx = .{
        .exec = exec,
        .reader = exec.reader(),
        .player = use.player,
        .ability = use.ability,
        .use = use,
        .resolving_floor = exec.state.resolving.len,
        .lookup = &lookup,
        .resolved = .{
            .player = use.player,
            .unit = unit,
            .ability = use.ability,
            .from_card = use.owner == .card,
        },
    };
    const written = lookup(use.ability);
    const resolving_from = exec.events.items.len;
    if (try run(&ctx, written.resolve.?(&ctx, use))) |why| return why;
    // No compile-time check sees `choose`: an ability that asked must be able to hear back.
    if (asked(&ctx)) std.debug.assert(written.resume_ != null or written.resume_input != null);
    try consume(exec, discounts, resolving_from);
    return finish(&ctx);
}

/// R-105: after the ability, so that the Reactions the loss opens wait on top of whatever the
/// ability asked or queued. The ability's own removals, its events from `since` on, shift the
/// named Model's index.
fn consume(exec: *Exec, discounts: []const command.Discount, since: usize) Exec.Error!void {
    for (discounts) |discount| {
        if (discount != .consume) continue;
        const named = discount.consume;
        const index = indexNow(exec.events.items[since..], named) orelse continue;
        try casualties.destroy(exec, named.unit, &.{index}, false);
    }
}

/// Where `named` is after `events`; null if they removed it.
fn indexNow(events: []const Event, named: Event.ModelRef) ?ids.ModelIndex {
    var index = named.model;
    for (events) |event| {
        if (event != .model_removed or event.model_removed.unit != named.unit) continue;
        if (event.model_removed.model == index) return null;
        if (event.model_removed.model < index) index -= 1;
    }
    return index;
}

/// The Ctx an ability's answer resumes it with.
pub fn resumed(
    lookup: *const Lookup,
    exec: *Exec,
    waiting: ctx_file.AbilityResolution,
) ctx_file.Ctx {
    return .{
        .exec = exec,
        .reader = exec.reader(),
        .player = waiting.player,
        .ability = waiting.ability,
        .use = .{
            .player = waiting.player,
            .owner = waiting.owner,
            .ability = waiting.ability,
            .acting_unit = waiting.acting_unit,
            .targets = waiting.targets,
            .trigger = waiting.trigger,
            .option = waiting.option,
            .path = waiting.path,
            .paid = waiting.paid,
        },
        .resolving_floor = waiting.resolving_floor,
        .lookup = lookup,
        .resolved = waiting.resolved,
    };
}

/// The command's answer to what ability code did: why it was refused, or null. A refused
/// command is dropped whole, so stopping at the first refusal is unobservable.
pub fn run(ctx: *const ctx_file.Ctx, result: ctx_file.Ctx.Error!void) Exec.Error!?Rejection {
    result catch |err| switch (err) {
        error.Refused => return ctx.rejected.?,
        else => |rest| return rest,
    };
    return null;
}

/// A run of an ability is over: unless it asked again, so is the use, and `ability_resolved`
/// fires.
pub fn finish(ctx: *const ctx_file.Ctx) Exec.Error!?Rejection {
    const resolved = ctx.resolved orelse return null;
    if (asked(ctx)) return null;
    try notify.notifyFrom(ctx.lookup, ctx.exec, .{ .ability_resolved = resolved }, .{});
    return null;
}

/// Whether the run left a Decision of its own waiting, under whatever else it opened (a
/// Reaction Window) or not. An `on` the run set off asks for its own ability, with no
/// `ability_resolved` due.
fn asked(ctx: *const ctx_file.Ctx) bool {
    const resolving = ctx.exec.state.resolving;
    if (resolving.len <= ctx.resolving_floor) return false;
    for (resolving[ctx.resolving_floor..]) |resolution| {
        if (resolution.kind != .ability) continue;
        const waiting = resolution.kind.ability;
        if (waiting.resolving_floor != ctx.resolving_floor) continue;
        if (waiting.ability == ctx.ability and waiting.resolved != null) return true;
    }
    return false;
}

/// `step` sends it a Choice an ability asked for.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    return chooseWith(abilities.ability, exec, player, option);
}

pub fn chooseWith(
    comptime lookup: Lookup,
    exec: *Exec,
    player: ids.PlayerId,
    option: u8,
) Exec.Error!?Rejection {
    const top = exec.view().decisionTop() orelse return .no_decision_pending;
    if (top != .choice or top.choice.player != player) return .wrong_decision;
    if (option >= top.choice.option_count) return .wrong_decision;
    const resolving = exec.state.resolving;
    if (resolving.len == 0 or resolving[resolving.len - 1].kind != .ability) return .wrong_decision;
    try exec.popDecision();
    const waiting = exec.popResolution().kind.ability;
    var ctx = resumed(&lookup, exec, waiting);
    const answered = lookup(waiting.ability).resume_.?(&ctx, waiting, option);
    if (try run(&ctx, answered)) |why| return why;
    return finish(&ctx);
}

/// An ability's Resolution leaves with the answer to its Choice, in `handleChoose`, so `step`
/// never finds one to resume.
pub fn @"resume"(exec: *Exec, resolution: *ctx_file.AbilityResolution) Exec.Error!void {
    _ = exec;
    _ = resolution;
    unreachable;
}

/// Rules 10.2: before or after the Unit's action, or as it activates.
fn turnRefusal(state: *const State, unit: ids.UnitId) ?Rejection {
    const view = &state.public;
    switch (view.decisionTop().?) {
        .unit_turn => |turn| {
            if (turn.unit != unit or turn.stage == .in_action) return .not_eligible_now;
            // R-116 (FAQ): a Unit taking a Borrowed Action is not the activated Unit.
            if (activation.borrowing(state) == unit) return .not_eligible_now;
        },
        .activation => {
            if (view.findUnit(unit).?.activated_in == view.phase) return .already_activated;
        },
        else => return .wrong_decision,
    }
    return null;
}

/// Every target names something there is, before any ability code looks at it.
pub fn targetsRefusal(
    view: *const GameView,
    player: ids.PlayerId,
    targets: []const command.Target,
) ?Rejection {
    return targetsRefusalHiding(view, player, targets, .refused);
}

/// Whether a target may be the player's own Unit hidden in Reserves (Closed Lists).
pub const OwnHidden = enum {
    refused,
    /// An `ability_input` answer: the ability deploys it (`arrival.deployAtIndicator`), and the
    /// answer is no event. Or an ability that may name one (`own_reserves_targets`).
    allowed,
};

/// What `written` may name of the player's own hidden Units.
pub fn ownHiddenFor(written: abilities.Ability) OwnHidden {
    return if (written.own_reserves_targets) .allowed else .refused;
}

pub fn targetsRefusalHiding(
    view: *const GameView,
    player: ids.PlayerId,
    targets: []const command.Target,
    own_hidden: OwnHidden,
) ?Rejection {
    if (targets.len > command_targets_max) return .target_illegal;
    for (targets) |target| {
        const named = switch (target) {
            // No written ability aims at a token.
            .token => return .target_illegal,
            // ComSat Station: which stretches may be named is the ability's to judge.
            .edge => |edge| {
                if (!edge.fits(&view.map)) return .target_illegal;
                continue;
            },
            .card => |index| {
                if (index >= view.players[player].cards.len) return .target_illegal;
                continue;
            },
            .unit => |id| id,
            .model => |model| model.unit,
            .marker => |marker| {
                if (marker >= view.markers.len) return .target_illegal;
                continue;
            },
            .point => |point| {
                if (!scene.onBattlefield(&view.map, point)) return .target_illegal;
                continue;
            },
        };
        const unit = view.findUnit(named) orelse return .unit_not_found;
        // An event naming a hidden Unit would give it away (ADR-0012).
        if (view.roster == .closed and redaction.isHidden(unit)) {
            if (unit.owner != player) return .unit_not_found;
            if (own_hidden == .refused) return .unit_in_reserves;
        }
        if (target == .model and target.model.model >= unit.models.len) return .target_illegal;
    }
    return null;
}

test {
    _ = @import("use_test.zig");
}
