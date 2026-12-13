//! The Draft of Colour, Mission and Deployment before Round 1, then the First Player Marker
//! (rules 9.2). With cards agreed beforehand only the Marker is left. A card option is a
//! position in the Decision's `options`, never a name: two copies of a card are two cards (FAQ).

const std = @import("std");
const assert = std.debug.assert;
const data = @import("data");
const dice = @import("../dice.zig");
const ids = @import("../ids.zig");
const missions = @import("../missions.zig");
const stack = @import("../decision_stack.zig");
const phases = @import("phases.zig");
const Decision = @import("../decision.zig").Decision;
const DraftKind = @import("../decision.zig").DraftKind;
const Exec = @import("../exec.zig").Exec;
const PlayerColour = @import("../player.zig").PlayerColour;
const Rejection = @import("../rejection.zig").Rejection;
const Setup = @import("../setup.zig").Setup;

/// Cards of one kind on the table at the start of a Draft: 2 from each player.
const draft_card_count = 2 * ids.player_count;
comptime {
    assert(ids.player_count == 2);
}

/// Waits under every Decision of the Draft, which the handlers answer.
pub const DraftResolution = struct {
    cards: Setup.Draft,
    /// Who picks the Mission; the opponent picks the Deployment.
    mission_control: ids.PlayerId = 0,
};

/// Asks the first thing the game needs a player for.
pub fn start(exec: *Exec, cards: Setup.CardChoice) Exec.Error!void {
    switch (cards) {
        .fixed => |fixed| {
            try setColours(exec, fixed.red, .red);
            try exec.emit(.{ .mission_set = fixed.mission });
            try exec.emit(.{ .deployment_set = fixed.deployment });
            try askFirstPlayer(exec);
        },
        .draft => |draft| {
            const winner = try dice.rollOff(exec, .roll_off);
            try stack.ask(exec, .{ .choice = .{
                .player = winner,
                .option_count = std.enums.values(PlayerColour).len,
                .option_default = @backingInt(PlayerColour.red),
                .kind = .colour,
            } }, .{ .answer = .{ .draft = .{ .cards = draft } } });
        },
    }
}

pub fn handlePick(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    const asked = exec.view().decisionTop().?.draft_pick;
    assert(asked.player == player);
    if (option >= asked.options.len) return .wrong_decision;
    const draft = try stack.answer(exec, .draft);
    try exec.emit(.{ .card_drafted = .{ .kind = asked.kind, .index = option } });
    const card = asked.options[option];
    switch (asked.kind) {
        .remove_mission, .remove_deployment => try askAfterRemoval(exec, draft, asked, option),
        .pick_mission => {
            try exec.emit(.{ .mission_set = @fromBackingInt(@intCast(card)) });
            try askDeploymentRemoval(exec, draft);
        },
        .pick_deployment => {
            // The Draft is over: the last pick asks nothing more of it.
            try exec.emit(.{ .deployment_set = @fromBackingInt(@intCast(card)) });
            try askFirstPlayer(exec);
        },
        .generic => unreachable,
    }
    return null;
}

/// `step` sends it the Colour, Draft control and First Player Marker Choices.
pub fn handleChoose(exec: *Exec, player: ids.PlayerId, option: u8) Exec.Error!?Rejection {
    const asked = exec.view().decisionTop().?.choice;
    assert(asked.player == player);
    if (option >= asked.option_count) return .wrong_decision;
    switch (asked.kind) {
        .colour => {
            const draft = try stack.answer(exec, .draft);
            try setColours(exec, player, @fromBackingInt(@intCast(option)));
            // Option 0 takes the Mission Draft, option 1 the Deployment Draft.
            try stack.ask(exec, .{ .choice = .{
                .player = player,
                .option_count = 2,
                .option_default = 0,
                .kind = .draft_control,
            } }, .{ .answer = .{ .draft = draft } });
        },
        .draft_control => {
            const draft = try stack.answer(exec, .draft);
            try askMissionRemoval(exec, draft, if (option == 0) player else 1 - player);
        },
        .first_player_marker => {
            try stack.dismiss(exec);
            try exec.emit(.{ .first_player_set = .{ .player = @intCast(option) } });
            try exec.emit(.{ .stage_changed = .playing });
            try phases.startRound(exec);
        },
        else => unreachable,
    }
    return null;
}

fn setColours(exec: *Exec, player: ids.PlayerId, colour: PlayerColour) Exec.Error!void {
    assert(player < ids.player_count);
    const other: PlayerColour = if (colour == .red) .blue else .red;
    try exec.emit(.{ .colour_set = .{ .player = player, .colour = colour } });
    try exec.emit(.{ .colour_set = .{ .player = 1 - player, .colour = other } });
}

fn askMissionRemoval(
    exec: *Exec,
    held: DraftResolution,
    mission_control: ids.PlayerId,
) Exec.Error!void {
    assert(mission_control < ids.player_count);
    var draft = held;
    draft.mission_control = mission_control;
    const options = try cardOptions(exec, data.MissionCardId, draft.cards.missions);
    try askPick(exec, draft, 1 - mission_control, .remove_mission, options, &card_owners);
}

/// The Mission Draft's controller lacks the Deployment Draft, so removes from it.
fn askDeploymentRemoval(exec: *Exec, draft: DraftResolution) Exec.Error!void {
    const options = try cardOptions(exec, data.DeploymentCardId, draft.cards.deployments);
    try askPick(exec, draft, draft.mission_control, .remove_deployment, options, &card_owners);
}

/// The same player removes a second card, then the opponent picks one of the two left.
fn askAfterRemoval(
    exec: *Exec,
    draft: DraftResolution,
    asked: Decision.DraftPick,
    removed: u8,
) Exec.Error!void {
    const left = try without(exec, asked.options, removed);
    const owners = try without(exec, asked.owners, removed);
    if (left.len > 2) return askPick(exec, draft, asked.player, asked.kind, left, owners);
    const kind: DraftKind = if (asked.kind == .remove_mission) .pick_mission else .pick_deployment;
    try askPick(exec, draft, 1 - asked.player, kind, left, owners);
}

fn without(exec: *Exec, list: []const u16, removed: u8) Exec.Error![]const u16 {
    return std.mem.concat(exec.arena, u16, &.{ list[0..removed], list[removed + 1 ..] });
}

fn askPick(
    exec: *Exec,
    draft: DraftResolution,
    player: ids.PlayerId,
    kind: DraftKind,
    options: []const u16,
    owners: []const u16,
) Exec.Error!void {
    assert(player < ids.player_count);
    assert(options.len >= 2);
    assert(owners.len == options.len);
    try stack.ask(exec, .{ .draft_pick = .{
        .player = player,
        .option_count = @intCast(options.len),
        .kind = kind,
        .options = options,
        .owners = owners,
    } }, .{ .answer = .{ .draft = draft } });
}

/// Who brought each of `cardOptions`.
const card_owners = [draft_card_count]u16{ 0, 0, 1, 1 };

/// Seat 0's two cards, then seat 1's.
fn cardOptions(
    exec: *Exec,
    comptime Id: type,
    brought: [ids.player_count][2]Id,
) Exec.Error![]const u16 {
    const options = try exec.arena.alloc(u16, draft_card_count);
    var at: usize = 0;
    for (brought) |pair| {
        for (pair) |id| {
            options[at] = @backingInt(id);
            at += 1;
        }
    }
    assert(at == options.len);
    return options;
}

/// A Roll-Off whose winner gives the Marker to either player, by default themself.
fn askFirstPlayer(exec: *Exec) Exec.Error!void {
    try missions.beforeInitiative(exec, exec.view().round);
    const winner = try dice.rollOff(exec, .roll_off);
    assert(winner < ids.player_count);
    try stack.ask(exec, .{ .choice = .{
        .player = winner,
        .option_count = ids.player_count,
        .option_default = winner,
        .kind = .first_player_marker,
    } }, .nothing);
}

test "FAQ Supply Drop activates a Marker before the first Roll-Off of the game" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const setup: Setup = .{
        .map = .{ .width = 5400, .height = 3600, .terrain = &.{} },
        .units = &.{},
    };
    var state = try @import("../game.zig").handBuiltGame(arena.allocator(), setup, .current, 42);
    var exec = Exec.init(arena.allocator(), &state);
    try exec.emit(.{ .mission_set = .supply_drop });
    try exec.emit(.{ .deployment_set = .typhoon });
    // 2 names Marker 2, then the players roll off.
    state.forced_dice = &.{ 2, 6, 6, 1, 1 };
    try askFirstPlayer(&exec);
    try std.testing.expect(state.public.markers[1].activated);
    try std.testing.expectEqual(1, state.public.markers[1].activated_round);
    try std.testing.expectEqual(0, state.forced_dice.len);
}
