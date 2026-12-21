//! What a player asks the engine to do. The server attaches who sent it; the command itself
//! never names its player, so a client cannot act for the other seat. Append-only, like events.

const data = @import("data");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const Event = @import("event.zig").Event;
const CardIndex = @import("player.zig").CardIndex;
const EdgeRef = @import("player.zig").EdgeRef;

/// Which of `Target` a command names.
pub const TargetKind = enum { unit, model, point, marker, card, token, edge };

/// What an ability is aimed at.
pub const Target = union(TargetKind) {
    unit: ids.UnitId,
    model: Event.ModelRef,
    point: geometry.Point,
    marker: u8,
    /// A card of the user's.
    card: CardIndex,
    token: u16,
    edge: EdgeRef,
};

/// Something named to lower an ability's cost.
pub const Discount = union(enum) {
    card: CardIndex,
    /// A friendly Model removed to pay (Consume).
    consume: Event.ModelRef,
};

/// How a Unit arrives from Reserves. `enabler` is whose card prints the ability that allows it.
pub const DeployVia = union(enum) {
    entry_edge,
    table_edge: TableEdge,
    /// PLACE from a Unit.
    place_from: FromUnit,
    place_from_entry_edge: Enabled,
    /// A Unit serves as the Entry Edge.
    entry_unit: FromUnit,
    faction_indicator: Indicator,

    pub const TableEdge = struct {
        edge: EdgeRef,
        enabler: AbilityOwner,
    };

    pub const FromUnit = struct {
        unit: ids.UnitId,
        enabler: AbilityOwner,
    };

    pub const Enabled = struct {
        enabler: AbilityOwner,
    };

    pub const Indicator = struct {
        token: u16,
    };
};

/// Whose card prints the ability being used.
pub const AbilityOwner = union(enum) {
    unit: ids.UnitId,
    card: CardIndex,

    /// The Unit whose card prints the ability; null for a player's card.
    pub fn unitOrNull(owner: AbilityOwner) ?ids.UnitId {
        return switch (owner) {
            .unit => |id| id,
            .card => null,
        };
    }
};

/// The Leading Model's move, with optional hand placement of the others.
pub const LeaderPath = struct {
    leader: ids.ModelIndex = 0,
    to: geometry.Point,
    waypoints: []const geometry.Point = &.{},
    /// By follower order; empty places them automatically (R-001).
    followers: []const geometry.Point = &.{},
    /// Which way the Leading Model ends facing; null keeps its facing (R-192).
    facing: ?geometry.Facing = null,
    /// By follower order, beside `followers`; empty: each takes the Leading Model's facing.
    follower_facings: []const geometry.Facing = &.{},
    /// Bloodshard Blink: the Enemy Unit this PLACE goes Directly Towards; only `place.place`
    /// reads it.
    towards: ?ids.UnitId = null,
};

pub const Command = union(enum) {
    deploy: UnitPath,
    move: UnitPath,
    disengage: UnitPath,
    hold: UnitOnly,
    run: UnitPath,
    ranged_attack: Attack,
    /// Retired: a Charge is `declare_charge` then `charge_move`.
    charge: Charge,
    /// Retired: Close Ranks is part of `close_combat_attack`.
    close_ranks: UnitOnly,
    close_combat_attack: Attack,
    pass,
    react: React,
    decline_reaction,
    choose: Pick,
    draft_pick: Pick,
    /// Takes the pending Decision's default (R-062, R-065). Never sent by the room: a clock
    /// that runs out is a loss (ADR-0013). Tests and the fuzzer use it.
    timeout,
    use_ability: UseAbility,
    declare_charge: DeclareCharge,
    charge_move: ChargeMove,
    end_activation,
    remove_casualties: RemoveCasualties,
    mission_action: MissionAction,
    /// Either player, at any time.
    concede,
    /// The answer to an `ability_input` Decision.
    ability_input: AbilityInput,
    /// The answer to a `displacement` Decision: where the thing's centre is set.
    displace: Displace,

    pub const Displace = struct {
        to: geometry.Point,
    };

    pub const AbilityInput = struct {
        targets: []const Target = &.{},
        path: ?LeaderPath = null,
        decline: bool = false,
    };

    pub const UnitOnly = struct {
        unit: ids.UnitId,
    };

    /// The Leading Model's endpoint, optionally routed through waypoints.
    pub const UnitPath = struct {
        unit: ids.UnitId,
        to: geometry.Point,
        waypoints: []const geometry.Point = &.{},
        leader: ids.ModelIndex = 0,
        /// Deploy only: where the path starts, outside the Entry Edge.
        from: ?geometry.Point = null,
        /// By follower order; empty places them automatically (R-001).
        followers: []const geometry.Point = &.{},
        /// Deploy only.
        via: DeployVia = .entry_edge,
        /// Which way the Leading Model ends facing; null keeps its facing (R-192).
        facing: ?geometry.Facing = null,
        /// By follower order, beside `followers`; empty: each takes the Leading Model's facing.
        follower_facings: []const geometry.Facing = &.{},
        /// Move, Run and Disengage with `followers`: each Model not In Coherency is removed as
        /// a casualty instead of the move being refused (R-201). A Deploy is refused.
        remove_out_of_coherency: bool = false,
    };

    pub const Attack = struct {
        unit: ids.UnitId,
        target: ids.UnitId,
        /// A slot of the Unit's loadout: the card's weapons, then those upgrades bring.
        weapon: u8,
        spotter: ?Event.ModelRef = null,
        /// Close combat only: a move made before attacking.
        close_ranks: ?LeaderPath = null,
        /// Close combat only: preference for Models that could hit several Units (R-064).
        targets: []const ids.UnitId = &.{},
        /// Ranged only: a Reaction of the Unit's used as the attack is declared (R-129).
        uses: ?data.AbilityId = null,
        /// Blast Template weapons: the Model of `target` the template is centred on (R-178);
        /// null takes the first one the weapon reaches.
        target_model: ?ids.ModelIndex = null,
        /// Blast Template weapons: where the template was slid to, still covering as much of
        /// that Model's base as it can (R-178); null leaves it centred.
        template_at: ?geometry.Point = null,
        /// Flamer Template weapons: the Models of `unit` that attack with the template, each
        /// aimed at the nearest Model of the Unit it strikes (R-207).
        flamers: []const ids.ModelIndex = &.{},
    };

    pub const Charge = struct {
        unit: ids.UnitId,
        target: ids.UnitId,
        to: geometry.Point,
        waypoints: []const geometry.Point = &.{},
    };

    pub const React = struct {
        unit: ids.UnitId,
        ability: data.AbilityId,
        targets: []const Target = &.{},
        payment: []const CardIndex = &.{},
        discounts: []const Discount = &.{},
    };

    pub const Pick = struct {
        option: u8,
    };

    pub const UseAbility = struct {
        /// The acting Unit.
        unit: ids.UnitId,
        owner: AbilityOwner,
        ability: data.AbilityId,
        targets: []const Target,
        /// Cards exhausted to pay the cost.
        payment: []const CardIndex,
        /// Which of a modal ability's choices.
        option: u8 = 0,
        path: ?LeaderPath = null,
        discounts: []const Discount = &.{},
        /// Beside `targets`: which way the token set (or moved) at each point faces; a missing
        /// entry is 0 for a new token and the token's own facing for a moved one (R-195).
        facings: []const geometry.Facing = &.{},
    };

    pub const DeclareCharge = struct {
        unit: ids.UnitId,
        targets: []const ids.UnitId,
        leader: ids.ModelIndex = 0,
        /// The charger's nominated Model for each target.
        nominated: []const ids.ModelIndex = &.{},
    };

    pub const ChargeMove = struct {
        to: geometry.Point,
        waypoints: []const geometry.Point = &.{},
        followers: []const geometry.Point = &.{},
        /// IMPACT dice for each declared target, in declared order, 0 for one no longer on the
        /// battlefield; empty is the default split (R-102). Not `u8`: std.json writes a
        /// `[]const u8` as a string.
        impact: []const u16 = &.{},
        /// Which way the Leading Model ends facing; null keeps its facing (R-192).
        facing: ?geometry.Facing = null,
        /// By follower order, beside `followers`; empty: each takes the Leading Model's facing.
        follower_facings: []const geometry.Facing = &.{},
    };

    pub const RemoveCasualties = struct {
        /// In removal order.
        models: []const ids.ModelIndex,
    };

    pub const MissionAction = struct {
        unit: ids.UnitId,
        marker: u8,
        kind: Kind,

        pub const Kind = enum { sabotage_up, sabotage_down, gather };
    };
};
