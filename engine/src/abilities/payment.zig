//! Paying an ability's cost by exhausting cards (rules 10.5). Abilities and Reactions share it.

const std = @import("std");
const data = @import("data");
const content = @import("../content.zig");
const ids = @import("../ids.zig");
const player_file = @import("../player.zig");
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Rejection = @import("../rejection.zig").Rejection;
const State = @import("../state.zig").State;
const CardIndex = player_file.CardIndex;

/// Why `paid` cannot pay `cost`, or null. `used_card` is the card whose ability is being used:
/// the use exhausts it, so it cannot pay too.
pub fn check(
    view: *const GameView,
    player: ids.PlayerId,
    cost: ?data.AbilityText.Cost,
    used_card: ?CardIndex,
    paid: []const CardIndex,
) ?Rejection {
    const cards = view.players[player].cards;
    if (paid.len > cards.len) return .payment_illegal;
    var total: u32 = 0;
    var smallest: u32 = std.math.maxInt(u32);
    for (paid, 0..) |index, at| {
        if (!mayPay(view, player, used_card, index)) return .payment_illegal;
        if (std.mem.findScalar(CardIndex, paid[0..at], index) != null) return .payment_illegal;
        const resource = resourceOf(view, cards[index].card);
        total += resource;
        smallest = @min(smallest, resource);
    }
    const amount: u32 = switch (cost orelse data.AbilityText.Cost{ .amount = 0 }) {
        .amount => |amount| amount,
        // "X": the player chooses the amount by what they exhaust.
        .variable => return if (paid.len == 0) .cost_unpaid else null,
    };
    if (total < amount) return .cost_unpaid;
    // No card may be one the cost is paid without.
    if (paid.len > 0 and total - smallest >= amount) return .payment_illegal;
    return null;
}

/// The cards `check` lets pay, each on its own: Ready, giving a resource, and not `used_card`.
pub fn payers(
    arena: std.mem.Allocator,
    view: *const GameView,
    player: ids.PlayerId,
    used_card: ?CardIndex,
) std.mem.Allocator.Error![]const CardIndex {
    var found: std.ArrayList(CardIndex) = .empty;
    for (0..view.players[player].cards.len) |index| {
        const card: CardIndex = @intCast(index);
        if (mayPay(view, player, used_card, card)) try found.append(arena, card);
    }
    return found.items;
}

fn mayPay(
    view: *const GameView,
    player: ids.PlayerId,
    used_card: ?CardIndex,
    index: CardIndex,
) bool {
    const cards = view.players[player].cards;
    if (index >= cards.len or index == used_card) return false;
    if (cards[index].exhausted) return false;
    return resourceOf(view, cards[index].card) > 0;
}

/// Whether some of the player's Ready cards, but those of `left_out`, could pay `cost`.
pub fn affordable(
    view: *const GameView,
    player: ids.PlayerId,
    cost: ?data.AbilityText.Cost,
    left_out: []const CardIndex,
) bool {
    const needed: u32 = switch (cost orelse return true) {
        .amount => |amount| amount,
        .variable => 1,
    };
    var total: u32 = 0;
    for (view.players[player].cards, 0..) |held, index| {
        if (held.exhausted) continue;
        if (std.mem.findScalar(CardIndex, left_out, @intCast(index)) != null) continue;
        total += resourceOf(view, held.card);
    }
    return total >= needed;
}

/// Exhausts the cards `check` accepted.
pub fn pay(exec: *Exec, player: ids.PlayerId, paid: []const CardIndex) Exec.Error!void {
    for (paid) |card| {
        try exec.emit(.{ .card_exhausted = .{ .player = player, .card = card } });
    }
}

/// What the player's card at `index` gives; 0 past the end.
pub fn resourceAt(view: *const GameView, player: ids.PlayerId, index: CardIndex) u32 {
    const cards = view.players[player].cards;
    return if (index < cards.len) resourceOf(view, cards[index].card) else 0;
}

/// Creep and Virus Cards print no resource.
fn resourceOf(view: *const GameView, card: player_file.CardRef) u32 {
    return switch (card) {
        .faction => |id| content.factionCard(view.rules_version, id).resource,
        .tactical => |id| content.tacticalCard(view.rules_version, id).resource,
        .creep, .virus => 0,
    };
}

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    state: State,
    exec: Exec,

    fn init(fixture: *Fixture) !void {
        fixture.arena = .init(std.testing.allocator);
        const arena = fixture.arena.allocator();
        const setup: @import("../setup.zig").Setup = .{
            .map = .{ .width = 4400, .height = 3000, .terrain = &.{} },
            .units = &.{},
        };
        fixture.state = try @import("../game.zig").handBuiltGame(arena, setup, .current, 42);
        // Resources 1, 2, 2.
        fixture.state.public.players[0].cards = &.{
            .{ .card = .{ .faction = .terran_armed_forces } },
            .{ .card = .{ .tactical = .barracks_proxy } },
            .{ .card = .{ .tactical = .barracks_proxy } },
        };
        fixture.exec = Exec.init(arena, &fixture.state);
    }

    fn checked(
        fixture: *Fixture,
        cost: ?data.AbilityText.Cost,
        paid: []const CardIndex,
    ) ?Rejection {
        return check(&fixture.state.public, 0, cost, null, paid);
    }
};

test "excess is lost, but a card the cost does not need is refused" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    const two = content.tacticalCard(.current, .barracks_proxy).resource;
    try std.testing.expectEqual(2, two);
    const one_point: data.AbilityText.Cost = .{ .amount = 1 };
    try std.testing.expectEqual(null, fixture.checked(one_point, &.{1}));
    try std.testing.expectEqual(.payment_illegal, fixture.checked(one_point, &.{ 1, 0 }));
    try std.testing.expectEqual(null, fixture.checked(.{ .amount = 3 }, &.{ 1, 0 }));
    try std.testing.expectEqual(.cost_unpaid, fixture.checked(.{ .amount = 3 }, &.{1}));
    try std.testing.expectEqual(.cost_unpaid, fixture.checked(one_point, &.{}));
}

test "a free ability takes no cards" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    try std.testing.expectEqual(null, fixture.checked(null, &.{}));
    try std.testing.expectEqual(null, fixture.checked(.{ .amount = 0 }, &.{}));
    try std.testing.expectEqual(.payment_illegal, fixture.checked(null, &.{0}));
}

test "only the player's own Ready cards pay, each once, and never the card being used" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    const cost: data.AbilityText.Cost = .{ .amount = 4 };
    try std.testing.expectEqual(null, fixture.checked(cost, &.{ 1, 2 }));
    try std.testing.expectEqual(.payment_illegal, fixture.checked(cost, &.{ 1, 1 }));
    try std.testing.expectEqual(.payment_illegal, fixture.checked(cost, &.{ 1, 3 }));
    const view = &fixture.state.public;
    try std.testing.expectEqual(.payment_illegal, check(view, 0, cost, 1, &.{ 1, 2 }));
    try pay(&fixture.exec, 0, &.{1});
    try std.testing.expect(view.players[0].cards[1].exhausted);
    try std.testing.expectEqual(.payment_illegal, fixture.checked(cost, &.{ 1, 2 }));
}

test "affordable counts the Ready cards but the one being used" {
    var fixture: Fixture = undefined;
    try fixture.init();
    defer fixture.arena.deinit();
    const view = &fixture.state.public;
    try std.testing.expect(affordable(view, 0, .{ .amount = 5 }, &.{}));
    try std.testing.expect(!affordable(view, 0, .{ .amount = 5 }, &.{0}));
    try std.testing.expect(affordable(view, 0, null, &.{}));
}

test "Cocoon gives no resource, so it pays no cost" {
    try std.testing.expectEqual(0, content.tacticalCard(.current, .cocoon).resource);
}
