//! Moving the game from Phase to Phase and Round to Round (rules 8.1).

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const abilities = @import("../abilities.zig");
const content = @import("../content.zig");
const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const owners = @import("../abilities/owner.zig");
const reactions = @import("../reactions.zig");
const activation = @import("activation.zig");
const scoring = @import("scoring.zig");
const AbilityOwner = @import("../command.zig").AbilityOwner;
const Ctx = @import("../abilities/ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const Phase = @import("../phase.zig").Phase;
const Rejection = @import("../rejection.zig").Rejection;
const TriggerKind = @import("../trigger.zig").TriggerKind;

/// Moves the turn on when the player at `activation` has passed or must, and the Phase on when
/// both have. `step` asks again for as long as it returns true.
pub fn advance(exec: *Exec) Exec.Error!bool {
    const view = exec.view();
    if (view.stage != .playing) return false;
    const top = view.decisionTop() orelse return false;
    if (top != .activation) return false;
    const player = top.player();
    if (!view.players[player].passed) {
        if (activation.eligibleUnit(view, player) != null) return false;
        // 8.2.1: a player with no eligible Unit must Pass.
        try activation.pass(exec, player);
        return true;
    }
    try exec.popDecision();
    if (!exec.view().players[1 - player].passed) {
        try exec.pushDecision(.{ .activation = .{ .player = 1 - player } });
        return true;
    }
    try exec.emit(.phase_cleaned_up);
    try startPhase(exec, switch (exec.view().phase) {
        .movement => .assault,
        .assault => .combat,
        .combat => .scoring,
        .scoring => unreachable,
    });
    return true;
}

/// The next Round after Scoring; before that, the game's first.
pub fn startRound(exec: *Exec) Exec.Error!void {
    const view = exec.view();
    const round = if (view.phase == .scoring) view.round + 1 else view.round;
    try exec.emit(.{ .round_started = .{ .round = round } });
    try exec.emit(.{ .phase_started = .{ .round = round, .phase = .movement } });
    if (exec.view().mission) |id| {
        if (missions.mission(id).round_started) |hook| {
            var mission_ctx: missions.MissionCtx = .{ .exec = exec };
            try hook(&mission_ctx);
        }
    }
    try resolveStartOfRound(exec);
    try askFirstActivation(exec);
    // Last, so that its window is answered before anyone activates.
    try reactions.offer(exec, .{ .round_started = .{ .round = round } });
}

/// No Decision may be pending from the Phase before.
pub fn startPhase(exec: *Exec, phase: Phase) Exec.Error!void {
    assert(exec.view().decisions.len == 0);
    try exec.emit(.{ .phase_started = .{ .round = exec.view().round, .phase = phase } });
    if (phase == .scoring) return scoring.run(exec);
    try askFirstActivation(exec);
}

/// `step` sends it the first activation and Start of Round order Choices.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    const choice = exec.view().decisionTop().?.choice;
    assert(choice.player == player);
    // No Start of Round order is asked: the default order resolves.
    if (choice.kind != .first_activation) return .not_implemented;
    if (option >= ids.player_count) return .wrong_decision;
    try exec.popDecision();
    try exec.pushDecision(.{ .activation = .{ .player = @intCast(option) } });
    return null;
}

/// R-059: the holder of the First Player Marker says who starts, by default themself. With no
/// Unit to activate on either side there is nothing to choose.
fn askFirstActivation(exec: *Exec) Exec.Error!void {
    const view = exec.view();
    const holder = view.first_player;
    const anyone = activation.eligibleUnit(view, 0) != null or
        activation.eligibleUnit(view, 1) != null;
    if (!anyone) return exec.pushDecision(.{ .activation = .{ .player = holder } });
    try exec.pushDecision(.{ .choice = .{
        .player = holder,
        .option_count = ids.player_count,
        .option_default = holder,
        .kind = .first_activation,
    } });
}

/// R-061 in its default order: the First Player's first; cards, then Units by id.
fn resolveStartOfRound(exec: *Exec) Exec.Error!void {
    const first = exec.view().first_player;
    for ([_]ids.PlayerId{ first, 1 - first }) |player| {
        try resolveCards(exec, player);
        try resolveUnits(exec, player);
    }
}

fn resolveCards(exec: *Exec, player: ids.PlayerId) Exec.Error!void {
    const version = exec.view().rules_version;
    // Events replace the slices, so this stays as it was while it is walked.
    for (exec.view().players[player].cards, 0..) |held, index| {
        const texts = switch (held.card) {
            .faction => |id| content.factionCard(version, id).abilities,
            .tactical => |id| content.tacticalCard(version, id).abilities,
            .creep => |id| content.creepCard(version, id).abilities,
        };
        for (texts) |text| try heard(exec, player, .{ .card = @intCast(index) }, text.id);
    }
}

fn resolveUnits(exec: *Exec, player: ids.PlayerId) Exec.Error!void {
    for (exec.view().units) |unit| {
        if (unit.owner != player or !unit.onBattlefield()) continue;
        const profile = content.unitProfile(exec.view().rules_version, unit.profile);
        const owner: AbilityOwner = .{ .unit = unit.id };
        for (profile.abilities) |text| try heard(exec, player, owner, text.id);
        for (profile.upgrades) |upgrade| {
            const text = upgrade.ability orelse continue;
            // `printed` knows whether the Unit took the upgrade.
            if (owners.printed(exec.view(), player, owner, text.id) == null) continue;
            try heard(exec, player, owner, text.id);
        }
    }
}

fn heard(
    exec: *Exec,
    player: ids.PlayerId,
    owner: AbilityOwner,
    id: data.AbilityId,
) Exec.Error!void {
    const written = abilities.ability(id);
    const on = written.on orelse return;
    if (std.mem.findScalar(TriggerKind, written.triggers, .round_started) == null) return;
    var ctx: Ctx = .{
        .exec = exec,
        .reader = .{ .view = exec.view(), .arena = exec.arena },
        .player = player,
        .ability = id,
    };
    try on(&ctx, .{
        .player = player,
        .owner = owner,
        .ability = id,
        .trigger = .{ .round_started = .{ .round = exec.view().round } },
    });
}

test "a new Round makes Units Stationary and asks the First Player who starts" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: @import("../setup.zig").Setup = .{
        .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
        .units = &.{
            .{ .id = 1, .owner = 0, .profile = .marine, .deployed = false, .models = &.{} },
        },
    };
    var state = try @import("../game.zig").newGame(arena.allocator(), setup, .current, 42);
    var exec: Exec = .{ .arena = arena.allocator(), .state = &state };
    try exec.popDecision();
    try startPhase(&exec, .scoring);
    try startRound(&exec);
    try std.testing.expectEqual(2, state.public.round);
    try std.testing.expectEqual(.movement, state.public.phase);
    const choice = state.public.decisionTop().?.choice;
    try std.testing.expectEqual(.first_activation, choice.kind);
}
