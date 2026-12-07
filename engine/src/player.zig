//! What the table knows about one player: cards, Victory Points and per-Phase flags.

const data = @import("data");

/// `data` does not export it by name.
pub const PlayerColour = @FieldType(data.DeploymentCard.EntryEdge, "colour");

/// Index into `Player.cards`. Not `u8`: std.json writes a `[]const u8` as a string.
pub const CardIndex = u16;

pub const Player = struct {
    /// Set by the draft or the fixed setup.
    colour: ?PlayerColour = null,
    faction_card: ?data.FactionCardId = null,
    /// Index 0: the Faction Card; then Tactical Cards in list order; then the Creep Card.
    cards: []const CardState = &.{},
    victory_points: u16 = 0,
    /// The part of `victory_points` that came from destroyed Supply.
    victory_points_supply: u16 = 0,
    /// This player's own Supply lost this Round; the opponent scores it (6.2).
    supply_lost_round: u16 = 0,
    /// This Phase.
    passed: bool = false,
    /// This Activation, or this Phase outside one (FAQ).
    reaction_used: bool = false,
    /// Closed Lists, the opponent's view only: undeployed Units replaced by this count.
    reserves_hidden: ?u16 = null,
};

pub const CardState = struct {
    card: CardRef,
    exhausted: bool = false,
    /// A "Once per Game" ability of this card was used; refreshing the card does not undo it.
    used_game: bool = false,
};

pub const CardRef = union(enum) {
    faction: data.FactionCardId,
    tactical: data.TacticalCardId,
    creep: data.CreepCardId,
};
