//! What abilities do to cards.

const content = @import("../content.zig");
const ids = @import("../ids.zig");
const CardIndex = @import("../player.zig").CardIndex;
const Ctx = @import("ctx.zig").Ctx;
const Exec = @import("../exec.zig").Exec;
const GameView = @import("../game_view.zig").GameView;
const Rejection = @import("../rejection.zig").Rejection;

/// Which Exhausted Tactical Cards a text readies.
pub const Which = enum {
    any,
    /// The text says "non-Unique".
    non_unique,
};

/// Readies an Exhausted Tactical Card of `player`'s (R-122). A refused one emits nothing.
pub fn readyCard(
    ctx: *Ctx,
    player: ids.PlayerId,
    card: CardIndex,
    which: Which,
) Ctx.Error!void {
    if (readyRefusal(ctx.exec.view(), player, card, which)) |why| return ctx.refuse(why);
    try ctx.exec.emit(.{ .card_readied = .{ .player = player, .card = card } });
}

/// R-122: readies one of `player`'s Exhausted non-Unique Tactical Cards, and asks the player
/// which when there is more than one. With none there is nothing to do.
pub fn readyOneNonUnique(ctx: *Ctx, player: ids.PlayerId) Ctx.Error!void {
    var count: u8 = 0;
    while (nthNonUnique(ctx.reader.view, player, count) != null) count += 1;
    if (count == 0) return;
    if (count == 1) return readyNth(ctx, player, 0);
    try ctx.choose(.{
        .player = player,
        .option_count = count,
        .default = 0,
        .names = .ready_card,
    }, readyChosen);
}

/// The `nth` of the player's Exhausted non-Unique Tactical Cards, in card order.
pub fn nthNonUnique(view: *const GameView, player: ids.PlayerId, nth: u8) ?CardIndex {
    var found: u8 = 0;
    for (0..view.players[player].cards.len) |index| {
        const card: CardIndex = @intCast(index);
        if (readyRefusal(view, player, card, .non_unique) != null) continue;
        if (found == nth) return card;
        found += 1;
    }
    return null;
}

/// Why `readyCard` would refuse, for an ability's `check` or `eligible`.
pub fn readyRefusal(
    view: *const GameView,
    player: ids.PlayerId,
    card: CardIndex,
    which: Which,
) ?Rejection {
    const cards = view.players[player].cards;
    if (card >= cards.len or !cards[card].exhausted) return .target_illegal;
    switch (cards[card].card) {
        .tactical => |id| {
            const unique = content.tacticalCard(view.rules_version, id).unique;
            if (unique and which == .non_unique) return .target_illegal;
        },
        .faction, .creep, .virus => return .target_illegal,
    }
    return null;
}

fn readyChosen(ctx: *Ctx, waiting: Ctx.Waiting, option: u8) Ctx.Error!void {
    try readyNth(ctx, waiting.player, option);
}

fn readyNth(ctx: *Ctx, player: ids.PlayerId, nth: u8) Ctx.Error!void {
    const card = nthNonUnique(ctx.reader.view, player, nth).?;
    try readyCard(ctx, player, card, .non_unique);
}
