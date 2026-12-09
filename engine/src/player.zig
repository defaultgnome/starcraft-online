//! What the table knows about one player: cards, Victory Points and per-Phase flags.

const data = @import("data");
const Battlefield = @import("battlefield.zig").Battlefield;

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
    /// Every award that makes up `victory_points`, so the split by Round and objective survives
    /// a reload (#58).
    score_log: []const ScoreEntry = &.{},
    /// This player's own Supply lost this Round; the opponent scores it (6.2).
    supply_lost_round: u16 = 0,
    /// This Phase.
    passed: bool = false,
    /// This Activation, or this Phase outside one (FAQ).
    reaction_used: bool = false,
    /// Closed Lists, the opponent's view only: undeployed Units replaced by this count.
    reserves_hidden: ?u16 = null,
    /// Table edge this player may not deploy from this Round.
    edges_denied: []const EdgeRef = &.{},
};

/// Soft limit: awards one player can have in a Round (Supply, Mission, and a Gather per
/// Activation). Past `score_log_max` the award is refused (`apply.score`).
pub const awards_per_round_max = 24;
pub const score_log_max = awards_per_round_max * @import("game_view.zig").round_count_max;

/// One award of Victory Points.
pub const ScoreEntry = struct {
    round: u8,
    amount: u16,
    /// Destroyed Supply rather than the Mission.
    supply: bool,
    /// The Mission Marker it came from, when one scored it alone.
    marker: ?u8 = null,
};

/// Soft limit: denied stretches of edge in one Round. With the current data a player can deny at
/// most one a Round; past the limit the denial is refused (`arrival.denyEdge`).
pub const edges_denied_max = 8;

/// A stretch of one table edge.
pub const EdgeRef = struct {
    side: data.DeploymentCard.Side,
    /// Along the edge, in 1/100 inch: x for top and bottom, y for left and right. `from` < `to`.
    from: i32,
    to: i32,

    /// Whether this is a stretch of one of the map's edges.
    pub fn fits(edge: EdgeRef, map: *const Battlefield) bool {
        const side_length = switch (edge.side) {
            .top, .bottom => map.width,
            .left, .right => map.height,
        };
        return edge.from >= 0 and edge.from < edge.to and edge.to <= side_length;
    }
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
