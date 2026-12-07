//! A Special Ability as a card prints it (rules 2.7, Part 10). Behaviour is code, found by `id`
//! (ADR-0001); this is what the player reads. Cards sharing an id may print different numbers
//! (Devastating Charge: IMPACT (1) 5+ on Zerglings, IMPACT (4) 3+ on a Goliath).

const AbilityId = @import("ability_id.zig").AbilityId;

pub const AbilityText = struct {
    id: AbilityId,
    name: []const u8,
    phase: Phase,
    kind: Kind,
    /// Paid in the card's Faction resource (CP, BM or PE). `null`: no cost printed.
    cost: ?Cost = null,
    text: []const u8,

    pub const Phase = enum { movement, assault, combat, any };
    /// Rules 2.7 ability types.
    pub const Kind = enum { active, passive, reaction };
    pub const Cost = union(enum) {
        amount: u8,
        /// "X" on the card: the player chooses the amount.
        variable,
    };
};
