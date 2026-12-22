//! Whether a Unit may use a named Active Ability now, apart from its targets and cost
//! (rules 10.2). It reads only the view, so the browser runs it too.

const std = @import("std");
const data = @import("data");
const ability_limits = @import("../ability_limits.zig");
const arrival = @import("arrival.zig");
const command = @import("../command.zig");
const ids = @import("../ids.zig");
const owner_file = @import("owner.zig");
const redaction = @import("../view_redaction.zig");
const GameView = @import("../game_view.zig").GameView;
const Reader = @import("reader.zig").Reader;
const Rejection = @import("../rejection.zig").Rejection;
const Unit = @import("../unit.zig").Unit;
const CardIndex = @import("../player.zig").CardIndex;

pub const Availability = union(enum) {
    refused: Rejection,
    /// What the Unit or card prints.
    printed: data.AbilityText,
};

/// `unit` is the one acting, `owner` the Unit or card that prints the ability.
pub fn of(
    reader: *const Reader,
    player: ids.PlayerId,
    unit: ids.UnitId,
    owner: command.AbilityOwner,
    ability: data.AbilityId,
) Availability {
    const view = reader.view;
    const acting = view.findUnit(unit) orelse return .{ .refused = .unit_not_found };
    if (acting.owner != player) {
        // Saying it is not theirs would confirm a hidden Unit exists (ADR-0012).
        const hidden = view.roster == .closed and redaction.isHidden(acting);
        return .{ .refused = if (hidden) .unit_not_found else .unit_not_yours };
    }
    if (!acting.onBattlefield() and !usableInReserves(reader, acting, ability)) {
        return .{ .refused = .unit_in_reserves };
    }
    // A Unit's own ability is used by that Unit.
    if (owner == .unit and owner.unit != unit) return .{ .refused = .not_eligible_now };
    const printed = owner_file.printed(view, player, owner, ability) orelse
        return .{ .refused = .not_eligible_now };
    if (printed.kind != .active) return .{ .refused = .not_eligible_now };
    if (printed.phase != .any and !std.mem.eql(u8, @tagName(printed.phase), @tagName(view.phase))) {
        return .{ .refused = .ability_wrong_phase };
    }
    if (usedUp(view, player, acting, owner, printed)) return .{ .refused = .ability_used_up };
    return .{ .printed = printed };
}

/// FAQ: a Unit in Reserves uses only what an ability of its says works there (Raiders Roll).
/// Under Closed Lists the use reveals it first (`arrival.revealInReserves`).
fn usableInReserves(reader: *const Reader, acting: *const Unit, ability: data.AbilityId) bool {
    if (acting.destroyed) return false;
    return arrival.usableInReserves(reader, acting, ability);
}

/// Whether the card's ability cannot be used again for now, whichever Unit asks.
fn cardSpent(
    view: *const GameView,
    player: ids.PlayerId,
    index: CardIndex,
    ability: data.AbilityId,
) bool {
    const card = view.players[player].cards[index];
    // FAQ: an Exhausted card's abilities cannot be used.
    if (card.exhausted) return true;
    return ability_limits.of(view.rules_version, ability).once_per_game and card.used_game;
}

/// Whether `acting` has used up this ability of `owner`.
pub fn usedUp(
    view: *const GameView,
    player: ids.PlayerId,
    acting: *const Unit,
    owner: command.AbilityOwner,
    printed: data.AbilityText,
) bool {
    const limits = ability_limits.of(view.rules_version, printed.id);
    switch (owner) {
        .card => |index| if (cardSpent(view, player, index, printed.id)) return true,
        .unit => {
            const spent = std.mem.findScalar(data.AbilityId, acting.used_game, printed.id) != null;
            if (spent and !usableAgain(acting, printed.id)) return true;
        },
    }
    if (limits.repeatable) return false;
    const spent = std.mem.findScalar(data.AbilityId, acting.used_round, printed.id) != null;
    return spent and !usableAgain(acting, printed.id);
}

/// Microfactory: an Effect on the Unit lets it use `id` though its record says it did.
fn usableAgain(unit: *const Unit, id: data.AbilityId) bool {
    for (unit.effects) |held| {
        if (held.kind == .use_again and held.kind.use_again == id) return true;
    }
    return false;
}
