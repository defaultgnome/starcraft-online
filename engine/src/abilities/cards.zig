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
) Exec.Error!?Rejection {
    if (readyRefusal(ctx.exec.view(), player, card, which)) |why| return why;
    try ctx.exec.emit(.{ .card_readied = .{ .player = player, .card = card } });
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
        .faction, .creep => return .target_illegal,
    }
    return null;
}
